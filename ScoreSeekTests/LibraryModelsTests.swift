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
}
