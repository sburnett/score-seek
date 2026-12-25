import CoreGraphics
import XCTest
@testable import ScoreSeek

final class CoordinateMathTests: XCTestCase {
    func testStandardPortraitCropBoxRoundTrip() {
        let cropBox = CGRect(x: 0, y: 0, width: 612, height: 792)

        // Top-left corner in normalized space maps to (0, 792) in PDF space.
        let topLeftPDF = CoordinateMath.pdfPoint(fromNormalizedX: 0.0, normalizedY: 0.0, in: cropBox)
        XCTAssertEqual(topLeftPDF.x, 0, accuracy: 0.001)
        XCTAssertEqual(topLeftPDF.y, 792, accuracy: 0.001)

        let backTopLeft = CoordinateMath.normalizedPoint(from: topLeftPDF, in: cropBox)
        XCTAssertEqual(backTopLeft.x, 0.0, accuracy: 0.0001)
        XCTAssertEqual(backTopLeft.y, 0.0, accuracy: 0.0001)

        // Arbitrary interior point.
        let sample = CGPoint(x: 153, y: 594) // 25% from left, 25% from top
        let normalized = CoordinateMath.normalizedPoint(from: sample, in: cropBox)
        XCTAssertEqual(normalized.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(normalized.y, 0.25, accuracy: 0.0001)

        let roundTrip = CoordinateMath.pdfPoint(fromNormalizedX: normalized.x, normalizedY: normalized.y, in: cropBox)
        XCTAssertEqual(roundTrip.x, sample.x, accuracy: 0.001)
        XCTAssertEqual(roundTrip.y, sample.y, accuracy: 0.001)
    }

    func testLandscapeAndNonZeroOriginCropBox() {
        let cropBox = CGRect(x: 36, y: 72, width: 842, height: 595)
        let pdfPoint = CoordinateMath.pdfPoint(fromNormalizedX: 0.6, normalizedY: 0.8, in: cropBox)
        XCTAssertEqual(pdfPoint.x, 36 + 0.6 * 842, accuracy: 0.001)
        XCTAssertEqual(pdfPoint.y, 72 + 0.2 * 595, accuracy: 0.001)

        let back = CoordinateMath.normalizedPoint(from: pdfPoint, in: cropBox)
        XCTAssertEqual(back.x, 0.6, accuracy: 0.0001)
        XCTAssertEqual(back.y, 0.8, accuracy: 0.0001)
    }

    func testClampsOutOfBoundsCoordinates() {
        let cropBox = CGRect(x: 10, y: 20, width: 100, height: 200)
        let below = CoordinateMath.normalizedPoint(from: CGPoint(x: -50, y: 500), in: cropBox)
        XCTAssertEqual(below.x, 0.0, accuracy: 0.0001)
        XCTAssertEqual(below.y, 0.0, accuracy: 0.0001)

        let above = CoordinateMath.normalizedPoint(from: CGPoint(x: 500, y: -50), in: cropBox)
        XCTAssertEqual(above.x, 1.0, accuracy: 0.0001)
        XCTAssertEqual(above.y, 1.0, accuracy: 0.0001)
    }

    // MARK: - Marker rectangles

    private let offsetCropBox = CGRect(x: 36, y: 72, width: 800, height: 600)

    private func assertEqual(_ actual: CGRect, _ expected: CGRect, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.001, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.001, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.001, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.001, line: line)
    }

    func testRectRoundTripWithNonZeroOriginCropBox() throws {
        let rect = CGRect(x: 196, y: 492, width: 80, height: 60)
        let normalized = try XCTUnwrap(CoordinateMath.normalizedRect(from: rect, in: offsetCropBox))
        XCTAssertEqual(normalized.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(normalized.y, 0.25, accuracy: 0.0001)
        XCTAssertEqual(normalized.size.width, 0.1, accuracy: 0.0001)
        XCTAssertEqual(normalized.size.height, 0.1, accuracy: 0.0001)

        assertEqual(
            CoordinateMath.pdfRect(centerX: normalized.x, centerY: normalized.y, size: normalized.size, in: offsetCropBox),
            rect
        )
    }

    func testRectDrawnPastPageEdgeIsCropped() throws {
        let rect = CGRect(x: 16, y: 652, width: 60, height: 60)
        let normalized = try XCTUnwrap(CoordinateMath.normalizedRect(from: rect, in: offsetCropBox))
        assertEqual(
            CoordinateMath.pdfRect(centerX: normalized.x, centerY: normalized.y, size: normalized.size, in: offsetCropBox),
            CGRect(x: 36, y: 652, width: 40, height: 20)
        )
    }

    func testRectWithNoAreaOnPageIsNil() {
        XCTAssertNil(CoordinateMath.normalizedRect(from: CGRect(x: 0, y: 0, width: 20, height: 20), in: offsetCropBox))
        XCTAssertNil(CoordinateMath.normalizedRect(from: CGRect(x: 100, y: 100, width: 0, height: 20), in: offsetCropBox))
    }

    func testRectCenteredNearEdgeIsShiftedInsideAtFullSize() {
        let size = NormalizedSize(width: 0.1, height: 0.1)
        assertEqual(
            CoordinateMath.pdfRect(centerX: 0, centerY: 0, size: size, in: offsetCropBox),
            CGRect(x: 36, y: 612, width: 80, height: 60)
        )
        assertEqual(
            CoordinateMath.pdfRect(centerX: 1, centerY: 1, size: size, in: offsetCropBox),
            CGRect(x: 756, y: 72, width: 80, height: 60)
        )
    }

    func testRectWithoutSizeUsesDefaultCenteredOnPoint() {
        let rect = CoordinateMath.pdfRect(centerX: 0.5, centerY: 0.5, size: nil, in: offsetCropBox)
        XCTAssertEqual(rect.size, CoordinateMath.defaultMarkerSize)
        XCTAssertEqual(rect.midX, 436, accuracy: 0.001)
        XCTAssertEqual(rect.midY, 372, accuracy: 0.001)
    }
}
