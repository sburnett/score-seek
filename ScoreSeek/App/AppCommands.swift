import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppCommands: Commands {
    let libraryStore: LibraryStore
    let engine: WebPlaybackEngine
    let pdfController: PDFViewerController
    let session: ScoreSessionController
    @Binding var isSidebarVisible: Bool
    @Binding var isWebDrawerOpen: Bool
    @Binding var isAddMarkerMode: Bool
    let onFocusMarkerSearch: () -> Void
    let onAddFromURL: () -> Void

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Import PDF Score…") {
                presentImportPDFPanel()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Add Recording / Track from URL…") {
                onAddFromURL()
            }
            .keyboardShortcut("u", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)
        }

        CommandGroup(replacing: .undoRedo) {
            Button(libraryStore.undoActionName.isEmpty ? "Undo" : "Undo \(libraryStore.undoActionName)") {
                if isTextInputFocused() {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else {
                    libraryStore.undo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!isTextInputFocused() && !libraryStore.canUndo)

            Button(libraryStore.redoActionName.isEmpty ? "Redo" : "Redo \(libraryStore.redoActionName)") {
                if isTextInputFocused() {
                    NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                } else {
                    libraryStore.redo()
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!isTextInputFocused() && !libraryStore.canRedo)
        }

        CommandGroup(after: .textEditing) {
            Button("Find Marker…") {
                onFocusMarkerSearch()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)
        }

        CommandMenu("Markers") {
            // These two check for a score when invoked instead of using `.disabled`: SwiftUI doesn't re-enable
            // the items after a first score is imported, which would leave their shortcuts dead.
            Button(isAddMarkerMode ? "Exit Add / Sync Marker Mode" : "Enter Add / Sync Marker Mode") {
                guard libraryStore.activeScore != nil, !isTextInputFocused() else { return }
                isAddMarkerMode.toggle()
            }
            .keyboardShortcut("a", modifiers: [])

            Button(session.isAutoFollowEnabled ? "Disable Auto-Follow" : "Enable Auto-Follow") {
                guard libraryStore.activeScore != nil, !isTextInputFocused() else { return }
                session.isAutoFollowEnabled.toggle()
            }
            .keyboardShortcut("f", modifiers: [])

            Divider()

            Button("Previous Mapped Marker") {
                guard !isTextInputFocused() else { return }
                session.jumpToPreviousMappedMarker()
            }
            .keyboardShortcut("[", modifiers: [])
            .disabled(!session.canJumpPreviousMarker)

            Button("Next Mapped Marker") {
                guard !isTextInputFocused() else { return }
                session.jumpToNextMappedMarker()
            }
            .keyboardShortcut("]", modifiers: [])
            .disabled(!session.canJumpNextMarker)
        }

        CommandMenu("View") {
            Button(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
                isSidebarVisible.toggle()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button(isWebDrawerOpen ? "Hide Web Player Drawer" : "Show Web Player Drawer") {
                guard !isTextInputFocused() else { return }
                isWebDrawerOpen.toggle()
            }
            .keyboardShortcut("w", modifiers: [])

            Divider()

            Button("Single Page") {
                libraryStore.updateActiveScoreViewState { $0.displayMode = .singlePage }
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)

            Button("Continuous Scroll") {
                libraryStore.updateActiveScoreViewState { $0.displayMode = .continuous }
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)

            Button("Two-Page Spread") {
                libraryStore.updateActiveScoreViewState { $0.displayMode = .twoPageSpread }
            }
            .keyboardShortcut("3", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)

            Divider()

            Button("Zoom In") {
                pdfController.zoomIn()
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)

            Button("Zoom Out") {
                pdfController.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)

            Button("Fit Width") {
                pdfController.fitWidth()
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(libraryStore.activeScore == nil)
        }

        CommandMenu("Playback") {
            Button(engine.isPlaying ? "Pause" : "Play") {
                guard !isTextInputFocused() else { return }
                session.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])

            Divider()

            Button("Skip Backward 5s") {
                guard !isTextInputFocused() else { return }
                engine.skip(by: -5)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])

            Button("Skip Forward 5s") {
                guard !isTextInputFocused() else { return }
                engine.skip(by: 5)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])

            Button("Skip Backward 1s") {
                guard !isTextInputFocused() else { return }
                engine.skip(by: -1)
            }
            .keyboardShortcut(.leftArrow, modifiers: .shift)

            Button("Skip Forward 1s") {
                guard !isTextInputFocused() else { return }
                engine.skip(by: 1)
            }
            .keyboardShortcut(.rightArrow, modifiers: .shift)
        }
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

    private func isTextInputFocused() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextView || responder is NSTextField
    }
}
