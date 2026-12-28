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
    private var beganCount = 0
    private var placements: [MarkerRegion] = []

    private let blankPoint = CGPoint(x: 200, y: 60)
    private var textPoint: CGPoint = .zero

    override func setUp() async throws {
        placements = []
        beganCount = 0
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
        pdfView.applyZoomFactor(1.0)
        pdfView.onBeginPlacement = { [weak self] in
            self?.beganCount += 1
            return { self?.placements.append($0) }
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

    func testScoreIsInitialFirstResponder() {
        XCTAssertIdentical(window.initialFirstResponder, pdfView)
    }

    func testFocusScoreTakesFocusFromTextField() {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(window.firstResponder is NSTextView)

        let controller = PDFViewerController()
        XCTAssertFalse(controller.focusScore())
        controller.pdfView = pdfView
        XCTAssertTrue(controller.focusScore())
        XCTAssertIdentical(window.firstResponder, pdfView)
    }

    func testMenuShortcutsWinOverPDFScrollingKeys() throws {
        let target = MenuTarget()
        let item = NSMenuItem(title: "Play", action: #selector(MenuTarget.fire), keyEquivalent: " ")
        item.keyEquivalentModifierMask = []
        item.target = target
        let submenu = NSMenu(title: "Playback")
        submenu.addItem(item)
        let menu = NSMenu()
        let holder = NSMenuItem()
        holder.submenu = submenu
        menu.addItem(holder)
        let originalMenu = NSApp.mainMenu
        NSApp.mainMenu = menu
        defer { NSApp.mainMenu = originalMenu }

        pdfView.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        )))
        XCTAssertEqual(target.fireCount, 1)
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

    func testMarkerOverTextStillReceivesClickInAddMarkerMode() throws {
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
        let markerView = try XCTUnwrap(pdfView.markerOverlay.markerView(for: marker.id) as? MarkerRegionView)
        var markerViewClicks = 0
        markerView.onLeftClick = { _, _, _, _, _ in markerViewClicks += 1 }

        try click(atWindowPoint: markerView.convert(NSPoint(x: markerView.bounds.midX, y: markerView.bounds.midY), to: nil))
        XCTAssertEqual(markerViewClicks, 1)
        XCTAssertTrue(placements.isEmpty)
    }

    func testMarkerClickActions() throws {
        func action(isMapped: Bool, addMode: Bool, option: Bool = false) throws -> [String] {
            pdfView.isAddMarkerMode = addMode
            let marker = Marker(label: "A", pageIndex: 0, normalizedX: 0.5, normalizedY: 0.5)
            pdfView.updateMarkers(
                [MarkerDisplayItem(marker: marker, isMapped: isMapped, isActive: false, tooltip: "A")],
                draft: nil
            )
            var actions: [String] = []
            let overlay = pdfView.markerOverlay
            overlay.onBindMarker = { _, _ in actions.append("bind") }
            overlay.onSyncMarker = { _, _ in actions.append("sync") }
            overlay.onSelectMappedMarker = { _ in actions.append("seek") }
            overlay.onUnmappedHint = { _, _ in actions.append("hint") }
            let view = try XCTUnwrap(overlay.markerView(for: marker.id))
            try click(
                atWindowPoint: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil),
                modifiers: option ? .option : []
            )
            return actions
        }

        XCTAssertEqual(try action(isMapped: false, addMode: true), ["sync"])
        XCTAssertEqual(try action(isMapped: true, addMode: true), ["seek"])
        XCTAssertEqual(try action(isMapped: false, addMode: false), ["hint"])
        XCTAssertEqual(try action(isMapped: false, addMode: true, option: true), ["bind"])
        XCTAssertEqual(try action(isMapped: true, addMode: true, option: true), ["bind"])
    }

    func testClickingRehearsalMarkerOnlyOpensItsEditor() throws {
        let marker = RehearsalMarker(
            label: "Run",
            region: MarkerRegion(
                pageIndex: 0,
                normalizedX: 0.5,
                normalizedY: 0.5,
                size: NormalizedSize(width: 0.2, height: 0.2)
            )
        )
        pdfView.updateMarkers([MarkerDisplayItem(rehearsalMarker: marker)], draft: nil)
        var actions: [String] = []
        let overlay = pdfView.markerOverlay
        overlay.onBindMarker = { _, _ in actions.append("bind") }
        overlay.onSyncMarker = { _, _ in actions.append("sync") }
        overlay.onSelectMappedMarker = { _ in actions.append("seek") }
        overlay.onUnmappedHint = { _, _ in actions.append("hint") }
        overlay.onInspectMarker = { _, _ in actions.append("edit") }
        let view = try XCTUnwrap(overlay.markerView(for: marker.id))
        let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)

        for (addMode, modifiers) in [(false, []), (true, []), (true, .option)] as [(Bool, NSEvent.ModifierFlags)] {
            pdfView.isAddMarkerMode = addMode
            actions = []
            try click(atWindowPoint: center, modifiers: modifiers)
            XCTAssertEqual(actions, ["edit"])
        }

        pdfView.updateMarkers([], draft: nil)
        XCTAssertNil(overlay.markerView(for: marker.id))
    }

    func testMainMarkerStaysClickableInsideRehearsalMarker() throws {
        let main = Marker(label: "A", pageIndex: 0, normalizedX: 0.5, normalizedY: 0.5)
        let passage = RehearsalMarker(
            label: "Run",
            region: MarkerRegion(
                pageIndex: 0,
                normalizedX: 0.5,
                normalizedY: 0.5,
                size: NormalizedSize(width: 0.6, height: 0.4)
            )
        )
        let mainItem = MarkerDisplayItem(marker: main, isMapped: true, isActive: false, tooltip: "A")
        // The main marker is already on the score when rehearsal mode adds the passage.
        pdfView.updateMarkers([mainItem], draft: nil)
        pdfView.updateMarkers([MarkerDisplayItem(rehearsalMarker: passage), mainItem], draft: nil)

        var sought: UUID?
        let overlay = pdfView.markerOverlay
        overlay.onSelectMappedMarker = { sought = $0 }
        let view = try XCTUnwrap(overlay.markerView(for: main.id))
        try click(atWindowPoint: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
        XCTAssertEqual(sought, main.id)
    }

    func testClickPlacesDefaultSizedRectangle() throws {
        try click(at: blankPoint, modifiers: .option)
        let rect = try pageRect(XCTUnwrap(placements.first))
        XCTAssertEqual(rect.width, CoordinateMath.defaultMarkerSize.width, accuracy: 0.01)
        XCTAssertEqual(rect.height, CoordinateMath.defaultMarkerSize.height, accuracy: 0.01)
    }

    func testDragDrawsRectangleInAnyDirectionOverText() throws {
        pdfView.isAddMarkerMode = true
        // Bottom-right to top-left, starting on top of text.
        try drag(from: textPoint, to: CGPoint(x: textPoint.x - 60, y: textPoint.y + 40))
        XCTAssertEqual(beganCount, 1)
        XCTAssertEqual(placements.count, 1)
        let rect = try pageRect(XCTUnwrap(placements.first))
        XCTAssertEqual(rect.minX, textPoint.x - 60, accuracy: 1)
        XCTAssertEqual(rect.minY, textPoint.y, accuracy: 1)
        XCTAssertEqual(rect.width, 60, accuracy: 1)
        XCTAssertEqual(rect.height, 40, accuracy: 1)
    }

    func testDragPastPageEdgeIsCroppedToPage() throws {
        try drag(from: CGPoint(x: 30, y: 60), to: CGPoint(x: -20, y: 100), modifiers: .option)
        let rect = try pageRect(XCTUnwrap(placements.first))
        XCTAssertEqual(rect.minX, 0, accuracy: 1)
        XCTAssertEqual(rect.maxX, 30, accuracy: 1)
    }

    func testThinDragIsWidenedToMinimum() throws {
        try drag(from: blankPoint, to: CGPoint(x: blankPoint.x + 50, y: blankPoint.y), modifiers: .option)
        let rect = try pageRect(XCTUnwrap(placements.first))
        XCTAssertEqual(rect.width, 50, accuracy: 1)
        XCTAssertEqual(rect.height, CoordinateMath.minimumMarkerSide, accuracy: 0.01)
    }

    func testLabelTextComesOnlyFromInsideRegion() throws {
        let page = try firstPage()
        let bounds = try XCTUnwrap(pdfView.document?.findString("Allegro", withOptions: []).first).bounds(for: page)
        XCTAssertEqual(pdfView.labelText(in: try region(bounds.insetBy(dx: -4, dy: -4))), "Allegro")
        XCTAssertNil(pdfView.labelText(in: try region(CGRect(x: 180, y: 40, width: 40, height: 40))))

        let first = try XCTUnwrap(pdfView.document?.findString("A", withOptions: []).first).bounds(for: page)
        XCTAssertEqual(pdfView.labelText(in: try region(first)), "A")
    }

    func testMovingMarkerKeepsItsSize() throws {
        let start = CGRect(x: 40, y: 40, width: 50, height: 30)
        let dropped = try dragMarker(start, from: CGPoint(x: 65, y: 55), to: CGPoint(x: 165, y: 75))
        XCTAssertEqual(dropped.kind, .move)
        assertEqual(dropped.rect, CGRect(x: 140, y: 60, width: 50, height: 30))
    }

    func testDraggingCornerResizesMarker() throws {
        let start = CGRect(x: 40, y: 40, width: 50, height: 30)
        let dropped = try dragMarker(start, from: CGPoint(x: 88, y: 68), to: CGPoint(x: 108, y: 88))
        XCTAssertEqual(dropped.kind, .resize)
        assertEqual(dropped.rect, CGRect(x: 40, y: 40, width: 70, height: 50))
    }

    func testCursorMatchesWhatADragWouldDo() throws {
        let r = try region(CGRect(x: 40, y: 40, width: 50, height: 30))
        let marker = Marker(label: "A", pageIndex: 0, normalizedX: r.normalizedX, normalizedY: r.normalizedY, size: r.size)
        let items = [MarkerDisplayItem(marker: marker, isMapped: true, isActive: false, tooltip: "A")]
        pdfView.updateMarkers(items, draft: nil)

        func cursor(_ x: CGFloat, _ y: CGFloat, option: Bool = false) throws -> NSCursor? {
            pdfView.cursor(atWindowPoint: try windowPoint(CGPoint(x: x, y: y)), optionHeld: option)
        }
        // Without Option or Add Marker mode, a marker is only clickable, even at its edges.
        XCTAssertEqual(try cursor(42, 55), .pointingHand)
        XCTAssertNil(try cursor(200, 60))

        for addMode in [false, true] {
            pdfView.isAddMarkerMode = addMode
            let option = !addMode
            XCTAssertEqual(try cursor(65, 55, option: option), .openHand)
            XCTAssertEqual(try cursor(42, 55, option: option), MarkerRegionView.resizeCursor(for: .left))
            XCTAssertEqual(try cursor(65, 68, option: option), MarkerRegionView.resizeCursor(for: .top))
            XCTAssertEqual(try cursor(88, 68, option: option), MarkerRegionView.resizeCursor(for: [.top, .right]))
            XCTAssertEqual(try cursor(200, 60, option: option), .crosshair)
        }
    }

    func testCursorWarnsWhenClickWouldOverwriteTimestamp() throws {
        let r = try region(CGRect(x: 40, y: 40, width: 50, height: 30))
        let marker = Marker(label: "A", pageIndex: 0, normalizedX: r.normalizedX, normalizedY: r.normalizedY, size: r.size)
        var canBind = true
        pdfView.markerOverlay.canBindMarkers = { canBind }

        func show(mapped: Bool, active: Bool = false) {
            pdfView.updateMarkers(
                [MarkerDisplayItem(marker: marker, isMapped: mapped, isActive: active, tooltip: "A")],
                draft: nil
            )
        }
        func cursor(_ x: CGFloat, option: Bool) throws -> NSCursor? {
            pdfView.cursor(atWindowPoint: try windowPoint(CGPoint(x: x, y: 55)), optionHeld: option)
        }

        let restamp = MarkerRegionView.restampCursor
        for addMode in [false, true] {
            pdfView.isAddMarkerMode = addMode
            for active in [false, true] {
                show(mapped: true, active: active)
                XCTAssertEqual(try cursor(65, option: true), restamp)
                XCTAssertEqual(try cursor(42, option: true), restamp, "Edges re-stamp on click too")
                XCTAssertNotEqual(try cursor(65, option: false), restamp)
            }
            show(mapped: false)
            XCTAssertEqual(try cursor(65, option: true), .openHand, "Nothing to overwrite")
        }

        show(mapped: true)
        canBind = false
        XCTAssertEqual(try cursor(65, option: true), .openHand, "Click would be blocked")
    }

    func testMouseMoveOverMarkerEdgeSetsResizeCursor() throws {
        pdfView.isAddMarkerMode = true
        let r = try region(CGRect(x: 40, y: 40, width: 50, height: 30))
        let marker = Marker(label: "A", pageIndex: 0, normalizedX: r.normalizedX, normalizedY: r.normalizedY, size: r.size)
        pdfView.updateMarkers(
            [MarkerDisplayItem(marker: marker, isMapped: true, isActive: false, tooltip: "A")],
            draft: nil
        )
        NSCursor.arrow.set()
        pdfView.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved,
            location: try windowPoint(CGPoint(x: 42, y: 55)),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        )))
        XCTAssertEqual(NSCursor.current, MarkerRegionView.resizeCursor(for: .left))
    }

    /// PDFKit shows a pointing hand over images, and each page of a scanned score is one big image.
    func testHandCursorIsOnlyShownOverMarkersInScannedScore() throws {
        pdfView.document = try makeScannedPDF()
        pdfView.layoutSubtreeIfNeeded()

        func cursorAfterMoving(to pagePoint: CGPoint) throws -> NSCursor {
            pdfView.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved,
                location: try windowPoint(pagePoint),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 0,
                pressure: 0
            )))
            return NSCursor.current
        }

        // PDFKit notices images asynchronously, so give a hand time to appear.
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            XCTAssertEqual(try cursorAfterMoving(to: blankPoint), .arrow)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }

        // Markers are only laid out once their page is visible, which the wait above ensures.
        let r = try region(CGRect(x: 40, y: 40, width: 50, height: 30))
        let marker = Marker(label: "A", pageIndex: 0, normalizedX: r.normalizedX, normalizedY: r.normalizedY, size: r.size)
        pdfView.updateMarkers(
            [MarkerDisplayItem(marker: marker, isMapped: true, isActive: false, tooltip: "A")],
            draft: nil
        )
        XCTAssertEqual(try cursorAfterMoving(to: CGPoint(x: 65, y: 55)), .pointingHand)
        XCTAssertEqual(try cursorAfterMoving(to: blankPoint), .arrow, "After leaving the marker")
    }

    func testPDFKitCursorsAreKeptForTextAndLinks() {
        pdfView.setCursorFor([.pageArea, .textArea, .imageArea])
        XCTAssertEqual(NSCursor.current, .iBeam)
        pdfView.setCursorFor([.pageArea, .linkArea, .imageArea])
        XCTAssertEqual(NSCursor.current, .pointingHand)
    }

    private func makeScannedPDF() throws -> PDFDocument {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.setFillColor(.white)
        bitmap.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        let image = try XCTUnwrap(bitmap.makeImage())

        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    func testResizeCannotInvertMarker() {
        let frame = CGRect(x: 10, y: 10, width: 40, height: 30)
        XCTAssertEqual(
            MarkerRegionView.resizedFrame(frame, edges: [.left, .top], dx: 100, dy: -100),
            CGRect(x: 42, y: 10, width: 8, height: 8)
        )
    }

    func testNamingPopoverAppearsBeforeSwiftUIDeliversDraft() throws {
        let controller = PDFViewerController()
        controller.pdfView = pdfView
        var cancelled = false
        // Deliberately no updateMarkers(_:draft:) call first: SwiftUI has not caught up yet.
        controller.presentNamingPopover(
            for: MarkerRegion(pageIndex: 0, normalizedX: 0.5, normalizedY: 0.5, size: NormalizedSize(width: 0.1, height: 0.1)),
            initialLabel: "",
            suggestedLabel: "A",
            sections: [],
            initialSectionID: nil,
            capturedTimestampSummary: nil,
            unmappedReason: "paused",
            onCommit: { _, _ in },
            onCancel: { cancelled = true }
        )
        defer { controller.closePopover() }
        XCTAssertNotNil(pdfView.markerOverlay.currentDraftView())
        XCTAssertFalse(window.childWindows?.isEmpty ?? true, "Naming popover should be attached to the window")
        XCTAssertFalse(cancelled)
    }

    // MARK: - Helpers

    private func firstPage() throws -> PDFPage {
        try XCTUnwrap(pdfView.document?.page(at: 0))
    }

    private func pageRect(_ region: MarkerRegion) throws -> CGRect {
        CoordinateMath.pdfRect(
            centerX: region.normalizedX,
            centerY: region.normalizedY,
            size: region.size,
            in: try firstPage().bounds(for: .cropBox)
        )
    }

    private func region(_ rect: CGRect) throws -> MarkerRegion {
        let n = try XCTUnwrap(CoordinateMath.normalizedRect(from: rect, in: try firstPage().bounds(for: .cropBox)))
        return MarkerRegion(pageIndex: 0, normalizedX: n.x, normalizedY: n.y, size: n.size)
    }

    private func assertEqual(_ actual: CGRect, _ expected: CGRect, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 1, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 1, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 1, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 1, line: line)
    }

    /// Drags a marker in Add Marker mode and returns where it would be saved.
    private func dragMarker(
        _ rect: CGRect,
        from start: CGPoint,
        to end: CGPoint
    ) throws -> (kind: MarkerDragKind, rect: CGRect) {
        pdfView.isAddMarkerMode = true
        let r = try region(rect)
        let marker = Marker(label: "A", pageIndex: 0, normalizedX: r.normalizedX, normalizedY: r.normalizedY, size: r.size)
        pdfView.updateMarkers(
            [MarkerDisplayItem(marker: marker, isMapped: true, isActive: false, tooltip: "A")],
            draft: nil
        )
        var drop: (MarkerDragKind, CGRect)?
        pdfView.markerOverlay.onDropMarker = { _, kind, frame in drop = (kind, frame) }
        try drag(from: start, to: end)
        XCTAssertTrue(placements.isEmpty)
        let (kind, frame) = try XCTUnwrap(drop)
        let resolved = try XCTUnwrap(pdfView.resolveDrop(frame, kind: kind, currentPageIndex: 0))
        return (kind, try pageRect(resolved))
    }

    private func windowPoint(_ pagePoint: CGPoint) throws -> CGPoint {
        pdfView.convert(pdfView.convert(pagePoint, from: try firstPage()), to: nil)
    }

    private func drag(from start: CGPoint, to end: CGPoint, modifiers: NSEvent.ModifierFlags = []) throws {
        try sendMouse(from: windowPoint(start), dragTo: windowPoint(end), modifiers: modifiers)
    }

    private func click(at pagePoint: CGPoint, modifiers: NSEvent.ModifierFlags = []) throws {
        let viewPoint = pdfView.convert(pagePoint, from: try firstPage())
        try click(atWindowPoint: pdfView.convert(viewPoint, to: nil), modifiers: modifiers)
    }

    private func click(atWindowPoint point: NSPoint, modifiers: NSEvent.ModifierFlags = []) throws {
        try sendMouse(from: point, dragTo: nil, modifiers: modifiers)
    }

    private func sendMouse(from point: NSPoint, dragTo end: NSPoint?, modifiers: NSEvent.ModifierFlags) throws {
        func event(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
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
        NSApp.postEvent(try event(.leftMouseDown, at: point), atStart: false)
        if let end {
            let middle = NSPoint(x: (point.x + end.x) / 2, y: (point.y + end.y) / 2)
            NSApp.postEvent(try event(.leftMouseDragged, at: middle), atStart: false)
            NSApp.postEvent(try event(.leftMouseDragged, at: end), atStart: false)
        }
        NSApp.postEvent(try event(.leftMouseUp, at: end ?? point), atStart: false)
        let down = try XCTUnwrap(nextEvent(.leftMouseDown))
        let frameView = try XCTUnwrap(window.contentView?.superview)
        let target = try XCTUnwrap(frameView.hitTest(frameView.convert(point, from: nil)))
        target.mouseDown(with: down)
        while let next = nextEvent([.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                target.mouseUp(with: next)
                break
            }
            target.mouseDragged(with: next)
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
        XCTAssertEqual(placement.normalizedX, expected.0, accuracy: 0.01, line: line)
        XCTAssertEqual(placement.normalizedY, expected.1, accuracy: 0.01, line: line)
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

private final class MenuTarget: NSObject {
    private(set) var fireCount = 0

    @objc func fire() {
        fireCount += 1
    }
}
