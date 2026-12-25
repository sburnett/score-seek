import AppKit
import PDFKit
import XCTest
@testable import ScoreSeek

/// Delivers mouse events to whichever view hit-testing picks, so PDFKit's own subviews get the same
/// chance to consume a click as they do in the running app.
@MainActor
final class MarkerPlacementTests: XCTestCase {
    private var window: NSWindow!
    private var pdfView: ScorePDFView!
    private var placements: [(pageIndex: Int, x: Double, y: Double)] = []

    private let blankPoint = CGPoint(x: 200, y: 60)
    private var textPoint: CGPoint = .zero

    override func setUp() async throws {
        placements = []
        let document = try makePDFWithText()
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 500, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        pdfView = ScorePDFView(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        window.contentView?.addSubview(pdfView)
        pdfView.document = document
        pdfView.applyDisplayStyle(.continuous)
        pdfView.applyZoomFactor(1.0)
        pdfView.onCanvasClickToPlace = { [weak self] page, x, y in
            self?.placements.append((page, x, y))
        }
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        pdfView.layoutSubtreeIfNeeded()

        // PDFKit works out its visible pages asynchronously.
        let deadline = Date().addingTimeInterval(5)
        while pdfView.visiblePages.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(pdfView.visiblePages.isEmpty, "Test setup: page never became visible")

        let page = try XCTUnwrap(document.page(at: 0))
        let selection = try XCTUnwrap(document.findString("Allegro", withOptions: []).first)
        let textBounds = selection.bounds(for: page)
        textPoint = CGPoint(x: textBounds.midX, y: textBounds.midY)
        XCTAssertTrue(pdfView.areaOfInterest(for: pdfView.convert(textPoint, from: page)).contains(.textArea))
        XCTAssertFalse(pdfView.areaOfInterest(for: pdfView.convert(blankPoint, from: page)).contains(.textArea))
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        pdfView = nil
    }

    func testOptionClickPlacesMarkerOverBlankSpace() throws {
        try click(at: blankPoint, modifiers: .option)
        try assertSinglePlacement(at: blankPoint)
    }

    func testOptionClickPlacesMarkerOverText() throws {
        try click(at: textPoint, modifiers: .option)
        try assertSinglePlacement(at: textPoint)
    }

    func testAddMarkerModeClickPlacesMarkerOverBlankSpace() throws {
        pdfView.isAddMarkerMode = true
        try click(at: blankPoint)
        try assertSinglePlacement(at: blankPoint)
    }

    func testAddMarkerModeClickPlacesMarkerOverText() throws {
        pdfView.isAddMarkerMode = true
        try click(at: textPoint)
        try assertSinglePlacement(at: textPoint)
    }

    func testPlainClickOverTextDoesNotPlaceMarker() throws {
        try click(at: textPoint)
        XCTAssertTrue(placements.isEmpty)
    }

    func testPillOverTextStillReceivesClickInAddMarkerMode() throws {
        pdfView.isAddMarkerMode = true
        let bounds = try firstPage().bounds(for: .cropBox)
        let marker = Marker(
            label: "A",
            pageIndex: 0,
            normalizedX: textPoint.x / bounds.width,
            normalizedY: 0.5
        )
        pdfView.updateMarkers(
            [MarkerDisplayItem(marker: marker, isMapped: true, isActive: false, tooltip: "A")],
            draft: nil
        )
        let pill = try XCTUnwrap(pdfView.markerOverlay.pillView(for: marker.id) as? MarkerPillView)
        var pillClicks = 0
        pill.onLeftClick = { _, _, _, _, _ in pillClicks += 1 }

        try click(atWindowPoint: pill.convert(NSPoint(x: pill.bounds.midX, y: pill.bounds.midY), to: nil))
        XCTAssertEqual(pillClicks, 1)
        XCTAssertTrue(placements.isEmpty)
    }

    func testNamingPopoverAppearsBeforeSwiftUIDeliversDraft() throws {
        let controller = PDFViewerController()
        controller.pdfView = pdfView
        var cancelled = false
        // Deliberately no updateMarkers(_:draft:) call first: SwiftUI has not caught up yet.
        controller.presentNamingPopover(
            for: DraftMarkerPlacement(pageIndex: 0, normalizedX: 0.5, normalizedY: 0.5, placeholderLabel: "A"),
            suggestedLabel: "A",
            sections: [],
            initialSectionID: nil,
            capturedTimestampSummary: nil,
            onCommit: { _, _ in },
            onCancel: { cancelled = true }
        )
        defer { controller.closePopover() }
        XCTAssertNotNil(pdfView.markerOverlay.currentDraftPillView())
        XCTAssertFalse(window.childWindows?.isEmpty ?? true, "Naming popover should be attached to the window")
        XCTAssertFalse(cancelled)
    }

    // MARK: - Helpers

    private func firstPage() throws -> PDFPage {
        try XCTUnwrap(pdfView.document?.page(at: 0))
    }

    private func click(at pagePoint: CGPoint, modifiers: NSEvent.ModifierFlags = []) throws {
        let viewPoint = pdfView.convert(pagePoint, from: try firstPage())
        try click(atWindowPoint: pdfView.convert(viewPoint, to: nil), modifiers: modifiers)
    }

    private func click(atWindowPoint point: NSPoint, modifiers: NSEvent.ModifierFlags = []) throws {
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
        }
        // Dispatch as NSWindow does (hit-test, then deliver to the hit view) rather than through
        // NSApp.sendEvent, which drops the first click whenever the test app is inactive. Reading
        // the event from the queue sets NSApp.currentEvent, as in the running app. The mouse-up is
        // queued up front because text selection may run a loop that waits for it.
        NSApp.postEvent(try event(.leftMouseDown), atStart: false)
        NSApp.postEvent(try event(.leftMouseUp), atStart: false)
        let down = try XCTUnwrap(nextEvent(.leftMouseDown))
        let frameView = try XCTUnwrap(window.contentView?.superview)
        let target = try XCTUnwrap(frameView.hitTest(frameView.convert(point, from: nil)))
        target.mouseDown(with: down)
        if let up = nextEvent(.leftMouseUp) {
            target.mouseUp(with: up)
        }
    }

    private func nextEvent(_ mask: NSEvent.EventTypeMask) -> NSEvent? {
        NSApp.nextEvent(matching: mask, until: Date().addingTimeInterval(0.1), inMode: .default, dequeue: true)
    }

    private func assertSinglePlacement(at pagePoint: CGPoint, line: UInt = #line) throws {
        XCTAssertEqual(placements.count, 1, line: line)
        guard let placement = placements.first else { return }
        let expected = CoordinateMath.normalizedPoint(from: pagePoint, on: try firstPage())
        XCTAssertEqual(placement.pageIndex, 0, line: line)
        XCTAssertEqual(placement.x, expected.0, accuracy: 0.01, line: line)
        XCTAssertEqual(placement.y, expected.1, accuracy: 0.01, line: line)
    }

    private func makePDFWithText() throws -> PDFDocument {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 300)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        ctx.beginPDFPage(nil)
        let text = NSAttributedString(
            string: "Allegro",
            attributes: [.font: NSFont.systemFont(ofSize: 48)]
        )
        ctx.textPosition = CGPoint(x: 100, y: 140)
        CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }
}
