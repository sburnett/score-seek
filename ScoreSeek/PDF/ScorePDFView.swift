import AppKit
import PDFKit
import SwiftUI

final class ScorePDFView: PDFView {
    static let minZoomFactor: CGFloat = 0.25
    static let maxZoomFactor: CGFloat = 4.0

    let markerOverlay = MarkerOverlayView(frame: .zero)

    var isAddMarkerMode: Bool = false {
        didSet {
            if oldValue != isAddMarkerMode {
                repositionOverlay()
                refreshCursor()
            }
        }
    }

    /// Whether newly drawn rectangles become rehearsal markers.
    var isRehearsalMode: Bool = false {
        didSet {
            if oldValue != isRehearsalMode { repositionOverlay() }
        }
    }

    /// Called on mouse-down, so the audio time can be captured before the user spends time drawing.
    /// The returned closure is called with the finished region on mouse-up.
    var onBeginPlacement: (() -> (MarkerRegion) -> Void)?

    private var currentItems: [MarkerDisplayItem] = []
    private var currentDraft: MarkerRegion?
    /// The rectangle being drawn. Kept apart from `currentDraft`, which SwiftUI resets during playback.
    private var regionBeingDrawn: MarkerRegion?
    private var overlayObservers: [NSObjectProtocol] = []
    private weak var observedScrollClipView: NSClipView?
    private var activePopover: NSPopover?
    private var popoverDelegate: PopoverCloseDelegate?
    private var cursorTrackingArea: NSTrackingArea?
    private var modifierMonitor: Any?
    private var isShowingOwnCursor = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureDefaults()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDefaults()
    }

    deinit {
        if let modifierMonitor { NSEvent.removeMonitor(modifierMonitor) }
        removeOverlayObservers()
    }

    private func configureDefaults() {
        displayMode = .singlePageContinuous
        autoScales = false
        displaysPageBreaks = true
        pageBreakMargins = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        minScaleFactor = Self.minZoomFactor
        maxScaleFactor = Self.maxZoomFactor
        backgroundColor = NSColor.controlBackgroundColor
        postsFrameChangedNotifications = true
        clipsToBounds = true

        installOverlayObservers()
        pageOverlayViewProvider = self
    }

    override func layout() {
        super.layout()
        observeScrollViewIfNeeded()
        repositionOverlay()
    }

    // MARK: - Cursor

    // PDFKit picks a cursor on every mouse move, which overrides cursor rects set by the markers.
    // Every path that could change the cursor therefore goes through `applyCursor`.

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let modifierMonitor { NSEvent.removeMonitor(modifierMonitor) }
        modifierMonitor = nil
        guard let window else { return }
        // Otherwise the marker search field gets focus at launch and swallows single-key shortcuts.
        window.initialFirstResponder = self
        // Pressing Option changes what a drag does, even when the mouse is still.
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.refreshCursor(optionHeld: event.modifierFlags.contains(.option))
            return event
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    /// Whether the point is on a panel divider, whose grab area covers the edge of the score. Tracking areas
    /// ignore that, so without this check the score would override the divider's cursor.
    private func isOverPanelDivider(_ windowPoint: CGPoint) -> Bool {
        guard let frameView = window?.contentView?.superview else { return false }
        return frameView.hitTest(frameView.convert(windowPoint, from: nil)) is PanelDividerHandleView
    }

    override func mouseMoved(with event: NSEvent) {
        if isOverPanelDivider(event.locationInWindow) {
            isShowingOwnCursor = false
            return
        }
        super.mouseMoved(with: event)
        applyCursor(atWindowPoint: event.locationInWindow, optionHeld: event.modifierFlags.contains(.option))
    }

    override func cursorUpdate(with event: NSEvent) {
        if isOverPanelDivider(event.locationInWindow) {
            isShowingOwnCursor = false
            return
        }
        super.cursorUpdate(with: event)
        applyCursor(atWindowPoint: event.locationInWindow, optionHeld: event.modifierFlags.contains(.option))
    }

    override func setCursorFor(_ area: PDFAreaOfInterest) {
        if let window,
           let cursor = cursor(
               atWindowPoint: window.mouseLocationOutsideOfEventStream,
               optionHeld: NSEvent.modifierFlags.contains(.option)
           ) {
            cursor.set()
            isShowingOwnCursor = true
        } else {
            setPDFKitCursor(for: area)
        }
    }

    /// PDFKit shows a pointing hand over images, which would cover every page of a scanned score.
    /// Ignore them, so that a hand means something is clickable.
    private func setPDFKitCursor(for area: PDFAreaOfInterest) {
        super.setCursorFor(area.subtracting(.imageArea))
    }

    /// The cursor for markers and drawing, or `nil` where PDFKit should choose.
    func cursor(atWindowPoint windowPoint: CGPoint, optionHeld: Bool) -> NSCursor? {
        // Ignore the mouse while it is over something covering the PDF.
        guard let frameView = window?.contentView?.superview,
              let hit = frameView.hitTest(frameView.convert(windowPoint, from: nil)),
              hit.isDescendant(of: self)
        else { return nil }

        if let marker = markerOverlay.markerView(at: markerOverlay.convert(windowPoint, from: nil)) {
            return marker.cursor(at: marker.convert(windowPoint, from: nil), optionHeld: optionHeld)
        }
        let canDraw = isAddMarkerMode || optionHeld
        return canDraw && page(for: convert(windowPoint, from: nil), nearest: false) != nil ? .crosshair : nil
    }

    private func applyCursor(atWindowPoint windowPoint: CGPoint, optionHeld: Bool) {
        if let cursor = cursor(atWindowPoint: windowPoint, optionHeld: optionHeld) {
            cursor.set()
            isShowingOwnCursor = true
        } else if isShowingOwnCursor {
            isShowingOwnCursor = false
            setPDFKitCursor(for: areaOfInterest(for: convert(windowPoint, from: nil)))
        }
    }

    private func refreshCursor(optionHeld: Bool = NSEvent.modifierFlags.contains(.option)) {
        // A held button means a drag is under way, which sets its own cursor.
        guard let window, window.isKeyWindow, NSEvent.pressedMouseButtons == 0 else { return }
        let point = window.mouseLocationOutsideOfEventStream
        guard bounds.contains(convert(point, from: nil)) else { return }
        applyCursor(atWindowPoint: point, optionHeld: optionHeld)
    }

    // MARK: - Context Menu

    /// PDFKit's context menu can switch to other display modes, but the score is always one continuous column.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        let displayModeActions: Set<String> = [
            "_setSinglePage:", "_setSinglePageScrolling:", "_setDoublePage:", "_setDoublePageScrolling:"
        ]
        for item in menu.items {
            if let action = item.action, displayModeActions.contains(NSStringFromSelector(action)) {
                menu.removeItem(item)
            }
        }
        // Removing the whole group leaves two separators in a row.
        for (previous, item) in zip(menu.items, menu.items.dropFirst())
        where previous.isSeparatorItem && item.isSeparatorItem {
            menu.removeItem(item)
        }
        return menu
    }

    // MARK: - Keyboard

    /// PDFKit uses keys such as Space and the arrows for scrolling, so offer them to the menu shortcuts first.
    override func keyDown(with event: NSEvent) {
        if NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return }
        super.keyDown(with: event)
    }

    // MARK: - Placement

    override func mouseDown(with event: NSEvent) {
        let wantsPlacement = isAddMarkerMode || event.modifierFlags.contains(.option)
        let viewPoint = convert(event.locationInWindow, from: nil)
        if wantsPlacement,
           let document,
           let page = self.page(for: viewPoint, nearest: false) {
            let pageIndex = document.index(for: page)
            if pageIndex != NSNotFound {
                trackPlacement(from: event, on: page, pageIndex: pageIndex)
                return
            }
        }
        super.mouseDown(with: event)
    }

    /// Follows the mouse until it is released. Runs its own event loop because PDFKit's subviews
    /// can otherwise take the drag events for text selection.
    private func trackPlacement(from event: NSEvent, on page: PDFPage, pageIndex: Int) {
        guard let window else { return }
        let finish = onBeginPlacement?()
        let startInWindow = event.locationInWindow
        let startOnPage = convert(convert(startInWindow, from: nil), to: page)
        var isDrawing = false
        var region = clickRegion(at: startOnPage, on: page, pageIndex: pageIndex)

        defer {
            regionBeingDrawn = nil
            repositionOverlay()
        }

        while let next = window.nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            let location = next.locationInWindow
            if hypot(location.x - startInWindow.x, location.y - startInWindow.y) > 4 {
                isDrawing = true
            }
            if isDrawing {
                region = drawnRegion(
                    from: startOnPage,
                    to: convert(convert(location, from: nil), to: page),
                    on: page,
                    pageIndex: pageIndex
                )
                regionBeingDrawn = region
                repositionOverlay()
            }
            if next.type == .leftMouseUp { break }
        }

        if let region {
            finish?(region)
        }
    }

    private func clickRegion(at point: CGPoint, on page: PDFPage, pageIndex: Int) -> MarkerRegion? {
        let rect = CoordinateMath.rect(centeredAt: point, size: CoordinateMath.defaultMarkerSize)
        return region(from: CoordinateMath.shifted(rect, inside: page.bounds(for: .cropBox)), on: page, pageIndex: pageIndex)
    }

    private func drawnRegion(from start: CGPoint, to end: CGPoint, on page: PDFPage, pageIndex: Int) -> MarkerRegion? {
        let cropBox = page.bounds(for: .cropBox)
        let drawn = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
        let visible = drawn.intersection(cropBox)
        guard !visible.isNull else { return nil }
        let size = CGSize(
            width: max(visible.width, CoordinateMath.minimumMarkerSide),
            height: max(visible.height, CoordinateMath.minimumMarkerSide)
        )
        let padded = CoordinateMath.rect(centeredAt: CGPoint(x: visible.midX, y: visible.midY), size: size)
        return region(from: CoordinateMath.shifted(padded, inside: cropBox), on: page, pageIndex: pageIndex)
    }

    private func region(from pageRect: CGRect, on page: PDFPage, pageIndex: Int) -> MarkerRegion? {
        CoordinateMath.normalizedRect(from: pageRect, in: page.bounds(for: .cropBox)).map {
            MarkerRegion(pageIndex: pageIndex, normalizedX: $0.x, normalizedY: $0.y, size: $0.size)
        }
    }

    /// Text printed inside `region`, if the PDF has any that would make a sensible label.
    func labelText(in region: MarkerRegion) -> String? {
        guard let page = document?.page(at: region.pageIndex) else { return nil }
        let rect = CoordinateMath.pdfRect(
            centerX: region.normalizedX,
            centerY: region.normalizedY,
            size: region.size,
            in: page.bounds(for: .cropBox)
        )
        return ScoreTextLabel.label(from: page.selection(for: rect)?.string)
    }

    // MARK: - Overlay Synchronization

    func updateMarkers(_ items: [MarkerDisplayItem], draft: MarkerRegion?) {
        let itemsChanged = items != currentItems
        currentItems = items
        currentDraft = draft
        repositionOverlay()
        // Stamping a marker changes what the next click would do, even when the mouse is still.
        if itemsChanged { refreshCursor() }
    }

    /// Shows the draft rectangle right away instead of waiting for SwiftUI to pass the draft back
    /// through `updateMarkers`, and returns it for use as a popover anchor.
    func showDraft(_ draft: MarkerRegion) -> NSView? {
        currentDraft = draft
        repositionOverlay()
        return markerOverlay.currentDraftView()
    }

    func repositionOverlay() {
        placeOverlay()
        markerOverlay.repositionMarkers(
            in: self,
            items: currentItems,
            draftPlacement: regionBeingDrawn ?? currentDraft,
            draftAppearance: isRehearsalMode ? .rehearsalDraft : .draft,
            isAddMarkerMode: isAddMarkerMode
        )
    }

    /// Lays the overlay over the visible part of the score. It goes inside the scrolled content, because macOS
    /// only blurs that beneath the toolbar.
    private func placeOverlay() {
        guard let clipView = findEnclosingScrollView(in: self)?.contentView,
              let documentView = clipView.documentView
        else { return }
        // PDFKit adds page views as they are needed, and replaces the document view with the document.
        if documentView.subviews.last !== markerOverlay {
            documentView.addSubview(markerOverlay, positioned: .above, relativeTo: nil)
        }
        markerOverlay.frame = documentView.convert(clipView.bounds, from: clipView)
        // PDFKit zooms by scaling the document view. Undo that inside the overlay, so that borders and
        // resize zones have the same thickness at every zoom.
        markerOverlay.bounds = CGRect(origin: .zero, size: convert(clipView.bounds, from: clipView).size)
    }

    /// Converts a dragged marker's overlay frame to a page region. A moved marker lands on whichever page
    /// is nearest its center and keeps its size; a resized one stays on its page and is cropped to it.
    func resolveDrop(_ overlayFrame: CGRect, kind: MarkerDragKind, currentPageIndex: Int) -> MarkerRegion? {
        guard let document else { return nil }
        let viewRect = convert(overlayFrame, from: markerOverlay)
        let target: PDFPage?
        switch kind {
        case .move:
            target = page(for: CGPoint(x: viewRect.midX, y: viewRect.midY), nearest: true)
        case .resize:
            target = document.page(at: currentPageIndex)
        }
        guard let target else { return nil }
        let pageIndex = document.index(for: target)
        guard pageIndex != NSNotFound else { return nil }

        var pageRect = convert(viewRect, to: target)
        if kind == .move {
            pageRect = CoordinateMath.shifted(pageRect, inside: target.bounds(for: .cropBox))
        }
        return region(from: pageRect, on: target, pageIndex: pageIndex)
    }

    /// Scrolls, if needed, to show `marker` and the music after it, up to `next` if there is room.
    /// Returns whether it scrolled.
    @discardableResult
    func followMarker(_ marker: Marker, next: Marker?) -> Bool {
        guard let viewport = visibleScrollArea,
              let current = scrollRect(of: marker, in: viewport)
        else { return false }

        var nextRect: CGRect?
        if let next,
           let rect = scrollRect(of: next, in: viewport),
           FollowScroll.isAhead(
               next: rect, nextPage: next.pageIndex, current: current, currentPage: marker.pageIndex
           ) {
            nextRect = rect
        }

        guard let offset = FollowScroll.offset(current: current, next: nextRect, viewport: viewport.size)
        else { return false }
        scroll(by: offset)
        return true
    }

    /// Scrolls `marker` to near the top of the view.
    func navigateToMarker(_ marker: some PositionedMarker, pulse: Bool = true) {
        guard let viewport = visibleScrollArea,
              let rect = scrollRect(of: marker, in: viewport)
        else { return }
        scroll(by: FollowScroll.anchorOffset(for: rect, viewport: viewport.size))

        if pulse {
            DispatchQueue.main.async { [weak self] in
                self?.repositionOverlay()
                self?.markerOverlay.pulseMarker(id: marker.id)
            }
        }
    }

    private func page(of marker: some PositionedMarker) -> PDFPage? {
        guard let document, marker.pageIndex >= 0, marker.pageIndex < document.pageCount else { return nil }
        return document.page(at: marker.pageIndex)
    }

    /// The part of the clip view not covered by the toolbar, in the clip view's coordinates.
    private var visibleScrollArea: CGRect? {
        guard let clipView = findEnclosingScrollView(in: self)?.contentView else { return nil }
        let insets = clipView.contentInsets
        let bounds = clipView.bounds
        let area = CGRect(
            x: bounds.minX + insets.left,
            y: bounds.minY + (clipView.isFlipped ? insets.top : insets.bottom),
            width: bounds.width - insets.left - insets.right,
            height: bounds.height - insets.top - insets.bottom
        )
        return area.width > 0 && area.height > 0 ? area : nil
    }

    /// The marker's rect relative to the top-left corner of `area`, with y increasing downwards.
    private func scrollRect(of marker: some PositionedMarker, in area: CGRect) -> CGRect? {
        guard let page = page(of: marker),
              let clipView = findEnclosingScrollView(in: self)?.contentView
        else { return nil }
        let viewRect = convert(CoordinateMath.pdfRect(for: marker, on: page), from: page)
        let rect = clipView.convert(viewRect, from: self)
        return CGRect(
            x: rect.minX - area.minX,
            y: clipView.isFlipped ? rect.minY - area.minY : area.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private func scroll(by offset: CGVector) {
        guard let scrollView = findEnclosingScrollView(in: self) else { return }
        let clipView = scrollView.contentView
        let target = clipView.bounds.offsetBy(dx: offset.dx, dy: clipView.isFlipped ? offset.dy : -offset.dy)
        clipView.scroll(to: clipView.constrainBoundsRect(target).origin)
        scrollView.reflectScrolledClipView(clipView)
        repositionOverlay()
    }

    // MARK: - Popover Presentation

    func showPopover<Content: View>(
        @ViewBuilder content: () -> Content,
        relativeTo anchorView: NSView,
        behavior: NSPopover.Behavior = .transient,
        onClose: (() -> Void)? = nil
    ) {
        closeActivePopover()

        let popover = NSPopover()
        popover.behavior = behavior
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: content())

        let delegate = PopoverCloseDelegate { [weak self] in
            self?.activePopover = nil
            self?.popoverDelegate = nil
            onClose?()
        }
        popover.delegate = delegate

        activePopover = popover
        popoverDelegate = delegate
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY)
    }

    func closeActivePopover() {
        popoverDelegate = nil
        activePopover?.performClose(nil)
        activePopover = nil
    }

    // MARK: - Display & Zoom

    func applyZoomFactor(_ factor: Double) {
        autoScales = false
        let clamped = min(max(CGFloat(factor), Self.minZoomFactor), Self.maxZoomFactor)
        if abs(scaleFactor - clamped) > 0.005 {
            scaleFactor = clamped
        }
        repositionOverlay()
    }

    func stepZoom(multiplier: CGFloat) -> Double {
        autoScales = false
        let next = min(max(scaleFactor * multiplier, Self.minZoomFactor), Self.maxZoomFactor)
        scaleFactor = next
        repositionOverlay()
        return Double(next)
    }

    @discardableResult
    func fitWidth() -> Double {
        guard let page = currentPage ?? document?.page(at: 0) else {
            return Double(scaleFactor)
        }
        let pageBounds = page.bounds(for: .cropBox)
        let availableWidth = max(bounds.width - 36, 100)
        guard pageBounds.width > 0 else { return Double(scaleFactor) }

        autoScales = false
        let fitted = min(max(availableWidth / pageBounds.width, Self.minZoomFactor), Self.maxZoomFactor)
        scaleFactor = fitted
        repositionOverlay()
        return Double(fitted)
    }

    func goToPage(index: Int) {
        guard let document, document.pageCount > 0 else { return }
        let clamped = min(max(index, 0), document.pageCount - 1)
        if let page = document.page(at: clamped) {
            go(to: page)
            alignTop(of: page)
        }
        repositionOverlay()
    }

    /// Scrolls the top of `page` to just below the toolbar. `go(to:)` misjudges the toolbar's height unless
    /// the zoom is exactly 100%.
    private func alignTop(of page: PDFPage) {
        guard let viewport = visibleScrollArea,
              let clipView = findEnclosingScrollView(in: self)?.contentView
        else { return }
        let rect = clipView.convert(convert(page.bounds(for: .cropBox), from: page), from: self)
        let distance = clipView.isFlipped ? rect.minY - viewport.minY : viewport.maxY - rect.maxY
        scroll(by: CGVector(dx: 0, dy: distance))
    }

    var currentPageIndex: Int {
        guard let document, let page = currentPage else { return 0 }
        let idx = document.index(for: page)
        return idx == NSNotFound ? 0 : idx
    }

    // MARK: - Private Scroll & View Observation

    private func installOverlayObservers() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            .PDFViewScaleChanged,
            .PDFViewPageChanged,
            .PDFViewVisiblePagesChanged,
            NSView.frameDidChangeNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.repositionOverlay()
                }
            }
            overlayObservers.append(token)
        }
        observeScrollViewIfNeeded()
    }

    private func observeScrollViewIfNeeded() {
        guard let scrollView = findEnclosingScrollView(in: self) else { return }
        let clipView = scrollView.contentView
        guard observedScrollClipView !== clipView else { return }

        clipView.postsBoundsChangedNotifications = true
        observedScrollClipView = clipView

        let token = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionOverlay()
            }
        }
        overlayObservers.append(token)
    }

    private func findEnclosingScrollView(in view: NSView) -> NSScrollView? {
        for subview in view.subviews {
            if let sv = subview as? NSScrollView {
                return sv
            }
            if let found = findEnclosingScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    private func removeOverlayObservers() {
        let center = NotificationCenter.default
        for token in overlayObservers {
            center.removeObserver(token)
        }
        overlayObservers.removeAll()
    }
}

extension ScorePDFView: PDFPageOverlayViewProvider {
    /// PDFKit calls this whenever it adds a page's view, often long after the last scroll or layout and without
    /// any notification. The new view covers the markers until the overlay is moved back to the front.
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        Task { @MainActor [weak self] in
            self?.repositionOverlay()
        }
        return nil
    }
}

private final class PopoverCloseDelegate: NSObject, NSPopoverDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func popoverDidClose(_ notification: Notification) {
        onClose()
    }
}
