import AppKit
import SwiftUI

/// Width limits for a side panel that can be resized by dragging its inner edge.
struct PanelWidthLimits {
    let minimum: CGFloat
    let standard: CGFloat
    let maximum: CGFloat

    static let sidebar = PanelWidthLimits(minimum: 220, standard: 270, maximum: 500)
    static let drawer = PanelWidthLimits(minimum: 360, standard: 460, maximum: 1000)

    /// Width always left for the score. Small enough that both panels fit at their standard widths in the
    /// smallest window.
    static let minimumScoreWidth: CGFloat = 220

    /// The width to show the panel at, given the one asked for and the space it may take up. The panel's own
    /// minimum wins if there isn't enough space for it.
    func width(for requested: CGFloat, available: CGFloat) -> CGFloat {
        max(minimum, min(requested, maximum, available))
    }
}

/// The widths both side panels are shown at. A hidden panel has no width.
struct PanelWidths: Equatable {
    var sidebar: CGFloat?
    var drawer: CGFloat?

    /// Fits the requested widths into the window. If there isn't enough space, the drawer shrinks first, since
    /// web pages adapt to their width, and then the sidebar.
    func fitted(inWindowOfWidth windowWidth: CGFloat) -> PanelWidths {
        let space = windowWidth - PanelWidthLimits.minimumScoreWidth
        let widestSidebar = sidebar.map { PanelWidthLimits.sidebar.width(for: $0, available: .infinity) }
        let drawer = drawer.map { PanelWidthLimits.drawer.width(for: $0, available: space - (widestSidebar ?? 0)) }
        let sidebar = sidebar.map { PanelWidthLimits.sidebar.width(for: $0, available: space - (drawer ?? 0)) }
        return PanelWidths(sidebar: sidebar, drawer: drawer)
    }

    /// These shown widths after dragging the sidebar's edge. The drawer keeps its width.
    func resizingSidebar(to width: CGFloat, inWindowOfWidth windowWidth: CGFloat) -> PanelWidths {
        let available = windowWidth - PanelWidthLimits.minimumScoreWidth - (drawer ?? 0)
        return PanelWidths(sidebar: PanelWidthLimits.sidebar.width(for: width, available: available), drawer: drawer)
    }

    /// These shown widths after dragging the drawer's edge. The sidebar keeps its width.
    func resizingDrawer(to width: CGFloat, inWindowOfWidth windowWidth: CGFloat) -> PanelWidths {
        let available = windowWidth - PanelWidthLimits.minimumScoreWidth - (sidebar ?? 0)
        return PanelWidths(sidebar: sidebar, drawer: PanelWidthLimits.drawer.width(for: width, available: available))
    }
}

/// A divider between a side panel and the score that resizes the panel when dragged, and resets it when
/// double-clicked.
struct PanelDivider: View {
    let label: String
    /// The side of the window the panel is on.
    let edge: HorizontalEdge
    /// The panel's width as currently shown.
    let width: CGFloat
    /// Called with the width a drag asks for, before any limits are applied.
    let onResize: (CGFloat) -> Void
    let onReset: () -> Void

    var body: some View {
        Divider()
            .overlay {
                // Wider than the line, so that it's easy to grab.
                PanelDividerHandle(label: label, edge: edge, width: width, onResize: onResize, onReset: onReset)
                    .frame(width: 9)
            }
            .zIndex(1)
    }
}

private struct PanelDividerHandle: NSViewRepresentable {
    let label: String
    let edge: HorizontalEdge
    let width: CGFloat
    let onResize: (CGFloat) -> Void
    let onReset: () -> Void

    func makeNSView(context: Context) -> PanelDividerHandleView {
        PanelDividerHandleView()
    }

    func updateNSView(_ view: PanelDividerHandleView, context: Context) {
        view.edge = edge
        view.panelWidth = width
        view.onResize = onResize
        view.onReset = onReset
        view.setAccessibilityLabel(label)
    }
}

/// Handles the mouse in AppKit, because the score beneath sets its own cursors and would override SwiftUI's.
final class PanelDividerHandleView: NSView {
    var edge: HorizontalEdge = .leading
    var panelWidth: CGFloat = 0
    var onResize: ((CGFloat) -> Void)?
    var onReset: (() -> Void)?

    private var dragStart: (mouseX: CGFloat, panelWidth: CGFloat)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.cursorUpdate, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    /// Lets a drag start while the window is in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.resizeLeftRight.set()
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.resizeLeftRight.set()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            dragStart = nil
            onReset?()
        } else {
            dragStart = (event.locationInWindow.x, panelWidth)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        NSCursor.resizeLeftRight.set()
        // Measured in the window, since this view moves along with the panel's edge.
        let distance = event.locationInWindow.x - dragStart.mouseX
        onResize?(dragStart.panelWidth + (edge == .leading ? distance : -distance))
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
    }
}
