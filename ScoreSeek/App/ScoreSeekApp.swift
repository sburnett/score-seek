import AppKit
import SwiftUI

@main
struct ScoreSeekApp: App {
    @State private var libraryStore: LibraryStore
    @State private var playbackEngine: WebPlaybackEngine
    @State private var pdfController: PDFViewerController
    @State private var session: ScoreSessionController

    @State private var isSidebarVisible = true
    @State private var isWebDrawerOpen = false
    @State private var isAddMarkerMode = false
    @State private var showAddURLSheet = false
    @State private var markerSearchFocusTrigger = 0

    init() {
        let store = LibraryStore()
        let engine = WebPlaybackEngine()
        let pdf = PDFViewerController()
        let sessionController = ScoreSessionController(
            libraryStore: store,
            playbackEngine: engine,
            pdfController: pdf
        )
        _libraryStore = State(initialValue: store)
        _playbackEngine = State(initialValue: engine)
        _pdfController = State(initialValue: pdf)
        _session = State(initialValue: sessionController)
    }

    var body: some Scene {
        Window("score-seek", id: "main") {
            MainWindowView(
                libraryStore: libraryStore,
                playbackEngine: playbackEngine,
                pdfController: pdfController,
                session: session,
                isSidebarVisible: $isSidebarVisible,
                isWebDrawerOpen: $isWebDrawerOpen,
                isAddMarkerMode: $isAddMarkerMode,
                showAddURLSheet: $showAddURLSheet,
                markerSearchFocusTrigger: markerSearchFocusTrigger
            )
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                libraryStore.flushPendingSaves()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                libraryStore.flushPendingSaves()
            }
        }
        .commands {
            AppCommands(
                libraryStore: libraryStore,
                engine: playbackEngine,
                pdfController: pdfController,
                session: session,
                isSidebarVisible: $isSidebarVisible,
                isWebDrawerOpen: $isWebDrawerOpen,
                isAddMarkerMode: $isAddMarkerMode,
                onFocusMarkerSearch: {
                    isSidebarVisible = true
                    markerSearchFocusTrigger += 1
                },
                onAddFromURL: {
                    showAddURLSheet = true
                }
            )
        }

        Settings {
            SettingsView(libraryStore: libraryStore)
        }
    }
}
