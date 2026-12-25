import SwiftUI

struct PlaybackBarView: View {
    @Bindable var engine: WebPlaybackEngine
    let activeScore: Score?
    let activeRecording: Recording?
    let activeTrackID: UUID?
    /// These depend on the playback time, so they're read here rather than in the parent's body.
    let canJumpPreviousMarker: () -> Bool
    let canJumpNextMarker: () -> Bool
    let isAddMarkerMode: Bool
    @Binding var isDrawerOpen: Bool

    let onSelectRecording: (UUID) -> Void
    let onSelectTrack: (Track) -> Void
    let onTogglePlayPause: () -> Void
    let onPreviousMarker: () -> Void
    let onNextMarker: () -> Void
    let onAddTrackByURL: () -> Void
    let onManageRecordings: () -> Void
    let onAddCurrentTrackToRecording: () -> Void

    @State private var isScrubbing: Bool = false
    @State private var scrubTime: Double = 0

    private let playbackRates: [Double] = [0.5, 0.75, 0.85, 1.0, 1.15, 1.25, 1.5]

    var body: some View {
        VStack(spacing: 0) {
            if case .error(let message) = engine.status {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button("Open Web Player") {
                        isDrawerOpen = true
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
            }

            VStack(spacing: 6) {
                topMetaRow
                transportRow
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private var topMetaRow: some View {
        HStack(spacing: 10) {
            // Recording picker
            Menu {
                if let recordings = activeScore?.recordings, !recordings.isEmpty {
                    let totalMarkers = activeScore?.markers.count ?? 0
                    ForEach(recordings) { recording in
                        Button {
                            onSelectRecording(recording.id)
                        } label: {
                            let suffix = totalMarkers > 0 ? " (\(recording.timestamps.count)/\(totalMarkers))" : ""
                            let label = "\(recording.name)\(suffix)"
                            if recording.id == activeRecording?.id {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                    Divider()
                }
                Button("Add Recording / Track from URL…", action: onAddTrackByURL)
                    .disabled(activeScore == nil)
                Button("Manage Recordings…", action: onManageRecordings)
                    .disabled(activeScore == nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "waveform")
                    Text(activeRecording?.name ?? "No Recording")
                        .lineLimit(1)
                }
                .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if let recording = activeRecording, !recording.tracks.isEmpty {
                Text("•")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Menu {
                    ForEach(Array(recording.tracks.enumerated()), id: \.element.id) { idx, track in
                        Button {
                            onSelectTrack(track)
                        } label: {
                            let label = "\(idx + 1). \(track.title)"
                            if track.id == activeTrackID {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                } label: {
                    Text(activeTrackLabel(in: recording))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .menuStyle(.borderlessButton)
                .frame(maxWidth: 260, alignment: .leading)
            }

            Spacer()

            if engine.isAdPlaying {
                Label("Ad playing…", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if isPreviewingExternalTrack {
                HStack(spacing: 6) {
                    Text("Previewing external track")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if activeScore != nil {
                        Button("+ Add to Recording", action: onAddCurrentTrackToRecording)
                            .controlSize(.mini)
                    }
                }
            } else if case .loadingTrack(let track, _, _) = engine.status {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Loading \(track.title)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if let syncStatus = syncProgressText {
                Text(syncStatus)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Picker("Speed", selection: Binding(
                get: { nearestPresetRate(engine.playbackRate) },
                set: { engine.setPlaybackRate($0) }
            )) {
                ForEach(playbackRates, id: \.self) { rate in
                    Text(String(format: "%.2gx", rate)).tag(rate)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 68)

            Button {
                isDrawerOpen.toggle()
            } label: {
                Label(
                    isDrawerOpen ? "Hide Player" : "Web Player",
                    systemImage: "music.note.tv"
                )
                .font(.caption)
            }
            .controlSize(.small)
            .help("Toggle YouTube Music Web Player Drawer (W)")
        }
    }

    private var transportRow: some View {
        HStack(spacing: 10) {
            Button(action: onPreviousMarker) {
                Image(systemName: "backward.end.fill")
            }
            .buttonStyle(.borderless)
            .disabled(!canJumpPreviousMarker())
            .help("Previous Mapped Marker ([)")

            Button {
                engine.skip(by: -5)
            } label: {
                Image(systemName: "gobackward.5")
            }
            .buttonStyle(.borderless)
            .help("Back 5s (←)")

            Button(action: onTogglePlayPause) {
                Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.borderless)
            .help("Play / Pause (Space)")

            Button {
                engine.skip(by: 5)
            } label: {
                Image(systemName: "goforward.5")
            }
            .buttonStyle(.borderless)
            .help("Forward 5s (→)")

            Button(action: onNextMarker) {
                Image(systemName: "forward.end.fill")
            }
            .buttonStyle(.borderless)
            .disabled(!canJumpNextMarker())
            .help("Next Mapped Marker (])")

            Text(TimeFormatting.format(isScrubbing ? scrubTime : engine.currentTime))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubTime : engine.currentTime },
                    set: { scrubTime = $0 }
                ),
                in: 0...max(engine.duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        engine.seek(to: scrubTime)
                    }
                }
            )
            .disabled(engine.duration <= 0 || engine.isAdPlaying)

            Text(TimeFormatting.format(engine.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
        }
    }

    // MARK: - Helpers

    private var syncProgressText: String? {
        guard let score = activeScore,
              let recording = activeRecording,
              !score.markers.isEmpty
        else { return nil }
        let mapped = recording.timestamps.count
        let total = score.markers.count
        if isAddMarkerMode || mapped < total {
            return "Synced \(mapped)/\(total)"
        }
        return nil
    }

    private var isPreviewingExternalTrack: Bool {
        guard let loadedID = engine.currentVideoID,
              !loadedID.isEmpty,
              let recording = activeRecording
        else {
            return false
        }
        return !recording.tracks.contains { $0.videoID == loadedID }
    }

    private var activeTrackIndex: Int? {
        guard let recording = activeRecording, let activeTrackID else { return nil }
        return recording.tracks.firstIndex { $0.id == activeTrackID }
    }

    private func activeTrackLabel(in recording: Recording) -> String {
        if let idx = activeTrackIndex {
            return "Track \(idx + 1)/\(recording.tracks.count): \(recording.tracks[idx].title)"
        }
        return "\(recording.tracks.count) track\(recording.tracks.count == 1 ? "" : "s")"
    }

    private func nearestPresetRate(_ rate: Double) -> Double {
        playbackRates.min(by: { abs($0 - rate) < abs($1 - rate) }) ?? 1.0
    }
}
