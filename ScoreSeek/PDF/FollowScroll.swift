import CoreGraphics

/// Decides how far to scroll the score as playback moves from marker to marker.
///
/// Rects are relative to the visible area: the origin is its top-left corner and y increases downwards.
enum FollowScroll {
    /// Where the current marker's top edge goes after a scroll, as a fraction of the visible height.
    static let anchorFraction: CGFloat = 0.10
    /// With no next marker to aim for, a current marker above this fraction of the height stays put.
    static let upperPartFraction: CGFloat = 1.0 / 3.0
    static let edgeMargin: CGFloat = 8

    /// The part of the viewport where a marker counts as visible. The bottom margin is larger because
    /// the music a marker refers to is often below it.
    static func comfortableArea(in viewport: CGSize) -> CGRect {
        let bottomMargin = min(max(viewport.height * 0.12, 24), 96)
        return CGRect(
            x: edgeMargin,
            y: edgeMargin,
            width: max(viewport.width - 2 * edgeMargin, 0),
            height: max(viewport.height - edgeMargin - bottomMargin, 0)
        )
    }

    /// Whether the music continues forwards on the page from `current` to `next`, rather than jumping back
    /// for a repeat. Markers on the same line count as forwards even if `next` is drawn slightly higher.
    static func isAhead(next: CGRect, nextPage: Int, current: CGRect, currentPage: Int) -> Bool {
        if nextPage != currentPage { return nextPage > currentPage }
        return next.maxY > current.minY
    }

    /// The distance to scroll (positive is right and down), or `nil` to stay put.
    /// `next` should be `nil` unless it is ahead of `current` and can be shown together with it.
    static func offset(current: CGRect, next: CGRect?, viewport: CGSize) -> CGVector? {
        let area = comfortableArea(in: viewport)

        if let next {
            if area.contains(current), area.contains(next) { return nil }

            // On the same line, `next` can be drawn slightly higher than `current`, so fit both rather
            // than assuming that `current` is on top.
            let both = current.union(next)
            if both.height <= area.height, both.width <= area.width {
                let top = min(viewport.height * anchorFraction, area.maxY - both.height)
                return CGVector(dx: horizontalOffset(toReveal: both, in: area), dy: both.minY - max(top, area.minY))
            }
        } else if area.contains(current), current.minY <= viewport.height * upperPartFraction {
            return nil
        }
        return anchorOffset(for: current, viewport: viewport)
    }

    /// The distance to scroll to put `rect` near the top of the viewport.
    static func anchorOffset(for rect: CGRect, viewport: CGSize) -> CGVector {
        CGVector(
            dx: horizontalOffset(toReveal: rect, in: comfortableArea(in: viewport)),
            dy: rect.minY - viewport.height * anchorFraction
        )
    }

    /// The shortest horizontal scroll that reveals `rect`, favoring its left edge if it is too wide.
    private static func horizontalOffset(toReveal rect: CGRect, in area: CGRect) -> CGFloat {
        if rect.minX < area.minX || rect.width > area.width { return rect.minX - area.minX }
        return max(rect.maxX - area.maxX, 0)
    }
}
