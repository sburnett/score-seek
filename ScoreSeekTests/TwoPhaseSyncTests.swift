import PDFKit
import XCTest
@testable import ScoreSeek

/// Marking up a score while paused, then syncing the markers during playback.
@MainActor
final class TwoPhaseSyncTests: XCTestCase {
    private var tempRoot: URL!
    private var store: LibraryStore!
    private var engine: WebPlaybackEngine!
    private var session: ScoreSessionController!
    private let track = Track(title: "I. Allegro", videoID: "aaaaaaaaaaa", source: .youtubeMusic)

    override func setUp() async throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("score-seek-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let pdfURL = tempRoot.appendingPathComponent("Score.pdf")
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        XCTAssertTrue(pdf.write(to: pdfURL))

        store = LibraryStore(libraryDirectory: tempRoot.appendingPathComponent("library"), debounceMilliseconds: 0)
        _ = try XCTUnwrap(store.importPDF(at: pdfURL))
        engine = WebPlaybackEngine()
        session = ScoreSessionController(
            libraryStore: store,
            playbackEngine: engine,
            pdfController: PDFViewerController()
        )
    }

    override func tearDown() async throws {
        session = nil
        engine = nil
        store.flushPendingSaves()
        store = nil
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func addRecording() {
        store.updateActiveScore { $0.recordings = [Recording(name: "Album", tracks: [track])] }
    }

    private func report(paused: Bool, isAd: Bool = false) {
        engine.handleBridgeMessage([
            "type": "playbackState",
            "videoId": track.videoID,
            "currentTime": 42.5,
            "duration": 300.0,
            "paused": paused,
            "readyState": 4,
            "isAd": isAd
        ])
    }

    func testPausedPlacementHasNoTimestampButExplicitBindingStillWorks() {
        addRecording()
        report(paused: true)
        XCTAssertNil(session.placementStampTarget)
        XCTAssertEqual(session.placementUnmappedReason, "paused")
        XCTAssertNotNil(session.syncClickBlockReason)
        XCTAssertEqual(session.currentStampTarget?.timeSeconds, 42.5)
        XCTAssertNil(session.stampBlockReason)
    }

    func testPlacementAndSyncClicksWorkWhilePlaying() {
        addRecording()
        report(paused: false)
        XCTAssertEqual(session.placementStampTarget?.timeSeconds, 42.5)
        XCTAssertEqual(session.placementStampTarget?.track.id, track.id)
        XCTAssertNil(session.syncClickBlockReason)
    }

    func testAdBlocksPlacementTimestampAndSyncClicks() {
        addRecording()
        report(paused: false, isAd: true)
        XCTAssertNil(session.placementStampTarget)
        XCTAssertEqual(session.placementUnmappedReason, "ad playing")
        XCTAssertEqual(session.syncClickBlockReason, session.stampBlockReason)
    }

    func testMissingRecordingIsReportedAheadOfPause() {
        XCTAssertNil(session.placementStampTarget)
        XCTAssertEqual(session.placementUnmappedReason, "no active track")
        XCTAssertNotNil(session.syncClickBlockReason)
        XCTAssertEqual(session.syncClickBlockReason, session.stampBlockReason)
    }
}
