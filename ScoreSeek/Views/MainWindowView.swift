import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Keeps the active marker in step with playback. The time changes several times a second, so it's observed
/// here instead of in `MainWindowView`: rebuilding the whole window that often closes open submenus.
private struct PlaybackTimeObserver: View {
    let playbackEngine: WebPlaybackEngine
    let session: ScoreSessionController

    var body: some View {
        Color.clear
            .onChange(of: playbackEngine.currentTime) { _, _ in
                session.refreshActiveMarker(allowAutoFollow: true)
            }
    }
}

/// A re-stamp awaiting confirmation. Holds the time from when it was requested, since playback continues meanwhile.
private struct PendingRestamp {
    let markerID: UUID
    let markerLabel: String
    let recordingID: UUID
    let timestamp: MarkerTimestamp
    let oldSummary: String
    let newSummary: String
}

/// A timestamp awaiting confirmation before it's cleared.
private struct PendingClear {
    let markerID: UUID
    let markerLabel: String
    let recordingID: UUID
    let recordingName: String
    let summary: String
}

struct MainWindowView: View {
    static let minimumWidth: CGFloat = 960

    @Bindable var libraryStore: LibraryStore
    @Bindable var playbackEngine: WebPlaybackEngine
    @Bindable var pdfController: PDFViewerController
    @Bindable var session: ScoreSessionController
    @Binding var isSidebarVisible: Bool
    @Binding var isWebDrawerOpen: Bool
    @Binding var isAddMarkerMode: Bool
    @Binding var showAddURLSheet: Bool
    let markerSearchFocusTrigger: Int

    // The widths last chosen by the user. Panels may be narrower while the window lacks space for them.
    @AppStorage("sidebarWidth") private var requestedSidebarWidth = Double(PanelWidthLimits.sidebar.standard)
    @AppStorage("webDrawerWidth") private var requestedDrawerWidth = Double(PanelWidthLimits.drawer.standard)
    @State private var sidebarTab: SidebarTab = .markers
    @State private var draftPlacement: MarkerRegion?
    @State private var isDropTargeted: Bool = false
    @State private var showManageRecordingsSheet: Bool = false
    @State private var pendingPlaylistImport: PlaylistImportDraft?
    @State private var drawerStatusMessage: String?
    @State private var pendingRestamp: PendingRestamp?
    @State private var pendingClear: PendingClear?

    private var isRehearsalMode: Bool { sidebarTab == .rehearsal }

    private func shownPanelWidths(inWindowOfWidth windowWidth: CGFloat) -> PanelWidths {
        PanelWidths(
            sidebar: isSidebarVisible ? requestedSidebarWidth : nil,
            drawer: isWebDrawerOpen ? requestedDrawerWidth : nil
        ).fitted(inWindowOfWidth: windowWidth)
    }

    /// Remembers the widths of the panels that are showing. Both are saved, so that dragging one edge never
    /// moves the other panel's.
    private func savePanelWidths(_ widths: PanelWidths) {
        if let sidebar = widths.sidebar { requestedSidebarWidth = sidebar }
        if let drawer = widths.drawer { requestedDrawerWidth = drawer }
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let windowWidth = geometry.size.width
                let panelWidths = shownPanelWidths(inWindowOfWidth: windowWidth)
                HStack(spacing: 0) {
                    if let sidebarWidth = panelWidths.sidebar {
                        SidebarView(
                            libraryStore: libraryStore,
                            selectedTab: $sidebarTab,
                            width: sidebarWidth,
                            activeRecording: session.activeRecording,
                            activeMarkerID: session.activeMarkerID,
                            canRestampCurrentTime: session.canStampCurrentTime,
                            currentPlaybackSummary: { session.currentStampSummary },
                            markerSearchFocusTrigger: markerSearchFocusTrigger,
                            onFocusScore: { pdfController.focusScore() },
                            onImportPDF: presentImportPDFPanel,
                            onSelectScore: selectScore,
                            onJumpToMarker: { marker in
                                session.jumpToMarker(marker, pulse: true)
                            },
                            onRestampMarker: requestRestamp,
                            onNudgeMarker: nudgeMarkerTimestamp,
                            onSetExactMarkerTime: setExactMarkerTimestamp,
                            onClearMarkerTimestamp: requestClearTimestamp,
                            onDeleteMarker: { id in libraryStore.deleteMarker(id: id) },
                            onShowRehearsalMarker: { pdfController.navigateToMarker($0) }
                        )
                        PanelDivider(
                            label: "Sidebar Width",
                            edge: .leading,
                            width: sidebarWidth,
                            onResize: { width in
                                savePanelWidths(panelWidths.resizingSidebar(to: width, inWindowOfWidth: windowWidth))
                            },
                            onReset: { requestedSidebarWidth = PanelWidthLimits.sidebar.standard }
                        )
                    }

                    pdfViewport
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        // The score scrolls beneath the toolbar, which macOS makes translucent.
                        .ignoresSafeArea(edges: .top)

                    if let drawerWidth = panelWidths.drawer {
                        PanelDivider(
                            label: "Web Player Width",
                            edge: .trailing,
                            width: drawerWidth,
                            onResize: { width in
                                savePanelWidths(panelWidths.resizingDrawer(to: width, inWindowOfWidth: windowWidth))
                            },
                            onReset: { requestedDrawerWidth = PanelWidthLimits.drawer.standard }
                        )
                    }

                    YouTubeDrawerView(
                        engine: playbackEngine,
                        openWidth: panelWidths.drawer,
                        statusMessage: drawerStatusMessage,
                        onAddCurrentTrack: addCurrentTrackFromDrawer,
                        onAddCurrentPlaylist: importCurrentPlaylistFromDrawer,
                        onClose: { isWebDrawerOpen = false }
                    )
                }
            }

            Divider()

            PlaybackBarView(
                engine: playbackEngine,
                activeScore: libraryStore.activeScore,
                activeRecording: session.activeRecording,
                activeTrackID: session.resolvedActiveTrack?.id,
                canJumpPreviousMarker: { session.canJumpPreviousMarker },
                canJumpNextMarker: { session.canJumpNextMarker },
                isAddMarkerMode: isAddMarkerMode,
                isDrawerOpen: $isWebDrawerOpen,
                onSelectRecording: { id in
                    session.switchRecording(to: id)
                },
                onSelectTrack: { track in
                    session.loadTrack(track, seekTo: 0, shouldPlay: playbackEngine.isPlaying)
                },
                onTogglePlayPause: {
                    session.togglePlayPause()
                },
                onPreviousMarker: {
                    session.jumpToPreviousMappedMarker()
                },
                onNextMarker: {
                    session.jumpToNextMappedMarker()
                },
                onAddTrackByURL: openAddURLSheet,
                onManageRecordings: {
                    showManageRecordingsSheet = true
                },
                onAddCurrentTrackToRecording: addCurrentTrackFromDrawer
            )
        }
        .frame(minWidth: Self.minimumWidth, minHeight: 640)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08))
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleFileDrop)
        .toolbar {
            toolbarContent
        }
        .sheet(isPresented: $showAddURLSheet) {
            AddRecordingFromURLSheet(
                hasActiveRecording: session.activeRecording != nil,
                defaultRecordingNumber: (libraryStore.activeScore?.recordings.count ?? 0) + 1,
                onImportSingleTrack: { track, recordingName, createNew, sourceURL in
                    showAddURLSheet = false
                    if createNew || session.activeRecording == nil {
                        session.createRecording(name: recordingName, sourceURL: sourceURL, tracks: [track])
                    } else {
                        session.appendTracksToActiveRecording([track], defaultRecordingName: recordingName)
                        session.loadTrack(track, seekTo: 0, shouldPlay: false)
                    }
                },
                onExtractedPlaylist: { draft in
                    showAddURLSheet = false
                    DispatchQueue.main.async {
                        pendingPlaylistImport = draft
                    }
                },
                onOpenInWebPlayer: { url in
                    showAddURLSheet = false
                    isWebDrawerOpen = true
                    playbackEngine.navigate(to: url)
                },
                onCancel: {
                    showAddURLSheet = false
                }
            )
        }
        .sheet(item: $pendingPlaylistImport) { draft in
            PlaylistImportConfirmationSheet(
                draft: draft,
                hasActiveRecording: session.activeRecording != nil,
                defaultRecordingNumber: (libraryStore.activeScore?.recordings.count ?? 0) + 1,
                onConfirm: { name, createNew, tracks in
                    pendingPlaylistImport = nil
                    if createNew || session.activeRecording == nil {
                        session.createRecording(
                            name: name,
                            sourceURL: draft.sourceURL?.absoluteString,
                            tracks: tracks
                        )
                    } else {
                        session.appendTracksToActiveRecording(tracks, defaultRecordingName: name)
                    }
                },
                onCancel: {
                    pendingPlaylistImport = nil
                }
            )
        }
        .sheet(isPresented: $showManageRecordingsSheet) {
            ManageRecordingsSheet(
                libraryStore: libraryStore,
                session: session,
                onDismiss: { showManageRecordingsSheet = false }
            )
        }
        .alert(
            "Re-stamp Marker?",
            isPresented: Binding(
                get: { pendingRestamp != nil },
                set: { if !$0 { pendingRestamp = nil } }
            ),
            presenting: pendingRestamp
        ) { pending in
            Button("Re-stamp") {
                stampMarker(id: pending.markerID, inRecordingID: pending.recordingID, timestamp: pending.timestamp)
                pendingRestamp = nil
            }
            Button("Cancel", role: .cancel) {
                pendingRestamp = nil
            }
        } message: { pending in
            Text("This changes the timestamp of \"\(pending.markerLabel)\" from \(pending.oldSummary) to \(pending.newSummary).")
        }
        .alert(
            "Clear Timestamp?",
            isPresented: Binding(
                get: { pendingClear != nil },
                set: { if !$0 { pendingClear = nil } }
            ),
            presenting: pendingClear
        ) { pending in
            Button("Clear", role: .destructive) {
                libraryStore.clearTimestamp(forMarkerID: pending.markerID, inRecordingID: pending.recordingID)
                pendingClear = nil
            }
            Button("Cancel", role: .cancel) {
                pendingClear = nil
            }
        } message: { pending in
            Text("This removes the timestamp of \"\(pending.markerLabel)\" (\(pending.summary)) in \"\(pending.recordingName)\". The marker and its timestamps in other recordings are kept.")
        }
        .onAppear {
            if libraryStore.activeScore == nil {
                sidebarTab = .library
            }
            session.syncForActiveScore()
            if playbackEngine.currentURL == nil {
                playbackEngine.openYouTubeMusicHome()
            }
        }
        .onChange(of: isRehearsalMode) { _, _ in
            // A popover may belong to a marker that is about to disappear, or to a draft of the other kind.
            draftPlacement = nil
            pdfController.closePopover()
        }
        .onChange(of: libraryStore.activeScore?.id) { _, newID in
            draftPlacement = nil
            pdfController.closePopover()
            if newID == nil {
                sidebarTab = .library
            }
            session.syncForActiveScore()
        }
        .background {
            PlaybackTimeObserver(playbackEngine: playbackEngine, session: session)
        }
        .onChange(of: playbackEngine.currentVideoID) { _, _ in
            session.refreshActiveMarker(allowAutoFollow: true)
        }
        .onChange(of: playbackEngine.isAdPlaying) { _, _ in
            session.refreshActiveMarker(allowAutoFollow: false)
        }
        .onChange(of: libraryStore.activeScore?.markers) { _, _ in
            session.refreshActiveMarker(allowAutoFollow: false)
        }
        .onChange(of: libraryStore.activeScore?.recordings) { _, _ in
            session.refreshActiveMarker(allowAutoFollow: false)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isSidebarVisible.toggle()
                }
            } label: {
                Label("Toggle Sidebar", systemImage: "sidebar.left")
            }
            .help("Toggle Sidebar (⌥⌘S)")

            Menu {
                if libraryStore.sortedScoreSummaries.isEmpty {
                    Text("No Scores in Library")
                } else {
                    ForEach(libraryStore.sortedScoreSummaries) { summary in
                        Button {
                            selectScore(summary.id)
                        } label: {
                            if summary.id == libraryStore.activeScore?.id {
                                Label(summary.title, systemImage: "checkmark")
                            } else {
                                Text(summary.title)
                            }
                        }
                    }
                }
                Divider()
                Button("Import PDF Score…", action: presentImportPDFPanel)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.richtext")
                    Text(libraryStore.activeScore?.title ?? "Select Score")
                        .lineLimit(1)
                }
                .frame(maxWidth: 220, alignment: .leading)
            }
            .help("Switch Score")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $isAddMarkerMode) {
                Label("Add Marker", systemImage: isAddMarkerMode ? "mappin.circle.fill" : "mappin.and.ellipse")
            }
            .toggleStyle(.button)
            .disabled(libraryStore.activeScore == nil)
            .help("Toggle Add / Sync Marker Mode (A). You can also Option-click anytime.")

            Toggle(isOn: $session.isAutoFollowEnabled) {
                Label("Follow", systemImage: session.isAutoFollowEnabled ? "location.fill" : "location")
            }
            .toggleStyle(.button)
            .disabled(libraryStore.activeScore == nil)
            .help("Toggle Auto-Follow PDF Scrolling (F)")

            ControlGroup {
                Button {
                    pdfController.zoomOut()
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .help("Zoom Out (⌘-)")

                Button {
                    pdfController.fitWidth()
                } label: {
                    Text("\(Int((pdfController.zoomFactor * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(minWidth: 38)
                }
                .help("Fit Width (⌘0)")

                Button {
                    pdfController.zoomIn()
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .help("Zoom In (⌘+)")
            }
            .disabled(libraryStore.activeScore == nil)

            Button {
                isWebDrawerOpen.toggle()
            } label: {
                Label("Web Player", systemImage: isWebDrawerOpen ? "sidebar.right" : "music.note.tv")
            }
            .help("Toggle YouTube Music Web Player Drawer (W)")
        }
    }

    // MARK: - PDF Viewport

    @ViewBuilder
    private var pdfViewport: some View {
        if let score = libraryStore.activeScore {
            switch libraryStore.activePDFStatus {
            case .resolved(let url, _):
                ZStack(alignment: .bottomTrailing) {
                    PDFScoreView(
                        scoreID: score.id,
                        pdfURL: url,
                        savedZoomFactor: score.viewState.zoomFactor,
                        savedPageIndex: score.viewState.lastPageIndex,
                        isAddMarkerMode: isAddMarkerMode,
                        isRehearsalMode: isRehearsalMode,
                        markerItems: markerDisplayItems(for: score),
                        draftPlacement: draftPlacement,
                        controller: pdfController,
                        callbacks: pdfMarkerCallbacks,
                        onZoomChanged: { zoom in
                            libraryStore.updateActiveScoreViewState { $0.zoomFactor = zoom }
                        },
                        onPageChanged: { pageIndex in
                            libraryStore.updateActiveScoreViewState { $0.lastPageIndex = pageIndex }
                        }
                    )

                    HStack(spacing: 8) {
                        if isRehearsalMode {
                            Label(
                                isAddMarkerMode ? "Rehearsal Mode — Drag to mark a passage" : "Rehearsal Mode",
                                systemImage: "music.note.list"
                            )
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.pink, in: Capsule())
                        } else if isAddMarkerMode {
                            Label("Add / Sync Mode — Click to place or bind", systemImage: "mappin.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.accentColor, in: Capsule())
                        }

                        if pdfController.pageCount > 0 {
                            Text("p. \(pdfController.currentPageIndex + 1) / \(pdfController.pageCount)")
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.regularMaterial, in: Capsule())
                        }
                    }
                    .padding(12)
                }
                .overlay {
                    if let error = pdfController.loadError {
                        missingPDFBanner(
                            title: "Could Not Open PDF",
                            message: error
                        )
                    }
                }

            case .missing(let lastKnownPath):
                missingPDFBanner(
                    title: "PDF File Missing",
                    message: "Could not locate \"\(URL(fileURLWithPath: lastKnownPath).lastPathComponent)\" at \(lastKnownPath). Your recordings and markers are intact."
                )

            case nil:
                ProgressView("Loading score…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            emptyLibraryState
        }
    }

    private var emptyLibraryState: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Welcome to score-seek")
                .font(.title2.weight(.semibold))
            Text("Import a sheet music PDF (or drag and drop one onto this window) to get started.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button("Import PDF Score…", action: presentImportPDFPanel)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func missingPDFBanner(title: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.questionmark")
                .font(.system(size: 38))
                .foregroundStyle(.orange)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Button("Relocate PDF…", action: presentRelocatePDFPanel)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .background(.background)
    }

    // MARK: - Marker Display & Callbacks

    private func markerDisplayItems(for score: Score) -> [MarkerDisplayItem] {
        let recording = session.activeRecording
        let activeID = session.activeMarkerID
        let rehearsalItems = isRehearsalMode ? score.rehearsalMarkers.map(MarkerDisplayItem.init(rehearsalMarker:)) : []
        return rehearsalItems + score.markers.map { marker in
            let ts = recording?.timestamps[marker.id]
            let tooltip: String
            if let ts, let recording {
                if recording.tracks.count > 1,
                   let trackIdx = recording.tracks.firstIndex(where: { $0.id == ts.trackID }) {
                    tooltip = "\(marker.label) — T\(trackIdx + 1) \(TimeFormatting.format(ts.timeSeconds))"
                } else {
                    tooltip = "\(marker.label) — \(TimeFormatting.format(ts.timeSeconds))"
                }
            } else {
                tooltip = "\(marker.label) — Option-click to bind to current time"
            }

            return MarkerDisplayItem(
                marker: marker,
                isMapped: ts != nil,
                isActive: marker.id == activeID,
                tooltip: tooltip
            )
        }
    }

    private var pdfMarkerCallbacks: PDFMarkerCallbacks {
        PDFMarkerCallbacks(
            onBeginPlacement: beginMarkerPlacement,
            onSelectMappedMarker: { markerID in
                session.seekToMarker(id: markerID)
            },
            onBindMarker: { markerID in
                bindOrRestampMarker(id: markerID)
            },
            onSyncMarker: { markerID in
                session.syncClickBlockReason ?? bindOrRestampMarker(id: markerID)
            },
            canBindMarkers: { session.currentStampTarget != nil },
            onDropMarker: { markerID, kind, region in
                libraryStore.setMarkerRegion(
                    id: markerID,
                    region: region,
                    actionName: kind == .move ? "Move Marker" : "Resize Marker"
                )
            },
            onEditMarkerLabelAndSection: { markerID, label, sectionID in
                libraryStore.updateMarker(id: markerID, label: label, sectionID: .some(sectionID))
            },
            onNudgeTimestamp: { markerID, delta in
                nudgeMarkerTimestamp(id: markerID, delta: delta)
            },
            onSetExactTimestamp: { markerID, seconds in
                setExactMarkerTimestamp(id: markerID, seconds: seconds)
            },
            onRestampMarker: requestRestamp,
            onClearTimestamp: requestClearTimestamp,
            onDeleteMarker: { markerID in
                libraryStore.deleteMarker(id: markerID)
            },
            resolveInspectorData: { markerID in
                guard let score = libraryStore.activeScore,
                      let marker = score.markers.first(where: { $0.id == markerID })
                else { return nil }
                return MarkerInspectorContext(
                    marker: marker,
                    sections: score.sections,
                    activeRecording: session.activeRecording,
                    currentTimestamp: session.activeRecording?.timestamps[markerID],
                    canRestampCurrentTime: session.currentStampTarget != nil,
                    currentPlaybackSummary: session.currentStampSummary
                )
            },
            rehearsal: RehearsalMarkerCallbacks(
                resolve: { id in
                    libraryStore.activeScore?.rehearsalMarkers.first { $0.id == id }
                },
                onDrop: { id, kind, region in
                    libraryStore.setRehearsalMarkerRegion(
                        id: id,
                        region: region,
                        actionName: kind == .move ? "Move Rehearsal Marker" : "Resize Rehearsal Marker"
                    )
                },
                onSave: { id, label, notes in
                    libraryStore.updateRehearsalMarker(id: id, label: label, notes: .some(notes))
                },
                onDelete: { libraryStore.deleteRehearsalMarker(id: $0) }
            )
        )
    }

    /// Captures the timestamp at mouse-down if playing; the returned closure names and saves the marker once drawn.
    private func beginMarkerPlacement() -> (MarkerRegion) -> Void {
        if isRehearsalMode { return nameRehearsalMarker }

        let captured = session.placementStampTarget
        let unmappedReason = session.placementUnmappedReason
        let capturedSummary: String? = captured.map { target in
            let timeStr = TimeFormatting.format(target.timeSeconds, includeTenths: true)
            if let rec = session.activeRecording,
               rec.tracks.count > 1,
               let idx = rec.tracks.firstIndex(where: { $0.id == target.track.id }) {
                return "\(rec.name) • T\(idx + 1) \(timeStr)"
            }
            return "\(session.activeRecording?.name ?? "Recording") • \(timeStr)"
        }

        return { region in
            nameMarker(
                in: region,
                captured: captured,
                capturedSummary: capturedSummary,
                unmappedReason: unmappedReason
            )
        }
    }

    private func nameRehearsalMarker(in region: MarkerRegion) {
        guard let score = libraryStore.activeScore else { return }
        draftPlacement = region

        DispatchQueue.main.async {
            pdfController.presentRehearsalNamingPopover(
                for: region,
                initialLabel: pdfController.labelText(in: region) ?? "",
                suggestedLabel: score.nextRehearsalLabel,
                onCommit: { label, notes in
                    draftPlacement = nil
                    libraryStore.addRehearsalMarker(label: label, region: region, notes: notes)
                },
                onCancel: {
                    draftPlacement = nil
                }
            )
        }
    }

    private func nameMarker(
        in region: MarkerRegion,
        captured: (recordingID: UUID, track: Track, timeSeconds: Double)?,
        capturedSummary: String?,
        unmappedReason: String
    ) {
        guard let score = libraryStore.activeScore else { return }

        let preceding = AutoLabeler.precedingMarker(
            in: score.markers,
            pageIndex: region.pageIndex,
            normalizedX: region.normalizedX,
            normalizedY: region.normalizedY
        )
        let suggested = AutoLabeler.nextLabel(after: preceding?.label, totalMarkerCount: score.markers.count)
        let defaultSectionID = preceding?.sectionID

        draftPlacement = region

        DispatchQueue.main.async {
            pdfController.presentNamingPopover(
                for: region,
                initialLabel: pdfController.labelText(in: region) ?? "",
                suggestedLabel: suggested,
                sections: score.sections,
                initialSectionID: defaultSectionID,
                capturedTimestampSummary: capturedSummary,
                unmappedReason: unmappedReason,
                onCommit: { enteredLabel, sectionID in
                    draftPlacement = nil
                    let timestamp = captured.map {
                        MarkerTimestamp(trackID: $0.track.id, timeSeconds: $0.timeSeconds)
                    }
                    libraryStore.addMarker(
                        label: enteredLabel,
                        pageIndex: region.pageIndex,
                        normalizedX: region.normalizedX,
                        normalizedY: region.normalizedY,
                        size: region.size,
                        sectionID: sectionID,
                        recordingID: captured?.recordingID,
                        timestamp: timestamp
                    )
                    session.refreshActiveMarker(allowAutoFollow: false)
                },
                onCancel: {
                    draftPlacement = nil
                }
            )
        }
    }

    @discardableResult
    private func bindOrRestampMarker(id markerID: UUID) -> String? {
        guard let target = session.currentStampTarget else {
            return session.stampBlockReason ?? "Unable to bind marker right now."
        }
        stampMarker(
            id: markerID,
            inRecordingID: target.recordingID,
            timestamp: MarkerTimestamp(trackID: target.track.id, timeSeconds: target.timeSeconds)
        )
        return nil
    }

    private func stampMarker(id markerID: UUID, inRecordingID recordingID: UUID, timestamp: MarkerTimestamp) {
        libraryStore.setTimestamp(
            forMarkerID: markerID,
            inRecordingID: recordingID,
            timestamp: timestamp,
            actionName: "Stamp Marker"
        )
        session.refreshActiveMarker(allowAutoFollow: false)
    }

    /// Stamps from a menu or the inspector: asks first if that would overwrite an existing timestamp.
    private func requestRestamp(id markerID: UUID) {
        guard let recording = session.activeRecording,
              let existing = recording.timestamps[markerID],
              let marker = libraryStore.activeScore?.markers.first(where: { $0.id == markerID })
        else {
            bindOrRestampMarker(id: markerID)
            return
        }
        guard let target = session.currentStampTarget else { return }
        let timestamp = MarkerTimestamp(trackID: target.track.id, timeSeconds: target.timeSeconds)
        pendingRestamp = PendingRestamp(
            markerID: markerID,
            markerLabel: marker.label,
            recordingID: target.recordingID,
            timestamp: timestamp,
            oldSummary: timestampSummary(existing, in: recording),
            newSummary: timestampSummary(timestamp, in: recording)
        )
    }

    private func timestampSummary(_ timestamp: MarkerTimestamp, in recording: Recording) -> String {
        let time = TimeFormatting.format(timestamp.timeSeconds, includeTenths: true)
        guard recording.tracks.count > 1,
              let index = recording.tracks.firstIndex(where: { $0.id == timestamp.trackID })
        else { return time }
        return "T\(index + 1) \(time)"
    }

    private func nudgeMarkerTimestamp(id markerID: UUID, delta: Double) {
        guard let recordingID = session.activeRecording?.id else { return }
        libraryStore.nudgeTimestamp(forMarkerID: markerID, inRecordingID: recordingID, deltaSeconds: delta)
    }

    private func setExactMarkerTimestamp(id markerID: UUID, seconds: Double) {
        guard let recording = session.activeRecording,
              let existing = recording.timestamps[markerID]
        else { return }
        libraryStore.setTimestamp(
            forMarkerID: markerID,
            inRecordingID: recording.id,
            timestamp: MarkerTimestamp(trackID: existing.trackID, timeSeconds: seconds),
            actionName: "Edit Timestamp"
        )
    }

    private func requestClearTimestamp(id markerID: UUID) {
        guard let recording = session.activeRecording,
              let existing = recording.timestamps[markerID],
              let marker = libraryStore.activeScore?.markers.first(where: { $0.id == markerID })
        else { return }
        pendingClear = PendingClear(
            markerID: markerID,
            markerLabel: marker.label,
            recordingID: recording.id,
            recordingName: recording.name,
            summary: timestampSummary(existing, in: recording)
        )
    }

    // MARK: - Add URL Sheet Trigger

    private func openAddURLSheet() {
        showAddURLSheet = true
    }

    // MARK: - Drawer Imports

    private func showDrawerStatus(_ message: String) {
        drawerStatusMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if drawerStatusMessage == message {
                drawerStatusMessage = nil
            }
        }
    }

    private func addCurrentTrackFromDrawer() {
        guard libraryStore.activeScore != nil else {
            showDrawerStatus("Open or import a PDF score first.")
            return
        }
        Task {
            guard let meta = await playbackEngine.getCurrentMetadata(), !meta.videoID.isEmpty else {
                showDrawerStatus("No active track detected yet — start playing a track first.")
                return
            }
            let title = meta.title.isEmpty ? meta.videoID : meta.title
            let track = Track(
                title: title,
                videoID: meta.videoID,
                source: meta.source,
                durationSeconds: meta.duration > 0 ? meta.duration : nil
            )
            session.appendTracksToActiveRecording(
                [track],
                defaultRecordingName: meta.artist.isEmpty ? "Recording 1" : meta.artist
            )
            session.refreshActiveMarker(allowAutoFollow: false)
            showDrawerStatus("Added \"\(title)\" to \(session.activeRecording?.name ?? "recording").")
        }
    }

    private func importCurrentPlaylistFromDrawer() {
        guard libraryStore.activeScore != nil else {
            showDrawerStatus("Open or import a PDF score first.")
            return
        }
        Task {
            let info = await playbackEngine.extractPlaylistInfo()
            guard !info.tracks.isEmpty else {
                showDrawerStatus("No album or playlist tracklist found on this page.")
                return
            }
            pendingPlaylistImport = PlaylistImportDraft(
                suggestedName: info.title,
                sourceURL: playbackEngine.currentURL,
                tracks: info.tracks,
                defaultCreateNewRecording: session.activeRecording != nil
            )
        }
    }

    // MARK: - Score & PDF Panels

    private func selectScore(_ id: UUID) {
        libraryStore.openScore(id: id)
    }

    private func presentImportPDFPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Sheet Music PDF"
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false

        if panel.runModal() == .OK {
            for url in panel.urls {
                libraryStore.importPDF(at: url)
            }
        }
    }

    private func presentRelocatePDFPanel() {
        let panel = NSOpenPanel()
        panel.title = "Relocate Missing PDF"
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            libraryStore.relocateActivePDF(to: url)
        }
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else {
                    resolvedURL = nil
                }

                guard let pdfURL = resolvedURL, pdfURL.pathExtension.lowercased() == "pdf" else {
                    return
                }
                Task { @MainActor in
                    libraryStore.importPDF(at: pdfURL)
                }
            }
        }
        return accepted
    }
}
