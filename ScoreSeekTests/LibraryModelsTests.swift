import XCTest
@testable import ScoreSeek

final class LibraryModelsTests: XCTestCase {
    func testScoreJSONRoundTripUsesUUIDDictionaryForTimestamps() throws {
        let markerA = Marker(label: "A", pageIndex: 0, normalizedX: 0.25, normalizedY: 0.4)
        let markerB = Marker(label: "B", pageIndex: 2, normalizedX: 0.6, normalizedY: 0.2)
        let track1 = Track(title: "I. Allegro", videoID: "dQw4w9WgXcQ", source: .youtubeMusic, durationSeconds: 420)
        let recording = Recording(
            name: "Karajan 1963",
            sourceURL: "https://music.youtube.com/browse/MPREb_test",
            tracks: [track1],
            timestamps: [
                markerA.id: MarkerTimestamp(trackID: track1.id, timeSeconds: 18.5)
            ]
        )

        let score = Score(
            title: "Symphony No. 3",
            composer: "Beethoven",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/eroica.pdf"),
            sections: [ScoreSection(name: "I. Allegro con brio", sortOrder: 0)],
            markers: [markerB, markerA],
            recordings: [recording]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(score)

        // Verify timestamps encoded as a JSON object keyed by UUID string, not an alternating array.
        let rawJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rawRecordings = try XCTUnwrap(rawJSON["recordings"] as? [[String: Any]])
        let rawTimestamps = try XCTUnwrap(rawRecordings.first?["timestamps"] as? [String: Any])
        XCTAssertNotNil(rawTimestamps[markerA.id.uuidString])

        let decoded = try JSONDecoder().decode(Score.self, from: data)
        XCTAssertEqual(decoded.id, score.id)
        XCTAssertEqual(decoded.title, score.title)
        XCTAssertEqual(decoded.recordings.first?.timestamps[markerA.id], MarkerTimestamp(trackID: track1.id, timeSeconds: 18.5))
        XCTAssertEqual(decoded.sortedMarkers.map(\.label), ["A", "B"])
    }

    func testSortedMarkersOrdersByTimestampAcrossTracksAndOverridesCoordinates() {
        // mB sits slightly higher on page 0 than mA (smaller normalizedY),
        // and mRepeat jumps back to page 0 after mC on page 2.
        let mA = Marker(label: "A", pageIndex: 0, normalizedX: 0.20, normalizedY: 0.43)
        let mB = Marker(label: "B", pageIndex: 0, normalizedX: 0.75, normalizedY: 0.41)
        let mTieEarlier = Marker(label: "Tie1", pageIndex: 1, normalizedX: 0.20, normalizedY: 0.30)
        let mTieLater = Marker(label: "Tie2", pageIndex: 1, normalizedX: 0.60, normalizedY: 0.30)
        let mC = Marker(label: "C", pageIndex: 2, normalizedX: 0.30, normalizedY: 0.50)
        let mRepeat = Marker(label: "DC", pageIndex: 0, normalizedX: 0.25, normalizedY: 0.10)

        let track1 = Track(title: "I. Allegro", videoID: "aaaaaaaaaaa", source: .youtubeMusic)
        let track2 = Track(title: "II. Adagio", videoID: "bbbbbbbbbbb", source: .youtubeMusic)
        let recording = Recording(
            name: "Multi-Track",
            tracks: [track1, track2],
            timestamps: [
                mA.id: MarkerTimestamp(trackID: track1.id, timeSeconds: 10.0),
                mB.id: MarkerTimestamp(trackID: track1.id, timeSeconds: 20.0),
                mTieEarlier.id: MarkerTimestamp(trackID: track1.id, timeSeconds: 45.0),
                mTieLater.id: MarkerTimestamp(trackID: track1.id, timeSeconds: 45.0),
                mC.id: MarkerTimestamp(trackID: track2.id, timeSeconds: 5.0),
                mRepeat.id: MarkerTimestamp(trackID: track2.id, timeSeconds: 30.0)
            ]
        )

        let score = Score(
            title: "Ordering Test",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/order.pdf"),
            markers: [mRepeat, mC, mTieLater, mB, mTieEarlier, mA],
            recordings: [recording]
        )

        XCTAssertEqual(
            score.sortedMarkers(for: recording).map(\.label),
            ["A", "B", "Tie1", "Tie2", "C", "DC"]
        )
    }

    func testSortedMarkersFallsBackToCoordinatesWhenTimestampsUnavailable() {
        let m1 = Marker(label: "P1-Top", pageIndex: 0, normalizedX: 0.50, normalizedY: 0.20)
        let m2 = Marker(label: "P1-BotL", pageIndex: 0, normalizedX: 0.20, normalizedY: 0.60)
        let m3 = Marker(label: "P1-BotR", pageIndex: 0, normalizedX: 0.80, normalizedY: 0.60)
        let m4 = Marker(label: "P2", pageIndex: 1, normalizedX: 0.10, normalizedY: 0.10)

        let orphanedTrackID = UUID()
        let activeTrack = Track(title: "T1", videoID: "aaaaaaaaaaa", source: .youtubeMusic)
        let emptyRecording = Recording(name: "Unmapped", tracks: [activeTrack], timestamps: [:])
        let orphanedRecording = Recording(
            name: "Orphaned",
            tracks: [activeTrack],
            timestamps: [m4.id: MarkerTimestamp(trackID: orphanedTrackID, timeSeconds: 1.0)]
        )

        let score = Score(
            title: "Fallback Test",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/fallback.pdf"),
            markers: [m4, m3, m1, m2],
            recordings: [emptyRecording, orphanedRecording]
        )

        let expected = ["P1-Top", "P1-BotL", "P1-BotR", "P2"]
        XCTAssertEqual(score.sortedMarkers(for: nil).map(\.label), expected)
        XCTAssertEqual(score.sortedMarkers(for: emptyRecording).map(\.label), expected)
        XCTAssertEqual(score.sortedMarkers(for: orphanedRecording).map(\.label), expected)
    }

    func testSortedMarkersMergesTimestampedAndUnmappedMarkers() {
        let mA = Marker(label: "A", pageIndex: 0, normalizedX: 0.20, normalizedY: 0.43)
        let mB = Marker(label: "B", pageIndex: 0, normalizedX: 0.75, normalizedY: 0.41)
        let mUnmappedMid = Marker(label: "U1", pageIndex: 1, normalizedX: 0.30, normalizedY: 0.50)
        let mC = Marker(label: "C", pageIndex: 2, normalizedX: 0.40, normalizedY: 0.20)
        let mUnmappedEnd = Marker(label: "U2", pageIndex: 3, normalizedX: 0.20, normalizedY: 0.20)

        let track = Track(title: "T1", videoID: "aaaaaaaaaaa", source: .youtubeMusic)
        let recording = Recording(
            name: "Partial",
            tracks: [track],
            timestamps: [
                mA.id: MarkerTimestamp(trackID: track.id, timeSeconds: 12.0),
                mB.id: MarkerTimestamp(trackID: track.id, timeSeconds: 25.0),
                mC.id: MarkerTimestamp(trackID: track.id, timeSeconds: 90.0)
            ]
        )

        let score = Score(
            title: "Mixed Test",
            pdfReference: PDFFileReference(bookmarkData: nil, lastKnownPath: "/tmp/mixed.pdf"),
            markers: [mUnmappedEnd, mC, mB, mUnmappedMid, mA],
            recordings: [recording]
        )

        XCTAssertEqual(
            score.sortedMarkers(for: recording).map(\.label),
            ["A", "B", "U1", "C", "U2"]
        )
    }

    func testMarkerSizeRoundTripsThroughJSON() throws {
        let marker = Marker(
            label: "A",
            pageIndex: 0,
            normalizedX: 0.25,
            normalizedY: 0.4,
            size: NormalizedSize(width: 0.05, height: 0.03)
        )
        let decoded = try JSONDecoder().decode(Marker.self, from: JSONEncoder().encode(marker))
        XCTAssertEqual(decoded, marker)
    }

    func testMarkerSavedBeforeSizesExistedStillLoads() throws {
        let json = """
        {"id": "7B0C1B52-54B5-4B0E-9B53-0B3C6B0B7A11", "label": "A", "pageIndex": 3,
         "normalizedX": 0.25, "normalizedY": 0.4}
        """
        let marker = try JSONDecoder().decode(Marker.self, from: Data(json.utf8))
        XCTAssertNil(marker.size)
        XCTAssertEqual(marker.label, "A")
        XCTAssertEqual(marker.normalizedX, 0.25)
        XCTAssertEqual(marker.normalizedY, 0.4)
    }
}
