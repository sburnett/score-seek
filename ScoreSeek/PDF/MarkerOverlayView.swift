import AppKit
import PDFKit
import QuartzCore

struct MarkerDisplayItem: Equatable {
    let marker: Marker
    let isMapped: Bool
    let isActive: Bool
    let tooltip: String
}

struct DraftMarkerPlacement: Equatable {
    let pageIndex: Int
    let normalizedX: Double
    let normalizedY: Double
    let placeholderLabel: String
}

final class MarkerOverlayView: NSView {
    var onSelectMappedMarker: ((UUID) -> Void)?
    var onBindMarker: ((UUID, NSView) -> Void)?
    var onUnmappedHint: ((UUID, NSView) -> Void)?
    var onDropMarker: ((UUID, CGPoint) -> Void)?
    var onInspectMarker: ((UUID, NSView) -> Void)?
    var onBuildContextMenu: ((UUID, NSView) -> NSMenu?)?

    private var pillViews: [UUID: MarkerPillView] = [:]
    private var draftPillView: MarkerPillView?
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

    func repositionPills(
        in pdfView: ScorePDFView,
        items: [MarkerDisplayItem],
        draftPlacement: DraftMarkerPlacement?,
        isAddMarkerMode: Bool
    ) {
        guard let document = pdfView.document else {
            clearAllPills()
            return
        }

        let visiblePages = pdfView.visiblePages
        var visiblePageMap: [Int: PDFPage] = [:]
        visiblePageMap.reserveCapacity(visiblePages.count)
        for page in visiblePages {
            let idx = document.index(for: page)
            if idx != NSNotFound {
                visiblePageMap[idx] = page
            }
        }

        let fontSize = min(max(11.5 * sqrt(pdfView.scaleFactor), 10.0), 13.5)
        var visibleIDs = Set<UUID>()

        for item in items {
            guard let page = visiblePageMap[item.marker.pageIndex] else { continue }
            visibleIDs.insert(item.marker.id)

            let pill: MarkerPillView
            if let existing = pillViews[item.marker.id] {
                pill = existing
            } else {
                pill = MarkerPillView(markerID: item.marker.id)
                wirePillCallbacks(pill)
                addSubview(pill)
                pillViews[item.marker.id] = pill
            }

            pill.configure(
                label: item.marker.label,
                style: item.isActive ? .active : (item.isMapped ? .mapped : .unmapped),
                fontSize: fontSize,
                isAddMarkerMode: isAddMarkerMode,
                tooltip: item.tooltip
            )

            // Do not fight the user's cursor while actively dragging this pill.
            if draggingMarkerID != item.marker.id {
                let pdfPt = CoordinateMath.pdfPoint(
                    fromNormalizedX: item.marker.normalizedX,
                    normalizedY: item.marker.normalizedY,
                    on: page
                )
                let viewPt = pdfView.convert(pdfPt, from: page)
                let overlayPt = convert(viewPt, from: pdfView)
                pill.centerAt(overlayPt)
                pill.isHidden = !pill.frame.intersects(bounds)
            } else {
                pill.isHidden = false
            }
        }

        // Remove pills for markers that are off-screen or deleted.
        for (id, pill) in pillViews where !visibleIDs.contains(id) {
            if draggingMarkerID == id { continue }
            pill.removeFromSuperview()
            pillViews.removeValue(forKey: id)
        }

        // Render draft placement pill while naming popover is open.
        if let draft = draftPlacement, let page = visiblePageMap[draft.pageIndex] {
            let pill = draftPillView ?? {
                let created = MarkerPillView(markerID: nil)
                addSubview(created)
                draftPillView = created
                return created
            }()

            pill.configure(
                label: draft.placeholderLabel,
                style: .draft,
                fontSize: fontSize,
                isAddMarkerMode: true,
                tooltip: "New marker"
            )
            let pdfPt = CoordinateMath.pdfPoint(
                fromNormalizedX: draft.normalizedX,
                normalizedY: draft.normalizedY,
                on: page
            )
            let viewPt = pdfView.convert(pdfPt, from: page)
            let overlayPt = convert(viewPt, from: pdfView)
            pill.centerAt(overlayPt)
            pill.isHidden = !pill.frame.intersects(bounds)
        } else if let existingDraft = draftPillView {
            existingDraft.removeFromSuperview()
            draftPillView = nil
        }
    }

    func pillView(for markerID: UUID) -> NSView? {
        pillViews[markerID]
    }

    func currentDraftPillView() -> NSView? {
        draftPillView
    }

    func pulseMarker(id: UUID) {
        guard let pill = pillViews[id] else { return }
        pill.pulse()
    }

    private func clearAllPills() {
        for (_, pill) in pillViews {
            pill.removeFromSuperview()
        }
        pillViews.removeAll()
        draftPillView?.removeFromSuperview()
        draftPillView = nil
    }

    private func wirePillCallbacks(_ pill: MarkerPillView) {
        pill.onLeftClick = { [weak self] id, isMapped, isOptionHeld, isAddMode, view in
            guard let self else { return }
            if isOptionHeld && !isMapped {
                self.onBindMarker?(id, view)
            } else if isOptionHeld && isMapped {
                self.onBindMarker?(id, view)
            } else if isAddMode && !isMapped {
                self.onBindMarker?(id, view)
            } else if isMapped {
                self.onSelectMappedMarker?(id)
            } else {
                self.onUnmappedHint?(id, view)
            }
        }
        pill.onDragBegan = { [weak self] id in
            self?.draggingMarkerID = id
        }
        pill.onDragEnded = { [weak self] id, centerPoint in
            self?.draggingMarkerID = nil
            self?.onDropMarker?(id, centerPoint)
        }
        pill.onContextMenuRequested = { [weak self] id, view in
            self?.onBuildContextMenu?(id, view)
        }
        pill.onDoubleClick = { [weak self] id, view in
            self?.onInspectMarker?(id, view)
        }
    }
}

// MARK: - MarkerPillView

final class MarkerPillView: NSView {
    enum VisualStyle: Equatable {
        case mapped
        case active
        case unmapped
        case draft
    }

    let markerID: UUID?

    var onLeftClick: ((UUID, Bool, Bool, Bool, NSView) -> Void)?
    var onDoubleClick: ((UUID, NSView) -> Void)?
    var onDragBegan: ((UUID) -> Void)?
    var onDragEnded: ((UUID, CGPoint) -> Void)?
    var onContextMenuRequested: ((UUID, NSView) -> NSMenu?)?

    private var label: String = ""
    private var style: VisualStyle = .mapped
    private var fontSize: CGFloat = 11.5
    private var isAddMarkerMode: Bool = false

    private var mouseDownPointInSuperview: CGPoint?
    private var initialCenterInSuperview: CGPoint?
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
        label: String,
        style: VisualStyle,
        fontSize: CGFloat,
        isAddMarkerMode: Bool,
        tooltip: String
    ) {
        let needsRedraw = self.label != label || self.style != style || abs(self.fontSize - fontSize) > 0.25
        self.label = label
        self.style = style
        self.fontSize = fontSize
        self.isAddMarkerMode = isAddMarkerMode
        self.toolTip = tooltip

        if needsRedraw {
            updateIntrinsicSize()
            needsDisplay = true
        }
    }

    func centerAt(_ point: CGPoint) {
        let newOrigin = CGPoint(
            x: (point.x - bounds.width / 2.0).rounded(),
            y: (point.y - bounds.height / 2.0).rounded()
        )
        if frame.origin != newOrigin {
            frame.origin = newOrigin
        }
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

    private func updateIntrinsicSize() {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: style == .active ? .bold : .semibold)
        ]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let width = max(ceil(textSize.width) + 14, 24)
        let height = max(ceil(textSize.height) + 7, 20)
        let currentCenter = CGPoint(x: frame.midX, y: frame.midY)
        frame.size = CGSize(width: width, height: height)
        centerAt(currentCenter)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let inset: CGFloat = style == .active ? 1.5 : 1.0
        let pillRect = bounds.insetBy(dx: inset, dy: inset)
        let radius = pillRect.height / 2.0
        let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)

        let fillColor: NSColor
        let borderColor: NSColor
        let textColor: NSColor
        var isDashed = false
        var lineWidth: CGFloat = 1.25

        switch style {
        case .active:
            fillColor = NSColor.controlAccentColor.withAlphaComponent(0.92)
            borderColor = NSColor.white.withAlphaComponent(0.95)
            textColor = NSColor.white
            lineWidth = 2.0
        case .mapped:
            fillColor = NSColor.windowBackgroundColor.withAlphaComponent(0.90)
            borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
            textColor = NSColor.labelColor
            lineWidth = 1.5
        case .unmapped:
            fillColor = NSColor.windowBackgroundColor.withAlphaComponent(0.65)
            borderColor = NSColor.secondaryLabelColor.withAlphaComponent(0.75)
            textColor = NSColor.secondaryLabelColor
            isDashed = true
            lineWidth = 1.25
        case .draft:
            fillColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
            borderColor = NSColor.controlAccentColor
            textColor = NSColor.labelColor
            isDashed = true
            lineWidth = 1.75
        }

        fillColor.setFill()
        path.fill()

        borderColor.setStroke()
        path.lineWidth = lineWidth
        if isDashed {
            let pattern: [CGFloat] = [3.5, 2.5]
            path.setLineDash(pattern, count: pattern.count, phase: 0)
        }
        path.stroke()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: style == .active ? .bold : .semibold),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let textRect = NSRect(
            x: 0,
            y: (bounds.height - textSize.height) / 2.0,
            width: bounds.width,
            height: textSize.height
        )
        (label as NSString).draw(in: textRect, withAttributes: attrs)
    }

    // MARK: - Mouse & Context Menu Handling

    override func resetCursorRects() {
        if style == .draft { return }
        addCursorRect(bounds, cursor: isAddMarkerMode ? .openHand : .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard markerID != nil, let superview else { return }
        optionHeldOnDown = event.modifierFlags.contains(.option)
        dragAllowedForEvent = isAddMarkerMode || optionHeldOnDown
        isDragging = false
        mouseDownPointInSuperview = superview.convert(event.locationInWindow, from: nil)
        initialCenterInSuperview = CGPoint(x: frame.midX, y: frame.midY)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let markerID,
              dragAllowedForEvent,
              let superview,
              let startPoint = mouseDownPointInSuperview,
              let initialCenter = initialCenterInSuperview
        else { return }

        let currentPoint = superview.convert(event.locationInWindow, from: nil)
        let dx = currentPoint.x - startPoint.x
        let dy = currentPoint.y - startPoint.y

        if !isDragging, hypot(dx, dy) > 5.0 {
            isDragging = true
            onDragBegan?(markerID)
            NSCursor.closedHand.push()
        }

        if isDragging {
            centerAt(CGPoint(x: initialCenter.x + dx, y: initialCenter.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPointInSuperview = nil
            initialCenterInSuperview = nil
            dragAllowedForEvent = false
            isDragging = false
            optionHeldOnDown = false
        }

        guard let markerID else { return }

        if isDragging {
            NSCursor.pop()
            onDragEnded?(markerID, CGPoint(x: frame.midX, y: frame.midY))
            return
        }

        if event.clickCount == 2 {
            onDoubleClick?(markerID, self)
            return
        }

        let isMapped = (style == .mapped || style == .active)
        onLeftClick?(markerID, isMapped, optionHeldOnDown, isAddMarkerMode, self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let markerID else { return nil }
        return onContextMenuRequested?(markerID, self)
    }
}
