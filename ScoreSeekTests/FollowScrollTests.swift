import AppKit
import PDFKit
import XCTest
@testable import ScoreSeek

final class FollowScrollTests: XCTestCase {
    private let viewport = CGSize(width: 800, height: 1000)

    private func mark(_ y: CGFloat, x: CGFloat = 100) -> CGRect {
        CGRect(x: x, y: y, width: 24, height: 24)
    }

    func testStaysPutWhenBothAreVisible() {
        XCTAssertNil(FollowScroll.offset(current: mark(500), next: mark(800), viewport: viewport))
    }

    func testScrollsToFitBoth() {
        XCTAssertEqual(
            FollowScroll.offset(current: mark(800), next: mark(1200), viewport: viewport),
            CGVector(dx: 0, dy: 700)
        )
    }

    func testMovesAboveAnchorIfThatFitsBoth() throws {
        let offset = try XCTUnwrap(FollowScroll.offset(current: mark(500), next: mark(1320), viewport: viewport))
        let area = FollowScroll.comfortableArea(in: viewport)
        XCTAssertGreaterThanOrEqual(500 - offset.dy, area.minY)
        XCTAssertLessThanOrEqual(1344 - offset.dy, area.maxY)
    }

    func testAnchorsCurrentWhenBothCannotFit() {
        XCTAssertEqual(
            FollowScroll.offset(current: mark(500), next: mark(3000), viewport: viewport),
            CGVector(dx: 0, dy: 400)
        )
    }

    func testFitsNextMarkerDrawnSlightlyHigherOnSameLine() {
        XCTAssertEqual(
            FollowScroll.offset(current: mark(1000), next: mark(985, x: 600), viewport: viewport),
            CGVector(dx: 0, dy: 885)
        )
    }

    func testWithoutNextScrollsOnlyFromLowerPart() {
        XCTAssertNil(FollowScroll.offset(current: mark(300), next: nil, viewport: viewport))
        XCTAssertEqual(
            FollowScroll.offset(current: mark(500), next: nil, viewport: viewport),
            CGVector(dx: 0, dy: 400)
        )
    }

    func testRevealsMarkerOffToTheSide() {
        XCTAssertEqual(FollowScroll.offset(current: mark(100, x: 900), next: nil, viewport: viewport)?.dx, 132)
        XCTAssertEqual(FollowScroll.offset(current: mark(100, x: -50), next: nil, viewport: viewport)?.dx, -58)
    }

    func testIsAhead() {
        func ahead(_ next: CGFloat, page: Int) -> Bool {
            FollowScroll.isAhead(next: mark(next), nextPage: page, current: mark(400), currentPage: 1)
        }
        XCTAssertTrue(ahead(600, page: 1))
        XCTAssertTrue(ahead(385, page: 1), "Same line, drawn slightly higher")
        XCTAssertFalse(ahead(100, page: 1))
        XCTAssertTrue(ahead(100, page: 2))
        XCTAssertFalse(ahead(900, page: 0))
    }
}

/// Checks that the scroll decision reaches PDFKit's scroll view correctly.
@MainActor
final class FollowMarkerViewTests: XCTestCase {
    private var window: NSWindow!
    private var pdfView: ScorePDFView!

    override func setUp() async throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0..<6 {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()

        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 700, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        pdfView = ScorePDFView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        window.contentView?.addSubview(pdfView)
        pdfView.document = try XCTUnwrap(PDFDocument(data: data as Data))
        window.makeKeyAndOrderFront(nil)
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        pdfView = nil
    }

    private func show(zoom: Double) {
        pdfView.applyZoomFactor(zoom)
        settle()
    }

    private func settle() {
        pdfView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    private func marker(page: Int, y: Double, x: Double = 0.2) -> Marker {
        Marker(label: "M", pageIndex: page, normalizedX: x, normalizedY: y)
    }

    /// The marker's rect in the view, measured down from the top-left corner.
    private func position(_ marker: Marker) throws -> CGRect {
        let page = try XCTUnwrap(pdfView.document?.page(at: marker.pageIndex))
        let rect = pdfView.convert(CoordinateMath.pdfRect(for: marker, on: page), from: page)
        let y = pdfView.isFlipped ? rect.minY : pdfView.bounds.height - rect.maxY
        return CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
    }

    private func assertNearTop(_ marker: Marker, line: UInt = #line) throws {
        settle()
        let rect = try position(marker)
        XCTAssertEqual(rect.minY, 50, accuracy: 3, line: line)
        XCTAssertGreaterThanOrEqual(rect.minX, 0, line: line)
        XCTAssertLessThanOrEqual(rect.maxX, 700, line: line)
    }

    func testScrollsToOffscreenPageThenStaysPut() throws {
        show(zoom: 1)
        let current = marker(page: 3, y: 0.3)
        let next = marker(page: 3, y: 0.6)
        XCTAssertTrue(pdfView.followMarker(current, next: next))
        try assertNearTop(current)
        XCTAssertLessThan(try position(next).maxY, 500)

        XCTAssertFalse(pdfView.followMarker(next, next: next), "Both already visible")
    }

    func testFollowsAcrossPageBoundary() throws {
        show(zoom: 1)
        let current = marker(page: 1, y: 0.9)
        let next = marker(page: 2, y: 0.2)
        XCTAssertTrue(pdfView.followMarker(current, next: next))
        try assertNearTop(current)
        XCTAssertLessThan(try position(next).maxY, 500)
    }

    func testNavigatePutsMarkerNearTop() throws {
        show(zoom: 2)
        let target = marker(page: 4, y: 0.5)
        pdfView.navigateToMarker(target, pulse: false)
        try assertNearTop(target)
    }

    func testContextMenuCannotChangeDisplayMode() throws {
        show(zoom: 1)
        let center = NSPoint(x: 350, y: 250)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: center, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        // PDFKit's page view, not the PDF view itself, is what gets right-clicked.
        let superview = try XCTUnwrap(pdfView.superview)
        let point = superview.convert(center, from: nil)
        // PDFKit adds its page views asynchronously.
        let deadline = Date().addingTimeInterval(5)
        while pdfView.hitTest(point) === pdfView.documentView, Date() < deadline { settle() }
        let pageView = try XCTUnwrap(pdfView.hitTest(point))
        XCTAssertFalse(pageView === pdfView)
        for view in [pdfView, pageView] as [NSView] {
            let items = try XCTUnwrap(view.menu(for: event), "\(type(of: view))").items
            XCTAssertTrue(items.contains { $0.title == "Zoom In" })
            XCTAssertFalse(items.contains { $0.title.contains("Page") && $0.title != "Next Page" && $0.title != "Previous Page" },
                           "\(items.map(\.title))")
            XCTAssertFalse(zip(items, items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem })
        }
    }
}
