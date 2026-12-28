import AppKit
import Observation
import PDFKit
import SwiftUI

struct PDFMarkerCallbacks {
    /// Called on mouse-down; the returned closure receives the finished region on mouse-up.
    var onBeginPlacement: () -> (MarkerRegion) -> Void
    var onSelectMappedMarker: (UUID) -> Void
    /// Attempts to bind/re-stamp a marker; returns an error message if binding is currently blocked.
    var onBindMarker: (UUID) -> String?
    /// Like `onBindMarker`, but for a plain click in Add / Sync Marker mode, which is blocked while paused.
    var onSyncMarker: (UUID) -> String?
    /// Whether `onBindMarker` would currently succeed.
    var canBindMarkers: () -> Bool
    var onDropMarker: (UUID, MarkerDragKind, MarkerRegion) -> Void
    var onEditMarkerLabelAndSection: (UUID, String, UUID?) -> Void
    var onNudgeTimestamp: (UUID, Double) -> Void
    var onSetExactTimestamp: (UUID, Double) -> Void
    var onRestampMarker: (UUID) -> Void
    var onClearTimestamp: (UUID) -> Void
    var onDeleteMarker: (UUID) -> Void
    var resolveInspectorData: (UUID) -> MarkerInspectorContext?
    var rehearsal: RehearsalMarkerCallbacks
}

struct RehearsalMarkerCallbacks {
    /// Returns `nil` for the ID of a main marker.
    var resolve: (UUID) -> RehearsalMarker?
    var onDrop: (UUID, MarkerDragKind, MarkerRegion) -> Void
    var onSave: (UUID, String, String?) -> Void
    var onDelete: (UUID) -> Void
}

struct MarkerInspectorContext {
    let marker: Marker
    let sections: [ScoreSection]
    let activeRecording: Recording?
    let currentTimestamp: MarkerTimestamp?
    let canRestampCurrentTime: Bool
    let currentPlaybackSummary: String?
}

@Observable
@MainActor
final class PDFViewerController {
    private(set) var currentPageIndex: Int = 0
    private(set) var pageCount: Int = 0
    private(set) var zoomFactor: Double = 1.0
    private(set) var loadError: String?

    @ObservationIgnored weak var pdfView: ScorePDFView?
    @ObservationIgnored var onZoomCommitted: ((Double) -> Void)?
    @ObservationIgnored var onPageCommitted: ((Int) -> Void)?

    func zoomIn() {
        guard let pdfView else { return }
        let updated = pdfView.stepZoom(multiplier: 1.15)
        zoomFactor = updated
        onZoomCommitted?(updated)
    }

    func zoomOut() {
        guard let pdfView else { return }
        let updated = pdfView.stepZoom(multiplier: 1.0 / 1.15)
        zoomFactor = updated
        onZoomCommitted?(updated)
    }

    func fitWidth() {
        guard let pdfView else { return }
        let updated = pdfView.fitWidth()
        zoomFactor = updated
        onZoomCommitted?(updated)
    }

    func goToPage(_ index: Int) {
        guard let pdfView else { return }
        pdfView.goToPage(index: index)
        let resolved = pdfView.currentPageIndex
        currentPageIndex = resolved
        onPageCommitted?(resolved)
    }

    /// Moves keyboard focus to the score, so single-key shortcuts aren't typed into a text field.
    /// Returns `false` if no score is showing.
    @discardableResult
    func focusScore() -> Bool {
        guard let pdfView, let window = pdfView.window else { return false }
        return window.makeFirstResponder(pdfView)
    }

    /// Keeps `marker`, and `next` if there is room, in view during playback.
    func followMarker(_ marker: Marker, next: Marker?) {
        guard let pdfView, pdfView.followMarker(marker, next: next) else { return }
        let resolved = pdfView.currentPageIndex
        currentPageIndex = resolved
        onPageCommitted?(resolved)
    }

    func navigateToMarker(_ marker: some PositionedMarker, pulse: Bool = true) {
        guard let pdfView else { return }
        pdfView.navigateToMarker(marker, pulse: pulse)
        let resolved = pdfView.currentPageIndex
        currentPageIndex = resolved
        onPageCommitted?(resolved)
    }

    func presentNamingPopover(
        for draft: MarkerRegion,
        initialLabel: String,
        suggestedLabel: String,
        sections: [ScoreSection],
        initialSectionID: UUID?,
        capturedTimestampSummary: String?,
        unmappedReason: String,
        onCommit: @escaping (String, UUID?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        presentDraftPopover(for: draft, onCancel: onCancel) { finish in
            MarkerNamingPopoverView(
                initialLabel: initialLabel,
                suggestedLabel: suggestedLabel,
                sections: sections,
                initialSectionID: initialSectionID,
                capturedTimestampSummary: capturedTimestampSummary,
                unmappedReason: unmappedReason,
                onCommit: { label, sectionID in
                    finish()
                    onCommit(label, sectionID)
                },
                onCancel: {
                    finish()
                    onCancel()
                }
            )
        }
    }

    func presentRehearsalNamingPopover(
        for draft: MarkerRegion,
        initialLabel: String,
        suggestedLabel: String,
        onCommit: @escaping (String, String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        presentDraftPopover(for: draft, onCancel: onCancel) { finish in
            RehearsalMarkerEditorView(
                title: "New Rehearsal Marker",
                saveTitle: "Add",
                initialLabel: initialLabel,
                labelPrompt: suggestedLabel,
                initialNotes: "",
                onSave: { label, notes in
                    finish()
                    onCommit(label, notes)
                },
                onCancel: {
                    finish()
                    onCancel()
                }
            )
        }
    }

    /// Shows a popover beside the draft. Its content calls the closure it is given to close the popover
    /// after saving or canceling. Closing it any other way cancels.
    private func presentDraftPopover<Content: View>(
        for draft: MarkerRegion,
        onCancel: @escaping () -> Void,
        content: (_ finish: @escaping () -> Void) -> Content
    ) {
        // SwiftUI may not have delivered the draft to the PDF view yet, so hand it over directly.
        // If it still can't be shown, cancel rather than strand a rectangle with no naming popover.
        guard let pdfView, let anchor = pdfView.showDraft(draft) else {
            onCancel()
            return
        }

        var isFinished = false
        pdfView.showPopover(
            content: {
                content {
                    isFinished = true
                    pdfView.closeActivePopover()
                }
            },
            relativeTo: anchor,
            behavior: .transient,
            onClose: {
                if !isFinished {
                    onCancel()
                }
            }
        )
    }

    func labelText(in region: MarkerRegion) -> String? {
        pdfView?.labelText(in: region)
    }

    func closePopover() {
        pdfView?.closeActivePopover()
    }

    func updateObservedMetrics(pageIndex: Int, pageCount: Int, zoom: Double, error: String? = nil) {
        self.currentPageIndex = pageIndex
        self.pageCount = pageCount
        self.zoomFactor = zoom
        self.loadError = error
    }
}

struct PDFScoreView: NSViewRepresentable {
    let scoreID: UUID
    let pdfURL: URL
    let savedZoomFactor: Double
    let savedPageIndex: Int
    let isAddMarkerMode: Bool
    let isRehearsalMode: Bool
    let markerItems: [MarkerDisplayItem]
    let draftPlacement: MarkerRegion?
    let controller: PDFViewerController
    let callbacks: PDFMarkerCallbacks
    let onZoomChanged: (Double) -> Void
    let onPageChanged: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            controller: controller,
            callbacks: callbacks,
            onZoomChanged: onZoomChanged,
            onPageChanged: onPageChanged
        )
    }

    func makeNSView(context: Context) -> ScorePDFView {
        let pdfView = ScorePDFView(frame: .zero)
        context.coordinator.attach(to: pdfView)
        controller.pdfView = pdfView
        controller.onZoomCommitted = onZoomChanged
        controller.onPageCommitted = onPageChanged

        pdfView.isAddMarkerMode = isAddMarkerMode
        pdfView.isRehearsalMode = isRehearsalMode
        context.coordinator.loadIfNeeded(
            in: pdfView,
            scoreID: scoreID,
            pdfURL: pdfURL,
            savedZoomFactor: savedZoomFactor,
            savedPageIndex: savedPageIndex
        )
        pdfView.updateMarkers(markerItems, draft: draftPlacement)
        return pdfView
    }

    func updateNSView(_ pdfView: ScorePDFView, context: Context) {
        controller.pdfView = pdfView
        controller.onZoomCommitted = onZoomChanged
        controller.onPageCommitted = onPageChanged
        context.coordinator.callbacks = callbacks
        context.coordinator.onZoomChanged = onZoomChanged
        context.coordinator.onPageChanged = onPageChanged

        pdfView.isAddMarkerMode = isAddMarkerMode
        pdfView.isRehearsalMode = isRehearsalMode
        context.coordinator.loadIfNeeded(
            in: pdfView,
            scoreID: scoreID,
            pdfURL: pdfURL,
            savedZoomFactor: savedZoomFactor,
            savedPageIndex: savedPageIndex
        )
        pdfView.updateMarkers(markerItems, draft: draftPlacement)
    }

    static func dismantleNSView(_ nsView: ScorePDFView, coordinator: Coordinator) {
        nsView.closeActivePopover()
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject {
        let controller: PDFViewerController
        var callbacks: PDFMarkerCallbacks
        var onZoomChanged: (Double) -> Void
        var onPageChanged: (Int) -> Void

        private weak var pdfView: ScorePDFView?
        private var loadedScoreID: UUID?
        private var loadedPDFURL: URL?
        private var isApplyingProgrammaticState = false
        private var observers: [NSObjectProtocol] = []

        init(
            controller: PDFViewerController,
            callbacks: PDFMarkerCallbacks,
            onZoomChanged: @escaping (Double) -> Void,
            onPageChanged: @escaping (Int) -> Void
        ) {
            self.controller = controller
            self.callbacks = callbacks
            self.onZoomChanged = onZoomChanged
            self.onPageChanged = onPageChanged
        }

        func attach(to pdfView: ScorePDFView) {
            self.pdfView = pdfView
            let center = NotificationCenter.default

            let scaleObserver = center.addObserver(
                forName: Notification.Name.PDFViewScaleChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handleScaleChanged()
                }
            }

            let pageObserver = center.addObserver(
                forName: Notification.Name.PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handlePageChanged()
                }
            }

            observers = [scaleObserver, pageObserver]

            pdfView.onBeginPlacement = { [weak self] in
                self?.callbacks.onBeginPlacement() ?? { _ in }
            }

            let overlay = pdfView.markerOverlay
            overlay.onSelectMappedMarker = { [weak self] id in
                self?.callbacks.onSelectMappedMarker(id)
            }
            let showBindError = { [weak pdfView] (message: String, anchorView: NSView) in
                guard let pdfView else { return }
                pdfView.showPopover(
                    content: {
                        Text(message)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 260, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    },
                    relativeTo: anchorView,
                    behavior: .transient
                )
            }
            overlay.onBindMarker = { [weak self] id, anchorView in
                if let message = self?.callbacks.onBindMarker(id) {
                    showBindError(message, anchorView)
                }
            }
            overlay.canBindMarkers = { [weak self] in self?.callbacks.canBindMarkers() ?? false }
            overlay.onSyncMarker = { [weak self] id, anchorView in
                if let message = self?.callbacks.onSyncMarker(id) {
                    showBindError(message, anchorView)
                }
            }
            overlay.onUnmappedHint = { [weak pdfView] _, anchorView in
                guard let pdfView else { return }
                pdfView.showPopover(
                    content: {
                        Text("Option-click to bind to current time")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    },
                    relativeTo: anchorView,
                    behavior: .transient
                )
            }
            overlay.onDropMarker = { [weak self, weak pdfView] id, kind, frame in
                guard let self, let pdfView else { return }
                if let marker = self.callbacks.rehearsal.resolve(id) {
                    if let region = pdfView.resolveDrop(frame, kind: kind, currentPageIndex: marker.pageIndex) {
                        self.callbacks.rehearsal.onDrop(id, kind, region)
                    } else {
                        pdfView.repositionOverlay()
                    }
                } else if let marker = self.callbacks.resolveInspectorData(id)?.marker,
                   let region = pdfView.resolveDrop(frame, kind: kind, currentPageIndex: marker.pageIndex) {
                    self.callbacks.onDropMarker(id, kind, region)
                } else {
                    pdfView.repositionOverlay()
                }
            }
            overlay.onInspectMarker = { [weak self] id, anchorView in
                self?.presentInspector(for: id, anchorView: anchorView)
            }
            overlay.onBuildContextMenu = { [weak self] id, anchorView in
                self?.buildContextMenu(for: id, anchorView: anchorView)
            }
        }

        func detach() {
            let center = NotificationCenter.default
            for observer in observers {
                center.removeObserver(observer)
            }
            observers.removeAll()
        }

        func loadIfNeeded(
            in pdfView: ScorePDFView,
            scoreID: UUID,
            pdfURL: URL,
            savedZoomFactor: Double,
            savedPageIndex: Int
        ) {
            guard loadedScoreID != scoreID || loadedPDFURL != pdfURL else { return }

            loadedScoreID = scoreID
            loadedPDFURL = pdfURL
            pdfView.closeActivePopover()

            isApplyingProgrammaticState = true
            defer {
                DispatchQueue.main.async { [weak self] in
                    self?.isApplyingProgrammaticState = false
                }
            }

            guard let document = PDFDocument(url: pdfURL) else {
                pdfView.document = nil
                controller.updateObservedMetrics(
                    pageIndex: 0,
                    pageCount: 0,
                    zoom: 1.0,
                    error: "Unable to open PDF at \(pdfURL.lastPathComponent)."
                )
                return
            }

            pdfView.document = document

            let targetZoom = savedZoomFactor > 0 ? savedZoomFactor : 1.0
            pdfView.applyZoomFactor(targetZoom)
            pdfView.goToPage(index: savedPageIndex)

            let resolvedPage = pdfView.currentPageIndex
            controller.updateObservedMetrics(
                pageIndex: resolvedPage,
                pageCount: document.pageCount,
                zoom: Double(pdfView.scaleFactor),
                error: nil
            )
        }

        private func presentRehearsalEditor(for marker: RehearsalMarker, anchorView: NSView) {
            pdfView?.showPopover(
                content: { [weak self, weak pdfView] in
                    RehearsalMarkerEditorView(
                        marker: marker,
                        onSave: { label, notes in
                            pdfView?.closeActivePopover()
                            self?.callbacks.rehearsal.onSave(marker.id, label, notes)
                        },
                        onDelete: {
                            pdfView?.closeActivePopover()
                            self?.callbacks.rehearsal.onDelete(marker.id)
                        },
                        onCancel: { pdfView?.closeActivePopover() }
                    )
                },
                relativeTo: anchorView,
                behavior: .transient
            )
        }

        private func presentInspector(for markerID: UUID, anchorView: NSView) {
            if let marker = callbacks.rehearsal.resolve(markerID) {
                presentRehearsalEditor(for: marker, anchorView: anchorView)
                return
            }
            guard let pdfView,
                  let ctx = callbacks.resolveInspectorData(markerID)
            else { return }

            pdfView.showPopover(
                content: { [weak self, weak pdfView] in
                    MarkerInspectorPopoverView(
                        marker: ctx.marker,
                        sections: ctx.sections,
                        activeRecording: ctx.activeRecording,
                        currentTimestamp: ctx.currentTimestamp,
                        canRestampCurrentTime: ctx.canRestampCurrentTime,
                        currentPlaybackSummary: { ctx.currentPlaybackSummary },
                        onSaveLabelAndSection: { label, sectionID in
                            self?.callbacks.onEditMarkerLabelAndSection(markerID, label, sectionID)
                        },
                        onNudge: { delta in
                            self?.callbacks.onNudgeTimestamp(markerID, delta)
                        },
                        onSetExactTime: { seconds in
                            self?.callbacks.onSetExactTimestamp(markerID, seconds)
                        },
                        onRestamp: {
                            self?.callbacks.onRestampMarker(markerID)
                        },
                        onClearTimestamp: {
                            self?.callbacks.onClearTimestamp(markerID)
                        },
                        onDelete: {
                            self?.callbacks.onDeleteMarker(markerID)
                        },
                        onClose: {
                            pdfView?.closeActivePopover()
                        }
                    )
                },
                relativeTo: anchorView,
                behavior: .transient
            )
        }

        private func buildContextMenu(for markerID: UUID, anchorView: NSView) -> NSMenu? {
            let menu = NSMenu()
            menu.autoenablesItems = false

            if let marker = callbacks.rehearsal.resolve(markerID) {
                menu.addItem(ClosureMenuItem(title: "Edit Rehearsal Marker…") { [weak self] in
                    self?.presentRehearsalEditor(for: marker, anchorView: anchorView)
                })
                menu.addItem(.separator())
                menu.addItem(ClosureMenuItem(title: "Delete Rehearsal Marker") { [weak self] in
                    self?.callbacks.rehearsal.onDelete(markerID)
                })
                return menu
            }

            guard let ctx = callbacks.resolveInspectorData(markerID) else { return nil }

            let inspectItem = ClosureMenuItem(title: "Edit / Inspect Marker…") { [weak self] in
                self?.presentInspector(for: markerID, anchorView: anchorView)
            }
            menu.addItem(inspectItem)

            if !ctx.sections.isEmpty {
                let sectionMenuItem = NSMenuItem(title: "Section", action: nil, keyEquivalent: "")
                let submenu = NSMenu()
                let noneItem = ClosureMenuItem(title: "None") { [weak self] in
                    self?.callbacks.onEditMarkerLabelAndSection(markerID, ctx.marker.label, nil)
                }
                noneItem.state = ctx.marker.sectionID == nil ? .on : .off
                submenu.addItem(noneItem)
                submenu.addItem(.separator())

                for section in ctx.sections.sorted(by: { $0.sortOrder < $1.sortOrder }) {
                    let item = ClosureMenuItem(title: section.name) { [weak self] in
                        self?.callbacks.onEditMarkerLabelAndSection(markerID, ctx.marker.label, section.id)
                    }
                    item.state = ctx.marker.sectionID == section.id ? .on : .off
                    submenu.addItem(item)
                }
                sectionMenuItem.submenu = submenu
                menu.addItem(sectionMenuItem)
            }

            if ctx.activeRecording != nil {
                menu.addItem(.separator())

                if ctx.currentTimestamp != nil {
                    let nudgeMenuItem = NSMenuItem(title: "Nudge Timestamp", action: nil, keyEquivalent: "")
                    let nudgeMenu = NSMenu()
                    for (label, delta) in [("-1.0s", -1.0), ("-0.5s", -0.5), ("+0.5s", 0.5), ("+1.0s", 1.0)] {
                        nudgeMenu.addItem(ClosureMenuItem(title: label) { [weak self] in
                            self?.callbacks.onNudgeTimestamp(markerID, delta)
                        })
                    }
                    nudgeMenuItem.submenu = nudgeMenu
                    menu.addItem(nudgeMenuItem)
                }

                let restampTitle = ctx.currentTimestamp == nil ? "Bind to Current Time" : "Re-stamp to Current Time"
                let restampItem = ClosureMenuItem(title: restampTitle) { [weak self] in
                    self?.callbacks.onRestampMarker(markerID)
                }
                restampItem.isEnabled = ctx.canRestampCurrentTime
                menu.addItem(restampItem)

                if ctx.currentTimestamp != nil {
                    menu.addItem(ClosureMenuItem(title: "Clear Timestamp (This Recording)") { [weak self] in
                        self?.callbacks.onClearTimestamp(markerID)
                    })
                }
            }

            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: "Delete Marker") { [weak self] in
                self?.callbacks.onDeleteMarker(markerID)
            })

            return menu
        }

        private func handleScaleChanged() {
            guard !isApplyingProgrammaticState, let pdfView else { return }
            let zoom = Double(pdfView.scaleFactor)
            controller.updateObservedMetrics(
                pageIndex: pdfView.currentPageIndex,
                pageCount: pdfView.document?.pageCount ?? 0,
                zoom: zoom
            )
            onZoomChanged(zoom)
        }

        private func handlePageChanged() {
            guard !isApplyingProgrammaticState, let pdfView else { return }
            let pageIndex = pdfView.currentPageIndex
            controller.updateObservedMetrics(
                pageIndex: pageIndex,
                pageCount: pdfView.document?.pageCount ?? 0,
                zoom: Double(pdfView.scaleFactor)
            )
            onPageChanged(pageIndex)
        }
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke() {
        handler()
    }
}
