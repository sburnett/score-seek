import Foundation
import Observation

@Observable
@MainActor
final class ScoreSessionController {
    nonisolated static let activeMarkerToleranceSeconds: Double = 0.15
    nonisolated static let defaultAutoFollowDefaultsKey = "ScoreSeek.defaultAutoFollow"

    var isAutoFollowEnabled: Bool = {
        if UserDefaults.standard.object(forKey: defaultAutoFollowDefaultsKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: defaultAutoFollowDefaultsKey)
    }()
    private(set) var activeMarkerID: UUID?
    private(set) var activeTrackID: UUID?

    @ObservationIgnored private let libraryStore: LibraryStore
    @ObservationIgnored private let playbackEngine: WebPlaybackEngine
    @ObservationIgnored private let pdfController: PDFViewerController

    init(
        libraryStore: LibraryStore,
        playbackEngine: WebPlaybackEngine,
        pdfController: PDFViewerController
    ) {
        self.libraryStore = libraryStore
        self.playbackEngine = playbackEngine
        self.pdfController = pdfController

        playbackEngine.onTrackEnded = { [weak self] endedVideoID in
            self?.handleTrackEnded(videoID: endedVideoID)
        }
    }

    // MARK: - Derived Active Entities

    var activeScore: Score? {
        libraryStore.activeScore
    }

    var activeRecording: Recording? {
        guard let score = activeScore else { return nil }
        if let activeID = score.viewState.activeRecordingID,
           let match = score.recordings.first(where: { $0.id == activeID }) {
            return match
        }
        return score.recordings.first
    }

    var resolvedActiveTrack: Track? {
        guard let recording = activeRecording, !recording.tracks.isEmpty else { return nil }
        if let loadedVideoID = playbackEngine.currentVideoID, !loadedVideoID.isEmpty {
            if let matchByVideo = recording.tracks.first(where: { $0.videoID == loadedVideoID }) {
                return matchByVideo
            }
            // Another track (not in this recording) is currently loaded in the Web Player.
            return nil
        }
        if let activeTrackID,
           let matchByID = recording.tracks.first(where: { $0.id == activeTrackID }) {
            return matchByID
        }
        return recording.tracks.first
    }

    /// Whether `currentStampTarget` is available. Doesn't read the playback time, so views that only need
    /// this aren't rebuilt on every playback tick.
    var canStampCurrentTime: Bool {
        !playbackEngine.isAdPlaying && activeRecording != nil && resolvedActiveTrack != nil
    }

    var currentStampTarget: (recordingID: UUID, track: Track, timeSeconds: Double)? {
        guard !playbackEngine.isAdPlaying,
              let recording = activeRecording,
              let track = resolvedActiveTrack
        else { return nil }
        return (recording.id, track, max(0, playbackEngine.currentTime))
    }

    /// Explains why binding/stamping a marker is currently unavailable, or `nil` when ready.
    var stampBlockReason: String? {
        if playbackEngine.isAdPlaying {
            return "Cannot bind while an ad is playing."
        }
        guard let recording = activeRecording else {
            return "Add a recording first before binding markers."
        }
        if recording.tracks.isEmpty {
            return "\"\(recording.name)\" has no tracks yet. Click \"+ Track\" in the Web Player or add a track in Manage Recordings."
        }
        if let loadedVideoID = playbackEngine.currentVideoID,
           !loadedVideoID.isEmpty,
           !recording.tracks.contains(where: { $0.videoID == loadedVideoID }) {
            return "Web Player is playing a track not in \"\(recording.name)\". Click \"+ Add to Recording\" or select a track from this recording."
        }
        return nil
    }

    /// The time to give a newly placed marker, or `nil` while paused so a score can be marked up before syncing it.
    /// Explicit binding (Option-click, "Re-stamp Now") uses `currentStampTarget`, which also works while paused.
    var placementStampTarget: (recordingID: UUID, track: Track, timeSeconds: Double)? {
        playbackEngine.isPlaying ? currentStampTarget : nil
    }

    /// Why a newly placed marker gets no timestamp.
    var placementUnmappedReason: String {
        if playbackEngine.isAdPlaying { return "ad playing" }
        return currentStampTarget == nil ? "no active track" : "paused"
    }

    /// Explains why a plain click in Add / Sync Marker mode can't bind a marker, or `nil` when ready.
    /// Requires playback so a stray click while marking up a paused score doesn't assign a bogus time.
    var syncClickBlockReason: String? {
        if let stampBlockReason { return stampBlockReason }
        return playbackEngine.isPlaying ? nil : "Paused. Play to sync with a click, or Option-click to bind to current time."
    }

    var currentStampSummary: String? {
        guard let target = currentStampTarget, let recording = activeRecording else { return nil }
        let formatted = TimeFormatting.format(target.timeSeconds, includeTenths: true)
        if recording.tracks.count > 1,
           let idx = recording.tracks.firstIndex(where: { $0.id == target.track.id }) {
            return "T\(idx + 1) • \(formatted)"
        }
        return formatted
    }

    var canJumpPreviousMarker: Bool {
        previousMappedMarker() != nil
    }

    var canJumpNextMarker: Bool {
        nextMappedMarker() != nil
    }

    // MARK: - Score & Recording Lifecycle

    func syncForActiveScore() {
        activeMarkerID = nil
        if let recording = activeRecording {
            if libraryStore.activeScore?.viewState.activeRecordingID != recording.id {
                libraryStore.updateActiveScoreViewState { $0.activeRecordingID = recording.id }
            }
            activeTrackID = recording.tracks.first?.id
            playbackEngine.managedAutoAdvanceEnabled = !recording.tracks.isEmpty
        } else {
            activeTrackID = nil
            playbackEngine.managedAutoAdvanceEnabled = false
        }
        refreshActiveMarker(allowAutoFollow: false)
    }

    /// Seamless recording switching (Section 7.2): finds anchor marker in score order and
    /// seeks the target recording to its matching or nearest preceding mapped marker,
    /// preserving play/pause state.
    func switchRecording(to targetRecordingID: UUID) {
        guard let score = activeScore,
              let targetRecording = score.recordings.first(where: { $0.id == targetRecordingID })
        else { return }

        let previousRecording = activeRecording
        let wasPlaying = playbackEngine.isPlaying
        let previousTrackID = resolvedActiveTrack?.id
        let previousTime = playbackEngine.currentTime
        let previousActiveMarker = activeMarkerID
        let visiblePage = pdfController.currentPageIndex

        libraryStore.updateActiveScoreViewState { $0.activeRecordingID = targetRecordingID }

        if let target = Self.resolveRecordingSwitchTarget(
            score: score,
            fromRecording: previousRecording,
            toRecording: targetRecording,
            currentActiveMarkerID: previousActiveMarker,
            currentTrackID: previousTrackID,
            currentTime: previousTime,
            visiblePageIndex: visiblePage
        ) {
            loadTrack(target.track, seekTo: target.timeSeconds, shouldPlay: wasPlaying)
        } else {
            activeTrackID = nil
            playbackEngine.managedAutoAdvanceEnabled = false
        }

        refreshActiveMarker(allowAutoFollow: false)
    }

    func loadTrack(_ track: Track, seekTo seconds: Double, shouldPlay: Bool) {
        activeTrackID = track.id
        playbackEngine.managedAutoAdvanceEnabled = true
        playbackEngine.loadTrack(track, seekTo: seconds, shouldPlay: shouldPlay)
    }

    func togglePlayPause() {
        if playbackEngine.isPlaying {
            playbackEngine.pause()
            return
        }
        if let recording = activeRecording, !recording.tracks.isEmpty {
            if let loadedVideoID = playbackEngine.currentVideoID,
               recording.tracks.contains(where: { $0.videoID == loadedVideoID }),
               playbackEngine.readyState >= 1 {
                playbackEngine.play()
                return
            }
            let trackToLoad = recording.tracks.first(where: { $0.id == activeTrackID }) ?? recording.tracks[0]
            loadTrack(trackToLoad, seekTo: 0, shouldPlay: true)
            return
        }
        playbackEngine.togglePlayPause()
    }

    // MARK: - Marker Jumping & Playback Navigation

    func jumpToMarker(_ marker: Marker, pulse: Bool = true) {
        pdfController.navigateToMarker(marker, pulse: pulse)
        seekToMarker(id: marker.id)
    }

    func seekToMarker(id markerID: UUID) {
        guard let recording = activeRecording,
              let ts = recording.timestamps[markerID],
              let track = recording.tracks.first(where: { $0.id == ts.trackID })
        else { return }
        activeMarkerID = markerID
        loadTrack(track, seekTo: ts.timeSeconds, shouldPlay: playbackEngine.isPlaying)
    }

    func jumpToPreviousMappedMarker() {
        guard let marker = previousMappedMarker() else { return }
        jumpToMarker(marker, pulse: true)
    }

    func jumpToNextMappedMarker() {
        guard let marker = nextMappedMarker() else { return }
        jumpToMarker(marker, pulse: true)
    }

    func previousMappedMarker() -> Marker? {
        guard let score = activeScore, let recording = activeRecording else { return nil }
        return Self.resolvePreviousMappedMarker(
            score: score,
            recording: recording,
            activeMarkerID: activeMarkerID,
            currentTrackID: resolvedActiveTrack?.id,
            currentTime: playbackEngine.currentTime
        )
    }

    func nextMappedMarker() -> Marker? {
        guard let score = activeScore, let recording = activeRecording else { return nil }
        return Self.resolveNextMappedMarker(
            score: score,
            recording: recording,
            activeMarkerID: activeMarkerID,
            currentTrackID: resolvedActiveTrack?.id,
            currentTime: playbackEngine.currentTime
        )
    }

    // MARK: - Active Marker Tracking & Auto-Follow

    func refreshActiveMarker(allowAutoFollow: Bool = true) {
        guard let score = activeScore,
              let recording = activeRecording,
              let track = resolvedActiveTrack
        else {
            activeMarkerID = nil
            return
        }

        if activeTrackID != track.id {
            activeTrackID = track.id
        }

        let resolved = Self.resolveActiveMarkerID(
            score: score,
            recording: recording,
            trackID: track.id,
            currentTime: playbackEngine.currentTime,
            isAdPlaying: playbackEngine.isAdPlaying
        )

        let didChange = resolved != activeMarkerID
        activeMarkerID = resolved

        if allowAutoFollow,
           didChange,
           isAutoFollowEnabled,
           playbackEngine.isPlaying,
           let resolvedID = resolved,
           let marker = score.markers.first(where: { $0.id == resolvedID }) {
            let next = Self.resolveUpcomingMarker(score: score, recording: recording, after: resolvedID)
            pdfController.followMarker(marker, next: next)
        }
    }

    // MARK: - Recording & Track Editing Helpers

    @discardableResult
    func createRecording(name: String, sourceURL: String? = nil, tracks: [Track] = []) -> Recording? {
        guard activeScore != nil else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "Recording \((activeScore?.recordings.count ?? 0) + 1)" : trimmed
        let recording = Recording(name: resolvedName, sourceURL: sourceURL, tracks: tracks)

        libraryStore.updateActiveScore({ score in
            score.recordings.append(recording)
            score.viewState.activeRecordingID = recording.id
        }, immediate: true)

        if let firstTrack = tracks.first {
            loadTrack(firstTrack, seekTo: 0, shouldPlay: false)
        } else {
            activeTrackID = nil
            playbackEngine.managedAutoAdvanceEnabled = false
        }
        refreshActiveMarker(allowAutoFollow: false)
        return recording
    }

    func appendTracksToActiveRecording(_ newTracks: [Track], defaultRecordingName: String) {
        guard !newTracks.isEmpty, activeScore != nil else { return }
        libraryStore.updateActiveScore({ score in
            if let activeID = score.viewState.activeRecordingID,
               let idx = score.recordings.firstIndex(where: { $0.id == activeID }) {
                score.recordings[idx].tracks.append(contentsOf: newTracks)
            } else if !score.recordings.isEmpty {
                score.recordings[0].tracks.append(contentsOf: newTracks)
                score.viewState.activeRecordingID = score.recordings[0].id
            } else {
                let recording = Recording(name: defaultRecordingName, tracks: newTracks)
                score.recordings.append(recording)
                score.viewState.activeRecordingID = recording.id
            }
        }, immediate: true)

        if let loadedID = playbackEngine.currentVideoID,
           let matching = newTracks.first(where: { $0.videoID == loadedID }) {
            activeTrackID = matching.id
        } else if activeTrackID == nil, let first = newTracks.first {
            loadTrack(first, seekTo: 0, shouldPlay: false)
        }
        playbackEngine.managedAutoAdvanceEnabled = true
        refreshActiveMarker(allowAutoFollow: false)
    }

    func renameRecording(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        libraryStore.updateActiveScore({ score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == id }) else { return }
            score.recordings[idx].name = trimmed
        }, immediate: true)
    }

    func deleteRecording(id: UUID) {
        libraryStore.updateActiveScore({ score in
            score.recordings.removeAll { $0.id == id }
            if score.viewState.activeRecordingID == id {
                score.viewState.activeRecordingID = score.recordings.first?.id
            }
        }, immediate: true)
        syncForActiveScore()
    }

    func moveTrack(inRecordingID recordingID: UUID, from source: IndexSet, to destination: Int) {
        libraryStore.updateActiveScore({ score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == recordingID }) else { return }
            score.recordings[idx].tracks.move(fromOffsets: source, toOffset: destination)
        }, immediate: true)
    }

    func removeTrack(id trackID: UUID, inRecordingID recordingID: UUID) {
        libraryStore.updateActiveScore({ score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == recordingID }) else { return }
            score.recordings[idx].tracks.removeAll { $0.id == trackID }
            // Clear timestamps referencing the removed track.
            score.recordings[idx].timestamps = score.recordings[idx].timestamps.filter { $0.value.trackID != trackID }
        }, immediate: true)
        if activeTrackID == trackID {
            activeTrackID = activeRecording?.tracks.first?.id
        }
        playbackEngine.managedAutoAdvanceEnabled = !(activeRecording?.tracks.isEmpty ?? true)
        refreshActiveMarker(allowAutoFollow: false)
    }

    func addTrack(_ track: Track, toRecordingID recordingID: UUID) {
        let wasEmpty = activeScore?.recordings.first(where: { $0.id == recordingID })?.tracks.isEmpty ?? false
        libraryStore.updateActiveScore({ score in
            guard let idx = score.recordings.firstIndex(where: { $0.id == recordingID }) else { return }
            score.recordings[idx].tracks.append(track)
        }, immediate: true)
        if activeRecording?.id == recordingID {
            playbackEngine.managedAutoAdvanceEnabled = true
            if wasEmpty || activeTrackID == nil {
                loadTrack(track, seekTo: 0, shouldPlay: false)
            }
            refreshActiveMarker(allowAutoFollow: false)
        }
    }

    private func handleTrackEnded(videoID: String) {
        guard let recording = activeRecording, !recording.tracks.isEmpty else { return }
        guard let currentIdx = recording.tracks.firstIndex(where: { $0.id == activeTrackID && $0.videoID == videoID })
                ?? recording.tracks.firstIndex(where: { $0.videoID == videoID })
        else { return }

        let nextIdx = currentIdx + 1
        if nextIdx < recording.tracks.count {
            loadTrack(recording.tracks[nextIdx], seekTo: 0, shouldPlay: true)
        } else {
            playbackEngine.pause()
        }
    }

    // MARK: - Pure Session Algorithms (Unit-Tested)

    /// Section 7.1 + 7.4: Among markers mapped to `trackID`, return the marker with the greatest
    /// `timeSeconds <= currentTime + 0.15s`, tie-breaking equal timestamps by later score order.
    static func resolveActiveMarkerID(
        score: Score,
        recording: Recording,
        trackID: UUID,
        currentTime: Double,
        isAdPlaying: Bool,
        tolerance: Double = activeMarkerToleranceSeconds
    ) -> UUID? {
        guard !isAdPlaying else { return nil }
        let threshold = currentTime + tolerance
        var bestMarkerID: UUID?
        var bestTime: Double = -Double.infinity

        for marker in score.sortedMarkers {
            guard let ts = recording.timestamps[marker.id],
                  ts.trackID == trackID,
                  ts.timeSeconds <= threshold
            else { continue }

            // `>=` ensures duplicate timestamps tie-break in favor of the later marker in score order.
            if ts.timeSeconds >= bestTime {
                bestTime = ts.timeSeconds
                bestMarkerID = marker.id
            }
        }
        return bestMarkerID
    }

    /// The marker that playback reaches after `markerID` on the same track.
    static func resolveUpcomingMarker(score: Score, recording: Recording, after markerID: UUID) -> Marker? {
        guard let trackID = recording.timestamps[markerID]?.trackID else { return nil }
        let onTrack = score.sortedMarkers(for: recording).filter {
            recording.timestamps[$0.id]?.trackID == trackID
        }
        guard let index = onTrack.firstIndex(where: { $0.id == markerID }) else { return nil }
        return onTrack.dropFirst(index + 1).first
    }

    /// Section 7.2: Resolves the target `(Track, timeSeconds)` when switching recordings.
    static func resolveRecordingSwitchTarget(
        score: Score,
        fromRecording: Recording?,
        toRecording: Recording,
        currentActiveMarkerID: UUID?,
        currentTrackID: UUID?,
        currentTime: Double,
        visiblePageIndex: Int
    ) -> (track: Track, timeSeconds: Double)? {
        guard !toRecording.tracks.isEmpty else { return nil }
        let tracksByID = Dictionary(uniqueKeysWithValues: toRecording.tracks.map { ($0.id, $0) })
        let orderedMarkers = score.sortedMarkers(for: fromRecording)

        // 1. Determine anchor marker M.
        var anchorMarkerID = currentActiveMarkerID
        if anchorMarkerID == nil, let fromRecording, let currentTrackID {
            anchorMarkerID = resolveActiveMarkerID(
                score: score,
                recording: fromRecording,
                trackID: currentTrackID,
                currentTime: currentTime,
                isAdPlaying: false
            )
        }
        if anchorMarkerID == nil {
            // Fallback to top-most marker on visible page, or nearest preceding marker before it.
            anchorMarkerID = orderedMarkers.first(where: { $0.pageIndex == visiblePageIndex })?.id
                ?? orderedMarkers.last(where: { $0.pageIndex < visiblePageIndex })?.id
        }

        // 2 & 3. Check anchor marker M in target recording, else walk backwards in score order.
        if let anchorMarkerID,
           let anchorIndex = orderedMarkers.firstIndex(where: { $0.id == anchorMarkerID }) {
            for idx in stride(from: anchorIndex, through: 0, by: -1) {
                let candidate = orderedMarkers[idx]
                if let ts = toRecording.timestamps[candidate.id],
                   let track = tracksByID[ts.trackID] {
                    return (track, max(0, ts.timeSeconds))
                }
            }
        }

        // 4. Fallback: first track at 0:00.
        return (toRecording.tracks[0], 0.0)
    }

    static func resolvePreviousMappedMarker(
        score: Score,
        recording: Recording,
        activeMarkerID: UUID?,
        currentTrackID: UUID?,
        currentTime: Double
    ) -> Marker? {
        let validTrackIDs = Set(recording.tracks.map(\.id))
        let mappedOrdered = score.sortedMarkers(for: recording).filter { marker in
            guard let ts = recording.timestamps[marker.id] else { return false }
            return validTrackIDs.contains(ts.trackID)
        }
        guard !mappedOrdered.isEmpty else { return nil }

        if let activeMarkerID,
           let idx = mappedOrdered.firstIndex(where: { $0.id == activeMarkerID }) {
            return idx > 0 ? mappedOrdered[idx - 1] : nil
        }

        if let currentTrackID,
           let currentTrackIdx = recording.tracks.firstIndex(where: { $0.id == currentTrackID }) {
            let trackOrder = Dictionary(uniqueKeysWithValues: recording.tracks.enumerated().map { ($0.element.id, $0.offset) })
            return mappedOrdered.last { marker in
                guard let ts = recording.timestamps[marker.id],
                      let tIdx = trackOrder[ts.trackID]
                else { return false }
                if tIdx != currentTrackIdx { return tIdx < currentTrackIdx }
                return ts.timeSeconds < currentTime - 0.15
            }
        }

        return nil
    }

    static func resolveNextMappedMarker(
        score: Score,
        recording: Recording,
        activeMarkerID: UUID?,
        currentTrackID: UUID?,
        currentTime: Double
    ) -> Marker? {
        let validTrackIDs = Set(recording.tracks.map(\.id))
        let mappedOrdered = score.sortedMarkers(for: recording).filter { marker in
            guard let ts = recording.timestamps[marker.id] else { return false }
            return validTrackIDs.contains(ts.trackID)
        }
        guard !mappedOrdered.isEmpty else { return nil }

        if let activeMarkerID,
           let idx = mappedOrdered.firstIndex(where: { $0.id == activeMarkerID }) {
            return idx + 1 < mappedOrdered.count ? mappedOrdered[idx + 1] : nil
        }

        if let currentTrackID,
           let currentTrackIdx = recording.tracks.firstIndex(where: { $0.id == currentTrackID }) {
            let trackOrder = Dictionary(uniqueKeysWithValues: recording.tracks.enumerated().map { ($0.element.id, $0.offset) })
            return mappedOrdered.first { marker in
                guard let ts = recording.timestamps[marker.id],
                      let tIdx = trackOrder[ts.trackID]
                else { return false }
                if tIdx != currentTrackIdx { return tIdx > currentTrackIdx }
                return ts.timeSeconds > currentTime + 0.15
            }
        }

        return mappedOrdered.first
    }
}
