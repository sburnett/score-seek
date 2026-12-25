import AppKit
import SwiftUI
import XCTest
@testable import ScoreSeek

@MainActor
final class PanelDividerTests: XCTestCase {
    private let limits = PanelWidthLimits(minimum: 200, standard: 270, maximum: 500)

    func testWidthStaysWithinPanelLimits() {
        XCTAssertEqual(limits.width(for: 350, available: 1000), 350)
        XCTAssertEqual(limits.width(for: 50, available: 1000), 200)
        XCTAssertEqual(limits.width(for: 900, available: 1000), 500)
    }

    func testWidthLeavesSpaceForScore() {
        XCTAssertEqual(limits.width(for: 450, available: 300), 300)
        XCTAssertEqual(limits.width(for: 450, available: 100), 200, "Panel never gets narrower than its minimum")
    }

    func testStandardWidthsFitSmallestWindow() {
        let standard = PanelWidths(
            sidebar: PanelWidthLimits.sidebar.standard,
            drawer: PanelWidthLimits.drawer.standard
        )
        XCTAssertEqual(standard.fitted(inWindowOfWidth: MainWindowView.minimumWidth), standard)
    }

    func testDrawerShrinksBeforeSidebar() {
        let requested = PanelWidths(sidebar: 400, drawer: 800)
        XCTAssertEqual(requested.fitted(inWindowOfWidth: 1500), requested)
        XCTAssertEqual(requested.fitted(inWindowOfWidth: 1200), PanelWidths(sidebar: 400, drawer: 580))
        XCTAssertEqual(requested.fitted(inWindowOfWidth: 960), PanelWidths(sidebar: 380, drawer: 360))
    }

    func testHiddenPanelTakesNoSpace() {
        XCTAssertEqual(
            PanelWidths(sidebar: nil, drawer: 900).fitted(inWindowOfWidth: 1200),
            PanelWidths(sidebar: nil, drawer: 900)
        )
        XCTAssertEqual(
            PanelWidths(sidebar: 500, drawer: nil).fitted(inWindowOfWidth: 960),
            PanelWidths(sidebar: 500, drawer: nil)
        )
    }

    func testDraggingOnePanelLeavesTheOtherAlone() {
        let shown = PanelWidths(sidebar: 400, drawer: 800).fitted(inWindowOfWidth: 1200)
        for sidebar: CGFloat in [100, 300, 900] {
            let resized = shown.resizingSidebar(to: sidebar, inWindowOfWidth: 1200)
            XCTAssertEqual(resized.drawer, shown.drawer)
            XCTAssertEqual(resized.fitted(inWindowOfWidth: 1200), resized)
        }
        for drawer: CGFloat in [100, 500, 2000] {
            let resized = shown.resizingDrawer(to: drawer, inWindowOfWidth: 1200)
            XCTAssertEqual(resized.sidebar, shown.sidebar)
            XCTAssertEqual(resized.fitted(inWindowOfWidth: 1200), resized)
        }
    }

    func testDraggingRightPanelLeftWidensIt() throws {
        let handle = PanelDividerHandleView(frame: NSRect(x: 0, y: 0, width: 9, height: 100))
        handle.edge = .trailing
        handle.panelWidth = 460
        var requested: CGFloat?
        handle.onResize = { requested = $0 }
        handle.mouseDown(with: try mouseEvent(.leftMouseDown, x: 500))
        handle.mouseDragged(with: try mouseEvent(.leftMouseDragged, x: 440))
        XCTAssertEqual(requested, 520)
    }

    /// Playback can stop if the web view ever leaves the window, even briefly.
    func testWebViewStaysAttachedWhileDrawerResizesAndCollapses() throws {
        let engine = WebPlaybackEngine()
        func drawer(_ width: CGFloat?) -> YouTubeDrawerView {
            YouTubeDrawerView(
                engine: engine, openWidth: width, onAddCurrentTrack: {}, onAddCurrentPlaylist: {}, onClose: {}
            )
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSHostingView(rootView: drawer(460))
        window.contentView = content
        window.orderFront(nil)
        settle(content)
        let container = try XCTUnwrap(engine.webView.superview)

        var detachments = 0
        let observation = engine.webView.observe(\.window) { view, _ in
            if view.window == nil { detachments += 1 }
        }
        defer { observation.invalidate() }
        for width: CGFloat? in [360, 700, nil, 700] {
            content.rootView = drawer(width)
            settle(content)
            XCTAssertEqual(engine.webView.frame.width, width ?? 1, accuracy: 1)
            XCTAssertTrue(engine.webView.superview === container)
            XCTAssertTrue(engine.webView.window === window)
        }
        XCTAssertEqual(detachments, 0)
    }

    func testDragIsMeasuredFromWhereItStarted() throws {
        let handle = PanelDividerHandleView(frame: NSRect(x: 0, y: 0, width: 9, height: 100))
        handle.panelWidth = 270
        var requested: [CGFloat] = []
        handle.onResize = { width in
            requested.append(width)
            // The panel's width follows the drag, which must not be counted twice.
            handle.panelWidth = width
        }

        handle.mouseDown(with: try mouseEvent(.leftMouseDown, x: 272))
        handle.mouseDragged(with: try mouseEvent(.leftMouseDragged, x: 292))
        handle.mouseDragged(with: try mouseEvent(.leftMouseDragged, x: 262))
        handle.mouseUp(with: try mouseEvent(.leftMouseUp, x: 262))
        handle.mouseDragged(with: try mouseEvent(.leftMouseDragged, x: 400))

        XCTAssertEqual(requested, [290, 260])
    }

    func testDoubleClickResets() throws {
        let handle = PanelDividerHandleView(frame: NSRect(x: 0, y: 0, width: 9, height: 100))
        var resets = 0
        handle.onReset = { resets += 1 }

        handle.mouseDown(with: try mouseEvent(.leftMouseDown, x: 5))
        XCTAssertEqual(resets, 0)
        handle.mouseDown(with: try mouseEvent(.leftMouseDown, x: 5, clickCount: 2))
        XCTAssertEqual(resets, 1)
    }

    /// Checks the divider in a real window, where its grab area overlaps the panel and the score.
    func testDraggingBesideScoreResizesPanel() throws {
        let score = ScorePDFView(frame: .zero)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSHostingView(rootView: DividerHarness(score: score))
        window.contentView = content
        window.orderFront(nil)
        settle(content)

        for x: CGFloat in [267, 270, 273] {
            XCTAssertTrue(content.hitTest(NSPoint(x: x, y: 150)) is PanelDividerHandleView, "No handle at x = \(x)")
        }
        XCTAssertFalse(content.hitTest(NSPoint(x: 280, y: 150)) is PanelDividerHandleView)
        XCTAssertEqual(score.convert(score.bounds, to: nil).minX, 271, accuracy: 1)

        window.sendEvent(try mouseEvent(.leftMouseDown, x: 270, window: window))
        window.sendEvent(try mouseEvent(.leftMouseDragged, x: 320, window: window))
        settle(content)
        window.sendEvent(try mouseEvent(.leftMouseDragged, x: 350, window: window))
        window.sendEvent(try mouseEvent(.leftMouseUp, x: 350, window: window))
        settle(content)
        XCTAssertEqual(score.convert(score.bounds, to: nil).minX, 351, accuracy: 1)

        // The score also hears about mouse moves over the part of the handle that covers it.
        NSCursor.resizeLeftRight.set()
        score.mouseMoved(with: try mouseEvent(.mouseMoved, x: 353, window: window))
        XCTAssertEqual(NSCursor.current, .resizeLeftRight)
    }

    private func settle(_ view: NSView) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        view.layoutSubtreeIfNeeded()
    }

    private func mouseEvent(_ type: NSEvent.EventType, x: CGFloat, clickCount: Int = 1, window: NSWindow? = nil) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: x, y: 50),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1
        ))
    }
}

private struct DividerHarness: View {
    let score: ScorePDFView
    @State private var width: CGFloat = 270

    var body: some View {
        HStack(spacing: 0) {
            Color.white.frame(width: width)
            PanelDivider(
                label: "Panel Width",
                edge: .leading,
                width: width,
                onResize: { width = $0 },
                onReset: { width = 270 }
            )
            ScoreHost(score: score)
        }
    }
}

private struct ScoreHost: NSViewRepresentable {
    let score: ScorePDFView

    func makeNSView(context: Context) -> ScorePDFView { score }
    func updateNSView(_ view: ScorePDFView, context: Context) {}
}
