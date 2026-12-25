import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var libraryStore: LibraryStore
    @AppStorage(ScoreSessionController.defaultAutoFollowDefaultsKey)
    private var defaultAutoFollow: Bool = true

    @State private var pendingFolderSwitch: URL?
    @State private var folderSwitchError: String?

    var body: some View {
        TabView {
            libraryTab
                .tabItem {
                    Label("Library", systemImage: "folder")
                }

            shortcutsTab
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }
        }
        .frame(width: 520, height: 340)
        .alert(
            "Switch Library Folder?",
            isPresented: Binding(
                get: { pendingFolderSwitch != nil },
                set: { if !$0 { pendingFolderSwitch = nil } }
            ),
            presenting: pendingFolderSwitch
        ) { targetURL in
            Button("Copy Current Library & Switch") {
                do {
                    try libraryStore.copyLibraryContents(to: targetURL)
                    libraryStore.switchLibraryDirectory(to: targetURL, persistPreference: true)
                    folderSwitchError = nil
                } catch {
                    folderSwitchError = "Failed to copy library: \(error.localizedDescription)"
                }
                pendingFolderSwitch = nil
            }
            Button("Start Fresh in New Folder") {
                libraryStore.switchLibraryDirectory(to: targetURL, persistPreference: true)
                folderSwitchError = nil
                pendingFolderSwitch = nil
            }
            Button("Cancel", role: .cancel) {
                pendingFolderSwitch = nil
            }
        } message: { targetURL in
            Text("The selected folder (\(targetURL.lastPathComponent)) does not yet contain a score-seek library. Would you like to copy your current \(libraryStore.index.scores.count) score(s) there first?")
        }
    }

    private var libraryTab: some View {
        Form {
            Section("Library Folder") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(abbreviatedPath(libraryStore.libraryDirectory.path))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)

                    Text("Stores human-readable library.json and per-score JSON files. Point this to an iCloud Drive, Dropbox, or git folder for backup and sync.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Button("Choose Folder…", action: chooseLibraryFolder)
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([libraryStore.libraryDirectory])
                        }
                        Spacer()
                        Button("Reset to Default") {
                            libraryStore.resetLibraryDirectoryToDefault()
                            folderSwitchError = nil
                        }
                        .disabled(isUsingDefaultFolder)
                    }

                    if let folderSwitchError {
                        Text(folderSwitchError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            Section("Practice Defaults") {
                Toggle("Enable Auto-Follow PDF scrolling on launch", isOn: $defaultAutoFollow)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private var shortcutsTab: some View {
        let items: [(String, String)] = [
            ("Space", "Play / Pause"),
            ("← / →", "Skip backward / forward 5 seconds"),
            ("⇧← / ⇧→", "Fine skip backward / forward 1 second"),
            ("[ / ]", "Jump to previous / next mapped marker"),
            ("A", "Toggle Add / Sync Marker mode"),
            ("F", "Toggle Auto-Follow PDF scrolling"),
            ("W", "Toggle YouTube Music Web Player Drawer"),
            ("⌘F", "Focus Marker List search field"),
            ("⌘U", "Add Recording / Track from URL"),
            ("⌘O", "Import PDF Score"),
            ("⌘1 / ⌘2 / ⌘3", "Single Page / Continuous / Two-Page Spread"),
            ("⌘+ / ⌘- / ⌘0", "Zoom In / Zoom Out / Fit Width"),
            ("⌘Z / ⇧⌘Z", "Undo / Redo marker edits")
        ]

        return ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.0) { shortcut, description in
                    HStack {
                        Text(shortcut)
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            .frame(width: 110, alignment: .leading)
                        Text(description)
                            .font(.callout)
                        Spacer()
                    }
                }
            }
            .padding(16)
        }
    }

    private var isUsingDefaultFolder: Bool {
        libraryStore.libraryDirectory.standardizedFileURL.path ==
            LibraryStore.standardDefaultLibraryDirectory().standardizedFileURL.path
    }

    private func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose score-seek Library Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let standardized = url.standardizedFileURL
        guard standardized.path != libraryStore.libraryDirectory.standardizedFileURL.path else { return }

        let targetHasLibrary = FileManager.default.fileExists(
            atPath: standardized.appendingPathComponent("library.json").path
        )
        if targetHasLibrary || libraryStore.index.scores.isEmpty {
            libraryStore.switchLibraryDirectory(to: standardized, persistPreference: true)
            folderSwitchError = nil
        } else {
            pendingFolderSwitch = standardized
        }
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
