import XCTest
@testable import ScoreSeek

final class AutoLabelTests: XCTestCase {
    func testIncrementsUppercaseLetters() {
        XCTAssertEqual(AutoLabeler.nextLabel(after: "A", totalMarkerCount: 1), "B")
        XCTAssertEqual(AutoLabeler.nextLabel(after: "Y", totalMarkerCount: 25), "Z")
        XCTAssertEqual(AutoLabeler.nextLabel(after: "Z", totalMarkerCount: 26), "Marker 27")
    }

    func testIncrementsIntegersAndPrefixedIntegers() {
        XCTAssertEqual(AutoLabeler.nextLabel(after: "14", totalMarkerCount: 3), "15")
        XCTAssertEqual(AutoLabeler.nextLabel(after: "m. 32", totalMarkerCount: 4), "m. 33")
        XCTAssertEqual(AutoLabeler.nextLabel(after: "R3", totalMarkerCount: 2), "R4")
        XCTAssertEqual(AutoLabeler.nextLabel(after: "M1", totalMarkerCount: 1), "M2")
    }

    func testFallbacksWhenNilOrNonNumericWord() {
        XCTAssertEqual(AutoLabeler.nextLabel(after: nil, totalMarkerCount: 0), "Marker 1")
        XCTAssertEqual(AutoLabeler.nextLabel(after: "Coda", totalMarkerCount: 7), "Marker 8")
    }

    func testPrecedingMarkerUsesScoreOrder() {
        let m1 = Marker(label: "A", pageIndex: 0, normalizedX: 0.2, normalizedY: 0.3)
        let m2 = Marker(label: "B", pageIndex: 0, normalizedX: 0.5, normalizedY: 0.7)
        let m3 = Marker(label: "C", pageIndex: 2, normalizedX: 0.4, normalizedY: 0.2)

        let beforeM3 = AutoLabeler.precedingMarker(in: [m3, m1, m2], pageIndex: 1, normalizedX: 0.1, normalizedY: 0.5)
        XCTAssertEqual(beforeM3?.label, "B")

        let beforeAll = AutoLabeler.precedingMarker(in: [m3, m1, m2], pageIndex: 0, normalizedX: 0.1, normalizedY: 0.1)
        XCTAssertNil(beforeAll)
    }

    func testTimeFormattingParseAndFormat() {
        XCTAssertEqual(TimeFormatting.format(102.45), "1:42")
        XCTAssertEqual(TimeFormatting.format(102.45, includeTenths: true), "1:42.5")
        XCTAssertEqual(TimeFormatting.parse("1:42.5") ?? -1, 102.5, accuracy: 0.001)
        XCTAssertEqual(TimeFormatting.parse("90") ?? -1, 90.0, accuracy: 0.001)
        XCTAssertEqual(TimeFormatting.parse("1:02:03") ?? -1, 3723.0, accuracy: 0.001)
        XCTAssertNil(TimeFormatting.parse("1:75"))
        XCTAssertNil(TimeFormatting.parse("abc"))
    }
}
