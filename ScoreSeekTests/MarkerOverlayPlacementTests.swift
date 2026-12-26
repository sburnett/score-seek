import AppKit
import PDFKit
import SwiftUI
import XCTest
@testable import ScoreSeek

/// The overlay lives inside PDFKit's scrolled content, so that macOS blurs markers beneath the toolbar.
@MainActor
final class MarkerOverlayPlacementTests: XCTestCase {
    private var window: NSWindow!
    private var pdfView: ScorePDFView!
    private let markers = (0..<8).map {
        Marker(label: "M\($0)", pageIndex: $0, normalizedX: 0.5, normalizedY: 0.5)
    }

    override func setUp() async throws {
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 700, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        pdfView = ScorePDFView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        window.contentView?.addSubview(pdfView)
        pdfView.document = try makeDocument()
        pdfView.updateMarkers(
            markers.map { MarkerDisplayItem(marker: $0, isMapped: true, isActive: false, tooltip: $0.label) },
            draft: nil
        )
        window.makeKeyAndOrderFront(nil)
        settle()
    }

    override func tearDown() async throws {
        pdfView.closeActivePopover()
        window.close()
        window = nil
        pdfView = nil
    }

    func testMarkersStayAbovePagesThatPDFKitAddsWhileScrolling() throws {
        for zoom in [0.5, 1.0, 2.0] {
            pdfView.applyZoomFactor(zoom)
            for marker in markers + markers.reversed() {
                pdfView.navigateToMarker(marker, pulse: false)
                assertBecomesClickable(marker, "page \(marker.pageIndex) at zoom \(zoom)")
            }
        }
    }

    func testMarkersSurviveReplacingTheDocument() throws {
        pdfView.document = try makeDocument()
        settle()
        pdfView.navigateToMarker(markers[2], pulse: false)
        assertBecomesClickable(markers[2], "after replacing the document")
    }

    /// Borders are drawn in the marker's own coordinates, so these must match the window's at every zoom.
    func testZoomDoesNotScaleBorders() throws {
        for zoom in [0.5, 1.0, 2.0] {
            pdfView.applyZoomFactor(zoom)
            pdfView.navigateToMarker(markers[1], pulse: false)
            settle()
            let view = try XCTUnwrap(pdfView.markerOverlay.markerView(for: markers[1].id))
            let unit = view.convert(NSRect(x: 0, y: 0, width: 1, height: 1), to: nil)
            XCTAssertEqual(unit.width, 1, accuracy: 0.001, "zoom \(zoom)")
            XCTAssertEqual(unit.height, 1, accuracy: 0.001, "zoom \(zoom)")

            let page = try XCTUnwrap(pdfView.document?.page(at: 1))
            let expected = pdfView.convert(CoordinateMath.pdfRect(for: markers[1], on: page), from: page)
            let actual = pdfView.convert(view.bounds, from: view)
            XCTAssertEqual(actual.midX, expected.midX, accuracy: 0.01, "zoom \(zoom)")
            XCTAssertEqual(actual.midY, expected.midY, accuracy: 0.01, "zoom \(zoom)")
            XCTAssertEqual(actual.width, expected.width, accuracy: 0.01, "zoom \(zoom)")
        }
    }

    func testRestackingKeepsPopoverOpen() throws {
        pdfView.navigateToMarker(markers[0], pulse: false)
        settle()
        let anchor = try XCTUnwrap(pdfView.markerOverlay.markerView(for: markers[0].id))
        var closed = false
        pdfView.showPopover(content: { Text("Hi") }, relativeTo: anchor, onClose: { closed = true })
        settle()

        // Stands in for a page view that PDFKit adds above the overlay.
        let documentView = try XCTUnwrap(pdfView.markerOverlay.superview)
        let newcomer = NSView(frame: .zero)
        documentView.addSubview(newcomer)
        defer { newcomer.removeFromSuperview() }
        pdfView.repositionOverlay()
        settle()

        XCTAssertIdentical(documentView.subviews.last, pdfView.markerOverlay)
        XCTAssertFalse(closed)
        XCTAssertFalse(window.childWindows?.isEmpty ?? true)
    }

    // MARK: - Helpers

    private func settle() {
        pdfView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    }

    private func isClickable(_ marker: Marker) -> Bool {
        guard let view = pdfView.markerOverlay.markerView(for: marker.id),
              let frameView = window.contentView?.superview
        else { return false }
        let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        return frameView.hitTest(frameView.convert(center, from: nil)) === view
    }

    /// PDFKit adds page views asynchronously. This waits for them without touching the PDF view, to check that
    /// the overlay keeps up on its own.
    /// PDFKit adds page views asynchronously. This waits for them without touching the PDF view, to check that
    /// the overlay keeps up on its own.
    private func assertBecomesClickable(_ marker: Marker, _ message: String, line: UInt = #line) {
        waitUntilClickable(marker)
        XCTAssertTrue(isClickable(marker), message, line: line)
        // PDFKit may add more pages, which cover the marker until the main loop's next turn.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        waitUntilClickable(marker)
        XCTAssertTrue(isClickable(marker), "\(message), after more pages were added", line: line)
    }

    private func waitUntilClickable(_ marker: Marker) {
        let deadline = Date().addingTimeInterval(3)
        while !isClickable(marker), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func makeDocument() throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in markers {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }
}
