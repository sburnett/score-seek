import AppKit
import PDFKit
import QuartzCore

struct MarkerDisplayItem: Equatable, PositionedMarker {
    let id: UUID
    let label: String
    let pageIndex: Int
    let normalizedX: Double
    let normalizedY: Double
    let storedSize: NormalizedSize?
    let appearance: MarkerAppearance
    let tooltip: String

    init(marker: Marker, isMapped: Bool, isActive: Bool, tooltip: String) {
        self.init(marker, appearance: MarkerAppearance(isMapped: isMapped, isActive: isActive), tooltip: tooltip)
    }

    init(rehearsalMarker marker: RehearsalMarker) {
        let notes = marker.notes ?? ""
        self.init(marker, appearance: .rehearsal, tooltip: notes.isEmpty ? marker.label : "\(marker.label)\n\(notes)")
    }

    private init(_ marker: some PositionedMarker, appearance: MarkerAppearance, tooltip: String) {
        id = marker.id
        label = marker.label
        pageIndex = marker.pageIndex
        normalizedX = marker.normalizedX
        normalizedY = marker.normalizedY
        storedSize = marker.storedSize
        self.appearance = appearance
        self.tooltip = tooltip
    }
}

final class MarkerOverlayView: NSView {
    var onSelectMappedMarker: ((UUID) -> Void)?
    var onBindMarker: ((UUID, NSView) -> Void)?
    /// A plain click on an unmapped marker in Add / Sync Marker mode.
    var onSyncMarker: ((UUID, NSView) -> Void)?
    var onUnmappedHint: ((UUID, NSView) -> Void)?
    /// Whether binding a marker would currently succeed. Asked whenever the cursor is chosen.
    var canBindMarkers: (() -> Bool)?
    /// Reports the marker's final frame in overlay coordinates.
    var onDropMarker: ((UUID, MarkerDragKind, CGRect) -> Void)?
    var onInspectMarker: ((UUID, NSView) -> Void)?
    var onBuildContextMenu: ((UUID, NSView) -> NSMenu?)?

    private var markerViews: [UUID: MarkerRegionView] = [:]
    private var draftView: MarkerRegionView?
    private var draggingMarkerID: UUID?

    override var isFlipped: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureOverlay()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureOverlay()
    }

    private func configureOverlay() {
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // PDFKit adds page views in front. This avoids a flicker before the overlay is moved to the front again.
        layer?.zPosition = 1
    }

    /// Pass through all clicks on empty space so PDFView handles scrolling, text selection,
    /// and Option-click marker placement directly. Never hit-test clipped portions outside bounds.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        let pointInSelf = superview.map { convert(point, from: $0) }
            ?? NSPoint(x: point.x - frame.origin.x, y: point.y - frame.origin.y)
        guard bounds.contains(pointInSelf) else { return nil }
        for subview in subviews.reversed() {
            if let hit = subview.hitTest(pointInSelf) {
                return hit
            }
        }
        return nil
    }

    func repositionMarkers(
        in pdfView: ScorePDFView,
        items: [MarkerDisplayItem],
        draftPlacement: MarkerRegion?,
        draftAppearance: MarkerAppearance,
        isAddMarkerMode: Bool
    ) {
        guard let document = pdfView.document else {
            clearAllMarkers()
            return
        }

        // PDFKit updates `visiblePages` some time after scrolling, without saying when, so use the layout instead.
        var visiblePageMap: [Int: PDFPage] = [:]
        for index in Set(items.map(\.pageIndex) + [draftPlacement?.pageIndex].compactMap { $0 }) {
            guard index >= 0, index < document.pageCount, let page = document.page(at: index) else { continue }
            if pdfView.convert(page.bounds(for: .cropBox), from: page).intersects(pdfView.bounds) {
                visiblePageMap[index] = page
            }
        }

        var visibleIDs = Set<UUID>()

        for item in items {
            guard let page = visiblePageMap[item.pageIndex] else { continue }
            visibleIDs.insert(item.id)

            let markerView: MarkerRegionView
            if let existing = markerViews[item.id] {
                markerView = existing
            } else {
                markerView = MarkerRegionView(markerID: item.id)
                wireMarkerCallbacks(markerView)
                // Rehearsal markers can cover whole passages, so keep the main markers clickable above them.
                addSubview(markerView, positioned: item.appearance.isRehearsal ? .below : .above, relativeTo: nil)
                markerViews[item.id] = markerView
            }

            markerView.configure(
                accessibilityLabel: item.label,
                style: item.appearance,
                isAddMarkerMode: isAddMarkerMode,
                tooltip: item.tooltip
            )

            // Do not fight the user's cursor while actively dragging this marker.
            if draggingMarkerID != item.id {
                let pageRect = CoordinateMath.pdfRect(for: item, on: page)
                markerView.frame = convert(pdfView.convert(pageRect, from: page), from: pdfView)
                markerView.isHidden = !markerView.frame.intersects(bounds)
            } else {
                markerView.isHidden = false
            }
        }

        // Remove markers for markers that are off-screen or deleted.
        for (id, markerView) in markerViews where !visibleIDs.contains(id) {
            if draggingMarkerID == id { continue }
            markerView.removeFromSuperview()
            markerViews.removeValue(forKey: id)
        }

        // Render the draft rectangle while it is being drawn or named.
        if let draft = draftPlacement, let page = visiblePageMap[draft.pageIndex] {
            let markerView = draftView ?? {
                let created = MarkerRegionView(markerID: nil)
                addSubview(created)
                draftView = created
                return created
            }()

            markerView.configure(
                accessibilityLabel: "New marker",
                style: draftAppearance,
                isAddMarkerMode: true,
                tooltip: "New marker"
            )
            let pageRect = CoordinateMath.pdfRect(
                centerX: draft.normalizedX,
                centerY: draft.normalizedY,
                size: draft.size,
                in: page.bounds(for: .cropBox)
            )
            markerView.frame = convert(pdfView.convert(pageRect, from: page), from: pdfView)
            markerView.isHidden = !markerView.frame.intersects(bounds)
        } else if let existingDraft = draftView {
            existingDraft.removeFromSuperview()
            draftView = nil
        }
    }

    func markerView(for markerID: UUID) -> NSView? {
        markerViews[markerID]
    }

    func currentDraftView() -> NSView? {
        draftView
    }

    /// The marker under a point in this view's coordinates, if it is inside the visible area.
    func markerView(at point: CGPoint) -> MarkerRegionView? {
        guard bounds.contains(point) else { return nil }
        return subviews.reversed().lazy
            .compactMap { $0 as? MarkerRegionView }
            .first { !$0.isHidden && $0.frame.contains(point) }
    }

    func pulseMarker(id: UUID) {
        guard let markerView = markerViews[id] else { return }
        markerView.pulse()
    }

    private func clearAllMarkers() {
        for (_, markerView) in markerViews {
            markerView.removeFromSuperview()
        }
        markerViews.removeAll()
        draftView?.removeFromSuperview()
        draftView = nil
    }

    private func wireMarkerCallbacks(_ markerView: MarkerRegionView) {
        markerView.canBind = { [weak self] in self?.canBindMarkers?() ?? false }
        markerView.onLeftClick = { [weak self] id, isMapped, isOptionHeld, isAddMode, view in
            guard let self else { return }
            if (view as? MarkerRegionView)?.isRehearsal == true {
                // There is no time to seek to or stamp.
                self.onInspectMarker?(id, view)
            } else if isOptionHeld {
                self.onBindMarker?(id, view)
            } else if isAddMode && !isMapped {
                self.onSyncMarker?(id, view)
            } else if isMapped {
                self.onSelectMappedMarker?(id)
            } else {
                self.onUnmappedHint?(id, view)
            }
        }
        markerView.onDragBegan = { [weak self] id in
            self?.draggingMarkerID = id
        }
        markerView.onDragEnded = { [weak self] id, kind, frame in
            self?.draggingMarkerID = nil
            self?.onDropMarker?(id, kind, frame)
        }
        markerView.onContextMenuRequested = { [weak self] id, view in
            self?.onBuildContextMenu?(id, view)
        }
        markerView.onDoubleClick = { [weak self] id, view in
            self?.onInspectMarker?(id, view)
        }
    }
}

// MARK: - MarkerRegionView

enum MarkerDragKind {
    case move
    case resize
}

/// The sides of a marker that follow the cursor during a resize.
struct MarkerEdges: OptionSet {
    let rawValue: Int
    static let left = MarkerEdges(rawValue: 1)
    static let right = MarkerEdges(rawValue: 2)
    static let bottom = MarkerEdges(rawValue: 4)
    static let top = MarkerEdges(rawValue: 8)
}

/// Translucent rectangle drawn over the score. It has no text, so whatever is printed underneath stays readable.
final class MarkerRegionView: NSView {
    let markerID: UUID?

    var onLeftClick: ((UUID, Bool, Bool, Bool, NSView) -> Void)?
    var onDoubleClick: ((UUID, NSView) -> Void)?
    var onDragBegan: ((UUID) -> Void)?
    var onDragEnded: ((UUID, MarkerDragKind, CGRect) -> Void)?
    var onContextMenuRequested: ((UUID, NSView) -> NSMenu?)?
    var canBind: (() -> Bool)?

    private var style: MarkerAppearance = .mapped
    var isRehearsal: Bool { style.isRehearsal }
    private var isMapped: Bool { style == .mapped || style == .active }
    private var isAddMarkerMode: Bool = false

    private var mouseDownPointInSuperview: CGPoint?
    private var initialFrame: CGRect = .zero
    private var resizeEdges: MarkerEdges = []
    private var dragAllowedForEvent: Bool = false
    private var isDragging: Bool = false
    private var optionHeldOnDown: Bool = false

    init(markerID: UUID?) {
        self.markerID = markerID
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 22))
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        self.markerID = nil
        super.init(coder: coder)
        wantsLayer = true
    }

    func configure(
        accessibilityLabel: String,
        style: MarkerAppearance,
        isAddMarkerMode: Bool,
        tooltip: String
    ) {
        if self.style != style {
            self.style = style
            needsDisplay = true
        }
        self.isAddMarkerMode = isAddMarkerMode
        if toolTip != tooltip {
            toolTip = tooltip
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityLabel)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    func pulse() {
        guard let layer else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = [1.0, 1.32, 0.96, 1.12, 1.0]
        anim.keyTimes = [0.0, 0.28, 0.55, 0.78, 1.0]
        anim.duration = 0.5
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        // Anchor around center for clean visual scaling.
        let oldAnchor = layer.anchorPoint
        let center = CGPoint(x: frame.midX, y: frame.midY)
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = center
        layer.add(anim, forKey: "scoreSeekPulse")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, let layer = self.layer else { return }
            let currentCenter = CGPoint(x: self.frame.midX, y: self.frame.midY)
            layer.anchorPoint = oldAnchor
            layer.position = CGPoint(
                x: currentCenter.x - self.bounds.width * (0.5 - oldAnchor.x),
                y: currentCenter.y - self.bounds.height * (0.5 - oldAnchor.y)
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Pages are white even in dark mode, so these colors don't follow the window's appearance.
        let lineWidth = style.lineWidth
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let radius = min(MarkerAppearance.cornerRadius, rect.width / 4, rect.height / 4)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        style.fillColor.setFill()
        path.fill()

        if style.hasSideBar {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            style.borderColor.setFill()
            let barWidth = min(MarkerAppearance.sideBarWidth, rect.width / 4)
            NSRect(x: rect.minX, y: rect.minY, width: barWidth, height: rect.height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        style.borderColor.setStroke()
        path.lineWidth = lineWidth
        if style.isDashed {
            let pattern = MarkerAppearance.dashPattern
            path.setLineDash(pattern, count: pattern.count, phase: 0)
        }
        path.stroke()
    }

    // MARK: - Resizing

    /// Thickness of the resize zone along each side. The middle half always stays available for moving.
    private var resizeMargin: CGSize {
        CGSize(width: min(6, bounds.width / 4), height: min(6, bounds.height / 4))
    }

    func resizeEdges(at point: CGPoint) -> MarkerEdges {
        let margin = resizeMargin
        var edges: MarkerEdges = []
        if point.x < bounds.minX + margin.width { edges.insert(.left) }
        if point.x > bounds.maxX - margin.width { edges.insert(.right) }
        if point.y < bounds.minY + margin.height { edges.insert(.bottom) }
        if point.y > bounds.maxY - margin.height { edges.insert(.top) }
        return edges
    }

    static func resizedFrame(_ frame: CGRect, edges: MarkerEdges, dx: CGFloat, dy: CGFloat) -> CGRect {
        let minWidth = min(8, frame.width)
        let minHeight = min(8, frame.height)
        var (minX, maxX, minY, maxY) = (frame.minX, frame.maxX, frame.minY, frame.maxY)
        if edges.contains(.left) { minX = min(minX + dx, maxX - minWidth) }
        if edges.contains(.right) { maxX = max(maxX + dx, minX + minWidth) }
        if edges.contains(.bottom) { minY = min(minY + dy, maxY - minHeight) }
        if edges.contains(.top) { maxY = max(maxY + dy, minY + minHeight) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Mouse & Context Menu Handling

    /// The cursor for what a drag or click starting at `point` would do. Overwriting a timestamp takes
    /// priority over moving and resizing, because a click anywhere on the marker does it.
    func cursor(at point: CGPoint, optionHeld: Bool) -> NSCursor {
        if style.isDraft { return .arrow }
        if optionHeld, isMapped, canBind?() == true { return Self.restampCursor }
        guard isAddMarkerMode || optionHeld else { return .pointingHand }
        return Self.resizeCursor(for: resizeEdges(at: point)) ?? .openHand
    }

    /// An arrow with a clock badge, shown when a click would overwrite the marker's timestamp.
    static let restampCursor: NSCursor = {
        let arrow = NSCursor.arrow
        let arrowSize = arrow.image.size
        let hotSpot = arrow.hotSpot
        let badgeSize: CGFloat = 18
        // Flipped coordinates, like the hot spot: the badge sits below and to the right of the arrow's tip.
        let badge = NSRect(x: hotSpot.x + 10, y: hotSpot.y + 12, width: badgeSize, height: badgeSize)
        let size = NSSize(width: max(arrowSize.width, badge.maxX + 1), height: max(arrowSize.height, badge.maxY + 1))
        let symbol = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "Overwrite timestamp")?
            .withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
            )

        let image = NSImage(size: size, flipped: true) { _ in
            arrow.image.draw(
                in: NSRect(origin: .zero, size: arrowSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
            let circle = NSBezierPath(ovalIn: badge.insetBy(dx: 0.5, dy: 0.5))
            NSColor.white.setFill()
            circle.fill()
            NSColor.black.setStroke()
            circle.stroke()
            if let symbol {
                symbol.draw(
                    in: NSRect(
                        x: badge.midX - symbol.size.width / 2,
                        y: badge.midY - symbol.size.height / 2,
                        width: symbol.size.width,
                        height: symbol.size.height
                    ),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: true,
                    hints: nil
                )
            }
            return true
        }
        return NSCursor(image: image, hotSpot: hotSpot)
    }()

    static func resizeCursor(for edges: MarkerEdges) -> NSCursor? {
        if edges.isEmpty { return nil }
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch edges {
            case [.top, .left]: position = .topLeft
            case [.top, .right]: position = .topRight
            case [.bottom, .left]: position = .bottomLeft
            case [.bottom, .right]: position = .bottomRight
            case .left: position = .left
            case .right: position = .right
            case .top: position = .top
            default: position = .bottom
            }
            return .frameResize(position: position, directions: .all)
        }
        // Diagonal resize cursors aren't available before macOS 15.
        switch edges {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard markerID != nil, let superview else { return }
        optionHeldOnDown = event.modifierFlags.contains(.option)
        dragAllowedForEvent = isAddMarkerMode || optionHeldOnDown
        isDragging = false
        mouseDownPointInSuperview = superview.convert(event.locationInWindow, from: nil)
        initialFrame = frame
        resizeEdges = resizeEdges(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let markerID,
              dragAllowedForEvent,
              let superview,
              let startPoint = mouseDownPointInSuperview
        else { return }

        let currentPoint = superview.convert(event.locationInWindow, from: nil)
        let dx = currentPoint.x - startPoint.x
        let dy = currentPoint.y - startPoint.y

        if !isDragging, hypot(dx, dy) > 5.0 {
            isDragging = true
            onDragBegan?(markerID)
        }

        if isDragging {
            (Self.resizeCursor(for: resizeEdges) ?? .closedHand).set()
            frame = resizeEdges.isEmpty
                ? initialFrame.offsetBy(dx: dx, dy: dy)
                : Self.resizedFrame(initialFrame, edges: resizeEdges, dx: dx, dy: dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPointInSuperview = nil
            resizeEdges = []
            dragAllowedForEvent = false
            isDragging = false
            optionHeldOnDown = false
        }

        guard let markerID else { return }

        if isDragging {
            cursor(
                at: convert(event.locationInWindow, from: nil),
                optionHeld: event.modifierFlags.contains(.option)
            ).set()
            onDragEnded?(markerID, resizeEdges.isEmpty ? .move : .resize, frame)
            return
        }

        if event.clickCount == 2 {
            onDoubleClick?(markerID, self)
            return
        }

        onLeftClick?(markerID, isMapped, optionHeldOnDown, isAddMarkerMode, self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let markerID else { return nil }
        return onContextMenuRequested?(markerID, self)
    }
}
