import AppKit
import PDFKit
import SwiftUI

final class ScorePDFView: PDFView {
    static let minZoomFactor: CGFloat = 0.25
    static let maxZoomFactor: CGFloat = 4.0

    let markerOverlay = MarkerOverlayView(frame: .zero)

    var isAddMarkerMode: Bool = false {
        didSet {
            if oldValue != isAddMarkerMode {
                window?.invalidateCursorRects(for: self)
                repositionOverlay()
            }
        }
    }

    var onCanvasClickToPlace: ((Int, Double, Double) -> Void)?

    private var currentItems: [MarkerDisplayItem] = []
    private var currentDraft: DraftMarkerPlacement?
    private var overlayObservers: [NSObjectProtocol] = []
    private weak var observedScrollClipView: NSClipView?
    private var activePopover: NSPopover?
    private var popoverDelegate: PopoverCloseDelegate?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureDefaults()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDefaults()
    }

    deinit {
        removeOverlayObservers()
    }

    private func configureDefaults() {
        autoScales = false
        displaysPageBreaks = true
        pageBreakMargins = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        minScaleFactor = Self.minZoomFactor
        maxScaleFactor = Self.maxZoomFactor
        backgroundColor = NSColor.controlBackgroundColor
        postsFrameChangedNotifications = true
        clipsToBounds = true

        markerOverlay.frame = bounds
        markerOverlay.autoresizingMask = [.width, .height]
        addSubview(markerOverlay)

        installOverlayObservers()
    }

    override func layout() {
        super.layout()
        ensureOverlayOnTop()
        observeScrollViewIfNeeded()
        repositionOverlay()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isAddMarkerMode {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let wantsPlacement = isAddMarkerMode || event.modifierFlags.contains(.option)
        if wantsPlacement,
           let document,
           let page = self.page(for: convert(event.locationInWindow, from: nil), nearest: false) {
            let viewPoint = convert(event.locationInWindow, from: nil)
            let pageIndex = document.index(for: page)
            if pageIndex != NSNotFound {
                let pdfPoint = convert(viewPoint, to: page)
                let (nx, ny) = CoordinateMath.normalizedPoint(from: pdfPoint, on: page)
                onCanvasClickToPlace?(pageIndex, nx, ny)
                return
            }
        }
        super.mouseDown(with: event)
    }

    // MARK: - Overlay Synchronization

    func updateMarkers(_ items: [MarkerDisplayItem], draft: DraftMarkerPlacement?) {
        currentItems = items
        currentDraft = draft
        ensureOverlayOnTop()
        repositionOverlay()
    }

    /// Shows the draft pill right away instead of waiting for SwiftUI to pass the draft back
    /// through `updateMarkers`, and returns it for use as a popover anchor.
    func showDraft(_ draft: DraftMarkerPlacement) -> NSView? {
        currentDraft = draft
        ensureOverlayOnTop()
        repositionOverlay()
        return markerOverlay.currentDraftPillView()
    }

    func repositionOverlay() {
        markerOverlay.frame = overlayFrame()
        markerOverlay.repositionPills(
            in: self,
            items: currentItems,
            draftPlacement: currentDraft,
            isAddMarkerMode: isAddMarkerMode
        )
    }

    private func overlayFrame() -> NSRect {
        if let scrollView = findEnclosingScrollView(in: self) {
            let clipFrame = convert(scrollView.contentView.frame, from: scrollView)
            let clipped = bounds.intersection(clipFrame)
            if !clipped.isNull && !clipped.isEmpty {
                return clipped
            }
        }
        return bounds
    }

    func resolveDropPoint(_ overlayPoint: CGPoint) -> (pageIndex: Int, normalizedX: Double, normalizedY: Double)? {
        guard let document else { return nil }
        let viewPoint = convert(overlayPoint, from: markerOverlay)
        guard let page = self.page(for: viewPoint, nearest: true) else { return nil }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return nil }
        let pdfPoint = convert(viewPoint, to: page)
        let (nx, ny) = CoordinateMath.normalizedPoint(from: pdfPoint, on: page)
        return (pageIndex, nx, ny)
    }

    func isMarkerComfortablyVisible(_ marker: Marker) -> Bool {
        guard let document,
              marker.pageIndex >= 0,
              marker.pageIndex < document.pageCount,
              let page = document.page(at: marker.pageIndex)
        else { return false }

        guard visiblePages.contains(page) else { return false }

        let pdfPoint = CoordinateMath.pdfPoint(
            fromNormalizedX: marker.normalizedX,
            normalizedY: marker.normalizedY,
            on: page
        )
        let viewPoint = convert(pdfPoint, from: page)
        let verticalMargin = min(max(bounds.height * 0.12, 24), 96)
        let comfortableRect = bounds.insetBy(dx: 12, dy: verticalMargin)
        return comfortableRect.contains(viewPoint)
    }

    func navigateToMarker(_ marker: Marker, pulse: Bool = true) {
        guard let document,
              marker.pageIndex >= 0,
              marker.pageIndex < document.pageCount,
              let page = document.page(at: marker.pageIndex)
        else { return }

        let pdfPoint = CoordinateMath.pdfPoint(
            fromNormalizedX: marker.normalizedX,
            normalizedY: marker.normalizedY,
            on: page
        )

        if displayMode == .singlePage {
            go(to: page)
        } else {
            let cropBox = page.bounds(for: .cropBox)
            let upperThirdOffset = (bounds.height * 0.25) / max(scaleFactor, Self.minZoomFactor)
            let adjustedY = min(pdfPoint.y + upperThirdOffset, cropBox.maxY)
            let destination = PDFDestination(page: page, at: CGPoint(x: pdfPoint.x, y: adjustedY))
            go(to: destination)
        }

        repositionOverlay()
        if pulse {
            DispatchQueue.main.async { [weak self] in
                self?.repositionOverlay()
                self?.markerOverlay.pulseMarker(id: marker.id)
            }
        }
    }

    // MARK: - Popover Presentation

    func showPopover<Content: View>(
        @ViewBuilder content: () -> Content,
        relativeTo anchorView: NSView,
        behavior: NSPopover.Behavior = .transient,
        onClose: (() -> Void)? = nil
    ) {
        closeActivePopover()

        let popover = NSPopover()
        popover.behavior = behavior
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: content())

        let delegate = PopoverCloseDelegate { [weak self] in
            self?.activePopover = nil
            self?.popoverDelegate = nil
            onClose?()
        }
        popover.delegate = delegate

        activePopover = popover
        popoverDelegate = delegate
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY)
    }

    func closeActivePopover() {
        popoverDelegate = nil
        activePopover?.performClose(nil)
        activePopover = nil
    }

    // MARK: - Display & Zoom

    func applyDisplayStyle(_ style: PDFDisplayStyle) {
        let targetMode: PDFDisplayMode
        let targetBook: Bool
        switch style {
        case .singlePage:
            targetMode = .singlePage
            targetBook = false
        case .continuous:
            targetMode = .singlePageContinuous
            targetBook = false
        case .twoPageSpread:
            targetMode = .twoUpContinuous
            targetBook = true
        }

        if displayMode != targetMode {
            displayMode = targetMode
        }
        if displaysAsBook != targetBook {
            displaysAsBook = targetBook
        }
        repositionOverlay()
    }

    func applyZoomFactor(_ factor: Double) {
        autoScales = false
        let clamped = min(max(CGFloat(factor), Self.minZoomFactor), Self.maxZoomFactor)
        if abs(scaleFactor - clamped) > 0.005 {
            scaleFactor = clamped
        }
        repositionOverlay()
    }

    func stepZoom(multiplier: CGFloat) -> Double {
        autoScales = false
        let next = min(max(scaleFactor * multiplier, Self.minZoomFactor), Self.maxZoomFactor)
        scaleFactor = next
        repositionOverlay()
        return Double(next)
    }

    @discardableResult
    func fitWidth() -> Double {
        guard let page = currentPage ?? document?.page(at: 0) else {
            return Double(scaleFactor)
        }
        let pageBounds = page.bounds(for: .cropBox)
        let availableWidth = max(bounds.width - 36, 100)
        guard pageBounds.width > 0 else { return Double(scaleFactor) }

        let targetWidth: CGFloat
        if displayMode == .twoUp || displayMode == .twoUpContinuous {
            targetWidth = pageBounds.width * 2 + 24
        } else {
            targetWidth = pageBounds.width
        }

        autoScales = false
        let fitted = min(max(availableWidth / targetWidth, Self.minZoomFactor), Self.maxZoomFactor)
        scaleFactor = fitted
        repositionOverlay()
        return Double(fitted)
    }

    func goToPage(index: Int) {
        guard let document, document.pageCount > 0 else { return }
        let clamped = min(max(index, 0), document.pageCount - 1)
        if let page = document.page(at: clamped) {
            go(to: page)
        }
        repositionOverlay()
    }

    var currentPageIndex: Int {
        guard let document, let page = currentPage else { return 0 }
        let idx = document.index(for: page)
        return idx == NSNotFound ? 0 : idx
    }

    // MARK: - Private Scroll & View Observation

    private func ensureOverlayOnTop() {
        if markerOverlay.superview !== self {
            addSubview(markerOverlay)
        } else if subviews.last !== markerOverlay {
            addSubview(markerOverlay, positioned: .above, relativeTo: nil)
        }
    }

    private func installOverlayObservers() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            .PDFViewScaleChanged,
            .PDFViewPageChanged,
            .PDFViewDisplayModeChanged,
            NSView.frameDidChangeNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.repositionOverlay()
                }
            }
            overlayObservers.append(token)
        }
        observeScrollViewIfNeeded()
    }

    private func observeScrollViewIfNeeded() {
        guard let scrollView = findEnclosingScrollView(in: self) else { return }
        let clipView = scrollView.contentView
        guard observedScrollClipView !== clipView else { return }

        clipView.postsBoundsChangedNotifications = true
        observedScrollClipView = clipView

        let token = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionOverlay()
            }
        }
        overlayObservers.append(token)
    }

    private func findEnclosingScrollView(in view: NSView) -> NSScrollView? {
        for subview in view.subviews {
            if let sv = subview as? NSScrollView {
                return sv
            }
            if let found = findEnclosingScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    private func removeOverlayObservers() {
        let center = NotificationCenter.default
        for token in overlayObservers {
            center.removeObserver(token)
        }
        overlayObservers.removeAll()
    }
}

private final class PopoverCloseDelegate: NSObject, NSPopoverDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func popoverDidClose(_ notification: Notification) {
        onClose()
    }
}
