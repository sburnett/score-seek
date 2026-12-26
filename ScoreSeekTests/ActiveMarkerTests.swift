import XCTest
@testable import ScoreSeek

@MainActor
final class ActiveMarkerTests: XCTestCase {
    private func makeFixture() -> (
        score: Score,
        mA: Marker,
        mB: Marker,
        mC: Marker,
        mD: Marker,
        recAlbum: Recording,
        recSingle: Recording
    ) {
        let mA = Marker(label: "A", pageIndex: 0, normalizedX: 0.2, normalizedY: 0.3)
        let mB = Marker(label: "B", pageIndex: 2, normalizedX: 0.4, normalizedY: 0.5)
        let mC = Marker(label: "C", pageIndex: 5, normalizedX: 0.3, normalizedY: 0.2)
        let mD = Marker(label: "D", pageIndex: 10, normalizedX: 0.5, normalizedY: 0.4)

        let albumT1 = Track(title: "I. Allegro", videoID: "aaaaaaaaaaa", source: .youtubeMusic)
        let albumT2 = Track(title: "II. Adagio", videoID: "bbbbbbbbbbb", source: .youtubeMusic)
        let recAlbum = Recording(
            name: "4-Track Album",
            tracks: [albumT1, albumT2],
            timestamps: [
                mA.id: MarkerTimestamp(trackID: albumT1.id, timeSeconds: 10.0),
                mB.id: MarkerTimestamp(trackID: albumT1.id, timeSeconds: 45.0),
                mC.id: MarkerTimestamp(trackID: albumT2.id, timeSeconds: 5.0),
                mD.id: MarkerTimestamp(trackID: albumT2.id, timeSeconds: 60.0)
            ]
        )

        let singleTrack = Track(title: "Full Symphony", videoID: "ccccccccccc", source: .youtube)
        let recSingle = Recording(
            name: "Single Full Video",
            tracks: [singleTrack],
            timestamps: [
                mA.id: MarkerTimestamp(trackID: singleTrack.id, timeSeconds: 12.0),
                // mB intentionally unmapped in single-video recording!
                mC.id: MarkerTimestamp(trackID: singleTrack.id, timeSeconds: 410.0)
                // mD intentionally unmapped too!
            ]
        )

        let score = Score(
            title: "Test Symphony",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/test.pdf"),
            markers: [mD, mB, mA, mC], // Deliberately unsorted in array
            recordings: [recAlbum, recSingle]
        )
        return (score, mA, mB, mC, mD, recAlbum, recSingle)
    }

    func testActiveMarkerToleranceAndTrackBoundaries() {
        let f = makeFixture()
        let t1 = f.recAlbum.tracks[0].id
        let t2 = f.recAlbum.tracks[1].id

        // Before first marker beyond 0.15s tolerance -> nil
        XCTAssertNil(ScoreSessionController.resolveActiveMarkerID(
            score: f.score, recording: f.recAlbum, trackID: t1, currentTime: 9.8, isAdPlaying: false
        ))

        // Within +0.15s tolerance -> mA active
        XCTAssertEqual(ScoreSessionController.resolveActiveMarkerID(
            score: f.score, recording: f.recAlbum, trackID: t1, currentTime: 9.9, isAdPlaying: false
        ), f.mA.id)

        // Past mB -> mB active
        XCTAssertEqual(ScoreSessionController.resolveActiveMarkerID(
            score: f.score, recording: f.recAlbum, trackID: t1, currentTime: 50.0, isAdPlaying: false
        ), f.mB.id)

        // On Track 2 before mC -> nil (does not leak Track 1 markers)
        XCTAssertNil(ScoreSessionController.resolveActiveMarkerID(
            score: f.score, recording: f.recAlbum, trackID: t2, currentTime: 2.0, isAdPlaying: false
        ))

        // On Track 2 past mC -> mC active
        XCTAssertEqual(ScoreSessionController.resolveActiveMarkerID(
            score: f.score, recording: f.recAlbum, trackID: t2, currentTime: 20.0, isAdPlaying: false
        ), f.mC.id)

        // Ad playing suspends active marker tracking
        XCTAssertNil(ScoreSessionController.resolveActiveMarkerID(
            score: f.score, recording: f.recAlbum, trackID: t2, currentTime: 20.0, isAdPlaying: true
        ))
    }

    func testDuplicateTimestampsTieBreakByLaterScoreOrder() {
        let m1 = Marker(label: "A", pageIndex: 0, normalizedX: 0.2, normalizedY: 0.2)
        let m2 = Marker(label: "A2", pageIndex: 0, normalizedX: 0.6, normalizedY: 0.2)
        let track = Track(title: "T1", videoID: "aaaaaaaaaaa", source: .youtubeMusic)
        let rec = Recording(
            name: "Rec",
            tracks: [track],
            timestamps: [
                m1.id: MarkerTimestamp(trackID: track.id, timeSeconds: 30.0),
                m2.id: MarkerTimestamp(trackID: track.id, timeSeconds: 30.0)
            ]
        )
        let score = Score(
            title: "TieBreak",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/t.pdf"),
            markers: [m2, m1],
            recordings: [rec]
        )

        XCTAssertEqual(ScoreSessionController.resolveActiveMarkerID(
            score: score, recording: rec, trackID: track.id, currentTime: 31.0, isAdPlaying: false
        ), m2.id)
    }

    func testRecordingSwitchExactMatchAndPrecedingFallback() {
        let f = makeFixture()

        // Switching at mC (mapped in both) -> jumps to mC (410s) on single video
        let exact = ScoreSessionController.resolveRecordingSwitchTarget(
            score: f.score,
            fromRecording: f.recAlbum,
            toRecording: f.recSingle,
            currentActiveMarkerID: f.mC.id,
            currentTrackID: f.recAlbum.tracks[1].id,
            currentTime: 12.0,
            visiblePageIndex: 5
        )
        XCTAssertEqual(exact?.track.id, f.recSingle.tracks[0].id)
        XCTAssertEqual(exact?.timeSeconds ?? -1, 410.0, accuracy: 0.001)

        // Switching at mD (unmapped in single video) -> falls back to nearest preceding mapped marker mC (410s)
        let fallbackToC = ScoreSessionController.resolveRecordingSwitchTarget(
            score: f.score,
            fromRecording: f.recAlbum,
            toRecording: f.recSingle,
            currentActiveMarkerID: f.mD.id,
            currentTrackID: f.recAlbum.tracks[1].id,
            currentTime: 75.0,
            visiblePageIndex: 10
        )
        XCTAssertEqual(fallbackToC?.track.id, f.recSingle.tracks[0].id)
        XCTAssertEqual(fallbackToC?.timeSeconds ?? -1, 410.0, accuracy: 0.001)

        // Switching at mB (unmapped in single video) -> falls back to mA (12s)
        let fallbackToA = ScoreSessionController.resolveRecordingSwitchTarget(
            score: f.score,
            fromRecording: f.recAlbum,
            toRecording: f.recSingle,
            currentActiveMarkerID: f.mB.id,
            currentTrackID: f.recAlbum.tracks[0].id,
            currentTime: 50.0,
            visiblePageIndex: 2
        )
        XCTAssertEqual(fallbackToA?.timeSeconds ?? -1, 12.0, accuracy: 0.001)

        // Switching into a brand-new recording with 0 mapped markers -> Track 1 at 0:00
        let emptyTrack = Track(title: "New T1", videoID: "ddddddddddd", source: .youtubeMusic)
        let unmappedRec = Recording(name: "Fresh", tracks: [emptyTrack], timestamps: [:])
        let freshTarget = ScoreSessionController.resolveRecordingSwitchTarget(
            score: f.score,
            fromRecording: f.recAlbum,
            toRecording: unmappedRec,
            currentActiveMarkerID: f.mC.id,
            currentTrackID: f.recAlbum.tracks[1].id,
            currentTime: 15.0,
            visiblePageIndex: 5
        )
        XCTAssertEqual(freshTarget?.track.id, emptyTrack.id)
        XCTAssertEqual(freshTarget?.timeSeconds ?? -1, 0.0, accuracy: 0.001)
    }

    func testPreviousAndNextMappedMarkerSkipsUnmappedMarkers() {
        let f = makeFixture()

        // In recSingle, only mA and mC are mapped (mB and mD are unmapped).
        let nextAfterA = ScoreSessionController.resolveNextMappedMarker(
            score: f.score,
            recording: f.recSingle,
            activeMarkerID: f.mA.id,
            currentTrackID: f.recSingle.tracks[0].id,
            currentTime: 20.0
        )
        XCTAssertEqual(nextAfterA?.id, f.mC.id)

        let prevBeforeC = ScoreSessionController.resolvePreviousMappedMarker(
            score: f.score,
            recording: f.recSingle,
            activeMarkerID: f.mC.id,
            currentTrackID: f.recSingle.tracks[0].id,
            currentTime: 420.0
        )
        XCTAssertEqual(prevBeforeC?.id, f.mA.id)

        let nextAfterC = ScoreSessionController.resolveNextMappedMarker(
            score: f.score,
            recording: f.recSingle,
            activeMarkerID: f.mC.id,
            currentTrackID: f.recSingle.tracks[0].id,
            currentTime: 420.0
        )
        XCTAssertNil(nextAfterC)
    }

    func testPreviousAndNextMappedMarkerFollowsTimestampOrderOverCoordinates() {
        // mB is slightly higher on page 0 than mA, so coordinate order is [mB, mA],
        // while timestamp order is [mA (10s), mB (20s), mC (T2 5s)].
        let mA = Marker(label: "A", pageIndex: 0, normalizedX: 0.20, normalizedY: 0.43)
        let mB = Marker(label: "B", pageIndex: 0, normalizedX: 0.75, normalizedY: 0.41)
        let mC = Marker(label: "C", pageIndex: 1, normalizedX: 0.30, normalizedY: 0.20)

        let t1 = Track(title: "I", videoID: "aaaaaaaaaaa", source: .youtubeMusic)
        let t2 = Track(title: "II", videoID: "bbbbbbbbbbb", source: .youtubeMusic)
        let rec = Recording(
            name: "Rec",
            tracks: [t1, t2],
            timestamps: [
                mA.id: MarkerTimestamp(trackID: t1.id, timeSeconds: 10.0),
                mB.id: MarkerTimestamp(trackID: t1.id, timeSeconds: 20.0),
                mC.id: MarkerTimestamp(trackID: t2.id, timeSeconds: 5.0)
            ]
        )
        let score = Score(
            title: "Timestamp Nav",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/nav.pdf"),
            markers: [mC, mB, mA],
            recordings: [rec]
        )

        XCTAssertEqual(
            ScoreSessionController.resolveNextMappedMarker(
                score: score, recording: rec, activeMarkerID: mA.id, currentTrackID: t1.id, currentTime: 12.0
            )?.id,
            mB.id
        )
        XCTAssertEqual(
            ScoreSessionController.resolveNextMappedMarker(
                score: score, recording: rec, activeMarkerID: mB.id, currentTrackID: t1.id, currentTime: 22.0
            )?.id,
            mC.id
        )
        XCTAssertEqual(
            ScoreSessionController.resolvePreviousMappedMarker(
                score: score, recording: rec, activeMarkerID: mC.id, currentTrackID: t2.id, currentTime: 8.0
            )?.id,
            mB.id
        )
        XCTAssertEqual(
            ScoreSessionController.resolvePreviousMappedMarker(
                score: score, recording: rec, activeMarkerID: mB.id, currentTrackID: t1.id, currentTime: 22.0
            )?.id,
            mA.id
        )
    }

    func testUpcomingMarkerFollowsPlaybackTimeWithinTrack() {
        let f = makeFixture()
        func upcoming(_ recording: Recording, _ marker: Marker) -> UUID? {
            ScoreSessionController.resolveUpcomingMarker(score: f.score, recording: recording, after: marker.id)?.id
        }
        XCTAssertEqual(upcoming(f.recAlbum, f.mA), f.mB.id)
        XCTAssertNil(upcoming(f.recAlbum, f.mB), "The next marker is on another track")
        XCTAssertEqual(upcoming(f.recSingle, f.mA), f.mC.id, "Skips the unmapped marker B")
        XCTAssertNil(upcoming(f.recSingle, f.mB), "B is unmapped")

        // A repeat: playback reaches A after B, although A comes first on the page.
        var repeated = f.recAlbum
        let track = repeated.tracks[0].id
        repeated.timestamps[f.mA.id] = MarkerTimestamp(trackID: track, timeSeconds: 90)
        XCTAssertEqual(upcoming(repeated, f.mB), f.mA.id)
    }

    func testSecondRecordingAddTrackEnablesStampingAndReportsBlockReasonWhenEmpty() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("score-seek-session-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LibraryStore(libraryDirectory: tempDir, debounceMilliseconds: 0)
        let pdfURL = tempDir.appendingPathComponent("Dummy.pdf")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: pdfURL.path, contents: Data()))
        _ = try XCTUnwrap(store.importPDF(at: pdfURL))

        let engine = WebPlaybackEngine()
        let pdf = PDFViewerController()
        let session = ScoreSessionController(libraryStore: store, playbackEngine: engine, pdfController: pdf)

        // Create Recording 2 with no tracks -> stamping blocked with a clear reason.
        let rec2 = try XCTUnwrap(session.createRecording(name: "Recording 2"))
        XCTAssertNil(session.currentStampTarget)
        XCTAssertNotNil(session.stampBlockReason)

        // Add a track to Recording 2 -> active track is set and stamping is immediately available.
        let track = Track(title: "Mvt 1", videoID: "eeeeeeeeeee", source: .youtubeMusic)
        session.addTrack(track, toRecordingID: rec2.id)
        XCTAssertEqual(session.activeTrackID, track.id)
        XCTAssertEqual(session.resolvedActiveTrack?.id, track.id)
        XCTAssertNotNil(session.currentStampTarget)
        XCTAssertNil(session.stampBlockReason)
    }
}
