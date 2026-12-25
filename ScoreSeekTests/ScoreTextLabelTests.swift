import XCTest
@testable import ScoreSeek

final class ScoreTextLabelTests: XCTestCase {
    func testKeepsPlausibleLabelsAndCollapsesWhitespace() {
        XCTAssertEqual(ScoreTextLabel.label(from: " A\n"), "A")
        XCTAssertEqual(ScoreTextLabel.label(from: "142"), "142")
        XCTAssertEqual(ScoreTextLabel.label(from: "Allegro\n  con brio"), "Allegro con brio")
    }

    func testRejectsMissingTextSymbolsAndLongPassages() {
        XCTAssertNil(ScoreTextLabel.label(from: nil))
        XCTAssertNil(ScoreTextLabel.label(from: " \n "))
        XCTAssertNil(ScoreTextLabel.label(from: "\u{E050}"))
        XCTAssertNil(ScoreTextLabel.label(from: "A\u{F0B7}"))
        XCTAssertNil(ScoreTextLabel.label(from: "&#"))
        XCTAssertNil(ScoreTextLabel.label(from: String(repeating: "la ", count: 30)))
    }
}
