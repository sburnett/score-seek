import SwiftUI

struct ManageRecordingsSheet: View {
    @Bindable var libraryStore: LibraryStore
    @Bindable var session: ScoreSessionController
    let onDismiss: () -> Void

    @State private var selectedRecordingID: UUID?
    @State private var newRecordingName: String = ""
    @State private var showNewRecordingPrompt: Bool = false
    @State private var addTrackURL: String = ""
    @State private var addTrackTitle: String = ""
    @State private var addTrackError: String?
    @State private var recordingPendingDelete: Recording?

    private var recordings: [Recording] {
        libraryStore.activeScore?.recordings ?? []
    }

    private var totalMarkers: Int {
        libraryStore.activeScore?.markers.count ?? 0
    }

    private var selectedRecording: Recording? {
        if let selectedRecordingID,
           let match = recordings.first(where: { $0.id == selectedRecordingID }) {
            return match
        }
        return recordings.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Manage Recordings")
                    .font(.headline)
                Spacer()
                Button("Done", action: onDismiss)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)

            Divider()

            HStack(spacing: 0) {
                recordingsListPane
                Divider()
                recordingDetailPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 680, height: 460)
        .onAppear {
            selectedRecordingID = session.activeRecording?.id ?? recordings.first?.id
        }
        .sheet(isPresented: $showNewRecordingPrompt) {
            newRecordingSheet
        }
        .alert(
            "Delete Recording?",
            isPresented: Binding(
                get: { recordingPendingDelete != nil },
                set: { if !$0 { recordingPendingDelete = nil } }
            ),
            presenting: recordingPendingDelete
        ) { rec in
            Button("Delete", role: .destructive) {
                session.deleteRecording(id: rec.id)
                selectedRecordingID = session.activeRecording?.id ?? recordings.first?.id
                recordingPendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                recordingPendingDelete = nil
            }
        } message: { rec in
            Text("Delete \"\(rec.name)\" and its \(rec.timestamps.count) synced marker timestamp(s)? Score markers themselves will remain intact.")
        }
    }

    private var recordingsListPane: some View {
        VStack(spacing: 0) {
            if recordings.isEmpty {
                VStack(spacing: 8) {
                    Text("No recordings yet")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("+ New Recording") {
                        newRecordingName = ""
                        showNewRecordingPrompt = true
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(recordings, selection: $selectedRecordingID) { recording in
                    let isActive = session.activeRecording?.id == recording.id
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if isActive {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 6, height: 6)
                            }
                            Text(recording.name)
                                .font(.callout.weight(isActive ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        Text("\(recording.tracks.count) track\(recording.tracks.count == 1 ? "" : "s") • \(recording.timestamps.count)/\(totalMarkers) mapped")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .tag(recording.id)
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Button {
                    newRecordingName = ""
                    showNewRecordingPrompt = true
                } label: {
                    Label("New Recording", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                Spacer()
            }
            .padding(10)
        }
        .frame(width: 220)
    }

    @ViewBuilder
    private var recordingDetailPane: some View {
        if let recording = selectedRecording {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TextField(
                        "Recording Name",
                        text: Binding(
                            get: { recording.name },
                            set: { session.renameRecording(id: recording.id, name: $0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)

                    if session.activeRecording?.id != recording.id {
                        Button("Set Active") {
                            session.switchRecording(to: recording.id)
                        }
                        .controlSize(.small)
                    } else {
                        Text("Active")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }

                    Button(role: .destructive) {
                        recordingPendingDelete = recording
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Delete Recording")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Tracks (\(recording.tracks.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if recording.tracks.isEmpty {
                        Text("No tracks yet. Paste a YouTube / YouTube Music track URL below, or open the Web Player drawer and click \"+ Track\" or \"+ Album\".")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                            .multilineTextAlignment(.center)
                    } else {
                        List {
                            ForEach(Array(recording.tracks.enumerated()), id: \.element.id) { idx, track in
                                HStack(spacing: 8) {
                                    Text("\(idx + 1).")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, alignment: .trailing)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title)
                                            .font(.callout)
                                            .lineLimit(1)
                                        Text("\(track.source.displayName) • \(track.videoID)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    if let dur = track.durationSeconds {
                                        Text(TimeFormatting.format(dur))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }

                                    Button {
                                        session.moveTrack(inRecordingID: recording.id, from: IndexSet(integer: idx), to: idx - 1)
                                    } label: {
                                        Image(systemName: "arrow.up")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx == 0)

                                    Button {
                                        session.moveTrack(inRecordingID: recording.id, from: IndexSet(integer: idx), to: idx + 2)
                                    } label: {
                                        Image(systemName: "arrow.down")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx + 1 >= recording.tracks.count)

                                    Button(role: .destructive) {
                                        session.removeTrack(id: track.id, inRecordingID: recording.id)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.vertical, 2)
                            }
                            .onMove { source, destination in
                                session.moveTrack(inRecordingID: recording.id, from: source, to: destination)
                            }
                        }
                        .listStyle(.bordered)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Append Track by URL")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("Track title (optional)", text: $addTrackTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 150)

                        TextField("https://music.youtube.com/watch?v=…", text: $addTrackURL)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { appendTrackByURL(to: recording) }

                        Button("Add") {
                            appendTrackByURL(to: recording)
                        }
                        .disabled(addTrackURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let addTrackError {
                        Text(addTrackError)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(spacing: 8) {
                Text("Select or create a recording to manage its tracks.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var newRecordingSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Recording")
                .font(.headline)

            TextField("e.g., Karajan / BPO (1963)", text: $newRecordingName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(commitNewRecording)

            HStack {
                Spacer()
                Button("Cancel") {
                    showNewRecordingPrompt = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Create", action: commitNewRecording)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func commitNewRecording() {
        if let created = session.createRecording(name: newRecordingName) {
            selectedRecordingID = created.id
        }
        showNewRecordingPrompt = false
    }

    private func appendTrackByURL(to recording: Recording) {
        guard let parsed = URLParser.parse(addTrackURL), let videoID = parsed.videoID else {
            addTrackError = "Enter a valid YouTube or YouTube Music track URL."
            return
        }
        let trimmedTitle = addTrackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let track = Track(
            title: trimmedTitle.isEmpty ? "Track \(recording.tracks.count + 1) (\(videoID))" : trimmedTitle,
            videoID: videoID,
            source: parsed.source
        )
        session.addTrack(track, toRecordingID: recording.id)
        addTrackURL = ""
        addTrackTitle = ""
        addTrackError = nil
    }
}

// MARK: - Playlist / Album Confirmation Sheet

struct PlaylistImportDraft: Identifiable, Equatable {
    let id = UUID()
    let suggestedName: String
    let sourceURL: URL?
    let tracks: [ExtractedTrack]
    let defaultCreateNewRecording: Bool
}

struct PlaylistImportConfirmationSheet: View {
    let draft: PlaylistImportDraft
    let hasActiveRecording: Bool
    let defaultRecordingNumber: Int
    let onConfirm: (String, Bool, [Track]) -> Void
    let onCancel: () -> Void

    @State private var recordingName: String
    @State private var createNewRecording: Bool
    @State private var selectedVideoIDs: Set<String>

    init(
        draft: PlaylistImportDraft,
        hasActiveRecording: Bool,
        defaultRecordingNumber: Int,
        onConfirm: @escaping (String, Bool, [Track]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.draft = draft
        self.hasActiveRecording = hasActiveRecording
        self.defaultRecordingNumber = defaultRecordingNumber
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        let fallbackName = draft.suggestedName.isEmpty ? "Recording \(defaultRecordingNumber)" : draft.suggestedName
        _recordingName = State(initialValue: fallbackName)
        _createNewRecording = State(initialValue: !hasActiveRecording || draft.defaultCreateNewRecording)
        _selectedVideoIDs = State(initialValue: Set(draft.tracks.map(\.videoID)))
    }

    private var selectedTracks: [Track] {
        draft.tracks
            .filter { selectedVideoIDs.contains($0.videoID) }
            .map {
                Track(
                    title: $0.title,
                    videoID: $0.videoID,
                    source: $0.source,
                    durationSeconds: $0.durationSeconds
                )
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Album / Playlist Tracks")
                .font(.headline)

            if hasActiveRecording {
                Toggle("Create as a new recording", isOn: $createNewRecording)
                    .controlSize(.small)
            }

            if createNewRecording || !hasActiveRecording {
                TextField("Recording name", text: $recordingName)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Text("Select tracks to include (\(selectedVideoIDs.count) of \(draft.tracks.count)):")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Select All") {
                    selectedVideoIDs = Set(draft.tracks.map(\.videoID))
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Deselect All") {
                    selectedVideoIDs.removeAll()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            List {
                ForEach(Array(draft.tracks.enumerated()), id: \.element.videoID) { idx, track in
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { selectedVideoIDs.contains(track.videoID) },
                            set: { included in
                                if included {
                                    selectedVideoIDs.insert(track.videoID)
                                } else {
                                    selectedVideoIDs.remove(track.videoID)
                                }
                            }
                        )) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Text("\(idx + 1).")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 24, alignment: .trailing)

                        Text(track.title)
                            .font(.callout)
                            .lineLimit(1)

                        Spacer()

                        if let duration = track.durationSeconds {
                            Text(TimeFormatting.format(duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.bordered)
            .frame(minHeight: 210)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Import \(selectedTracks.count) Track\(selectedTracks.count == 1 ? "" : "s")") {
                    onConfirm(recordingName, createNewRecording || !hasActiveRecording, selectedTracks)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedTracks.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 520, height: 440)
    }
}

// MARK: - Paste URL Sheet (Single Track, Album, or Playlist)

struct AddRecordingFromURLSheet: View {
    let hasActiveRecording: Bool
    let defaultRecordingNumber: Int
    let onImportSingleTrack: (Track, String, Bool, String?) -> Void
    let onExtractedPlaylist: (PlaylistImportDraft) -> Void
    let onOpenInWebPlayer: (URL) -> Void
    let onCancel: () -> Void

    @State private var urlText: String = ""
    @State private var recordingName: String = ""
    @State private var createNewRecording: Bool
    @State private var importFullPlaylistWhenBothPresent: Bool = true
    @State private var isExtracting: Bool = false
    @State private var errorMessage: String?
    @State private var extractor = PlaylistExtractor()

    init(
        hasActiveRecording: Bool,
        defaultRecordingNumber: Int,
        onImportSingleTrack: @escaping (Track, String, Bool, String?) -> Void,
        onExtractedPlaylist: @escaping (PlaylistImportDraft) -> Void,
        onOpenInWebPlayer: @escaping (URL) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.hasActiveRecording = hasActiveRecording
        self.defaultRecordingNumber = defaultRecordingNumber
        self.onImportSingleTrack = onImportSingleTrack
        self.onExtractedPlaylist = onExtractedPlaylist
        self.onOpenInWebPlayer = onOpenInWebPlayer
        self.onCancel = onCancel
        _createNewRecording = State(initialValue: !hasActiveRecording)
    }

    private var parsedURL: ParsedYouTubeURL? {
        URLParser.parse(urlText)
    }

    private var willExtractPlaylist: Bool {
        guard let parsed = parsedURL else { return false }
        switch parsed.kind {
        case .album, .playlist:
            return true
        case .trackInPlaylist:
            return importFullPlaylistWhenBothPresent
        case .singleTrack:
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Recording / Track from URL")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Paste YouTube Music or YouTube URL (track, album, or playlist)…", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isExtracting)
                    .onSubmit(beginImport)

                if let parsed = parsedURL {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                        Text(parsedDescription(parsed))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Supported: YouTube Music track/album/playlist or YouTube video/playlist URLs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if parsedURL?.kind == .trackInPlaylist {
                Picker("URL contains both a track and a playlist:", selection: $importFullPlaylistWhenBothPresent) {
                    Text("Full Playlist").tag(true)
                    Text("Single Track Only").tag(false)
                }
                .pickerStyle(.segmented)
                .disabled(isExtracting)
            }

            if hasActiveRecording && !willExtractPlaylist {
                Toggle("Create as a new recording", isOn: $createNewRecording)
                    .controlSize(.small)
                    .disabled(isExtracting)
            }

            if !willExtractPlaylist && (createNewRecording || !hasActiveRecording) {
                TextField("Recording name (optional)", text: $recordingName)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isExtracting)
            }

            if isExtracting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(willExtractPlaylist ? "Extracting album / playlist tracks in background…" : "Fetching track title & duration…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                    if let parsed = parsedURL {
                        Button("Open in Web Player Drawer Instead") {
                            extractor.cancel()
                            onOpenInWebPlayer(parsed.canonicalURL)
                        }
                        .controlSize(.small)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    extractor.cancel()
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(willExtractPlaylist ? "Fetch Tracks…" : "Add") {
                    beginImport()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(parsedURL == nil || isExtracting)
            }
        }
        .padding(18)
        .frame(width: 480)
        .onDisappear {
            extractor.cancel()
        }
    }

    private func parsedDescription(_ parsed: ParsedYouTubeURL) -> String {
        switch parsed.kind {
        case .singleTrack: return "\(parsed.source.displayName) Track"
        case .trackInPlaylist: return "\(parsed.source.displayName) Track in Playlist"
        case .playlist: return "\(parsed.source.displayName) Playlist"
        case .album: return "YouTube Music Album"
        }
    }

    private func beginImport() {
        guard let parsed = parsedURL, !isExtracting else { return }
        errorMessage = nil
        isExtracting = true

        Task {
            if willExtractPlaylist {
                let targetURL: URL
                if parsed.kind == .trackInPlaylist, let listID = parsed.listID {
                    let host = parsed.source == .youtubeMusic ? "music.youtube.com" : "www.youtube.com"
                    targetURL = URL(string: "https://\(host)/playlist?list=\(listID)") ?? parsed.canonicalURL
                } else {
                    targetURL = parsed.canonicalURL
                }

                do {
                    let result = try await extractor.extractPlaylist(from: targetURL)
                    isExtracting = false
                    let draft = PlaylistImportDraft(
                        suggestedName: result.title,
                        sourceURL: result.sourceURL,
                        tracks: result.tracks,
                        defaultCreateNewRecording: true
                    )
                    onExtractedPlaylist(draft)
                } catch {
                    isExtracting = false
                    if case PlaylistExtractionError.cancelled = error { return }
                    errorMessage = error.localizedDescription
                }
            } else if let videoID = parsed.videoID {
                let extracted = try? await extractor.resolveSingleTrack(parsed: parsed)
                isExtracting = false
                let title = extracted?.title ?? "Track (\(videoID))"
                let track = Track(
                    title: title,
                    videoID: videoID,
                    source: parsed.source,
                    durationSeconds: extracted?.durationSeconds
                )
                let resolvedRecordingName = recordingName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (extracted?.title ?? "Recording \(defaultRecordingNumber)")
                    : recordingName.trimmingCharacters(in: .whitespacesAndNewlines)
                onImportSingleTrack(
                    track,
                    resolvedRecordingName,
                    createNewRecording || !hasActiveRecording,
                    parsed.canonicalURL.absoluteString
                )
            } else {
                isExtracting = false
            }
        }
    }
}
