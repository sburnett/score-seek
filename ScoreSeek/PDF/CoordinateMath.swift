import CoreGraphics
import PDFKit

enum CoordinateMath {
    /// Converts a point in PDF page space (bottom-left origin) to normalized [0, 1]
    /// coordinates with a top-left origin relative to the given cropBox rect.
    static func normalizedPoint(from pdfPoint: CGPoint, in cropBox: CGRect) -> (x: Double, y: Double) {
        guard cropBox.width > 0, cropBox.height > 0 else {
            return (x: 0.5, y: 0.5)
        }
        let nx = (pdfPoint.x - cropBox.minX) / cropBox.width
        let ny = 1.0 - ((pdfPoint.y - cropBox.minY) / cropBox.height)
        return (
            x: min(max(Double(nx), 0.0), 1.0),
            y: min(max(Double(ny), 0.0), 1.0)
        )
    }

    static func normalizedPoint(from pdfPoint: CGPoint, on page: PDFPage) -> (x: Double, y: Double) {
        normalizedPoint(from: pdfPoint, in: page.bounds(for: .cropBox))
    }

    /// Converts normalized [0, 1] top-left coordinates back into PDF page space (bottom-left origin).
    static func pdfPoint(fromNormalizedX normalizedX: Double, normalizedY: Double, in cropBox: CGRect) -> CGPoint {
        let clampedX = min(max(normalizedX, 0.0), 1.0)
        let clampedY = min(max(normalizedY, 0.0), 1.0)
        return CGPoint(
            x: cropBox.minX + CGFloat(clampedX) * cropBox.width,
            y: cropBox.minY + CGFloat(1.0 - clampedY) * cropBox.height
        )
    }

    static func pdfPoint(fromNormalizedX normalizedX: Double, normalizedY: Double, on page: PDFPage) -> CGPoint {
        pdfPoint(fromNormalizedX: normalizedX, normalizedY: normalizedY, in: page.bounds(for: .cropBox))
    }

    // MARK: - Marker Rectangles

    /// Size, in PDF points, of markers that have no stored size.
    static let defaultMarkerSize = CGSize(width: 24, height: 24)
    /// Shortest side, in PDF points, of a marker drawn by dragging.
    static let minimumMarkerSide: CGFloat = 8

    /// Converts a rect in PDF page space to a normalized center and size, cropping it to the page.
    /// Returns `nil` if no area of the rect lies on the page.
    static func normalizedRect(from pdfRect: CGRect, in cropBox: CGRect) -> (x: Double, y: Double, size: NormalizedSize)? {
        let visible = pdfRect.standardized.intersection(cropBox)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return nil }
        let center = normalizedPoint(from: CGPoint(x: visible.midX, y: visible.midY), in: cropBox)
        return (
            x: center.x,
            y: center.y,
            size: NormalizedSize(
                width: Double(visible.width / cropBox.width),
                height: Double(visible.height / cropBox.height)
            )
        )
    }

    /// Converts a normalized center and size to a rect in PDF page space. A rect that would overhang
    /// the page is shifted back inside at full size; one larger than the page is shrunk to fit.
    static func pdfRect(
        centerX: Double,
        centerY: Double,
        size: NormalizedSize?,
        in cropBox: CGRect
    ) -> CGRect {
        let requested = size.map {
            CGSize(width: CGFloat($0.width) * cropBox.width, height: CGFloat($0.height) * cropBox.height)
        } ?? defaultMarkerSize
        let center = pdfPoint(fromNormalizedX: centerX, normalizedY: centerY, in: cropBox)
        return shifted(rect(centeredAt: center, size: requested), inside: cropBox)
    }

    static func rect(centeredAt center: CGPoint, size: CGSize) -> CGRect {
        CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Moves `rect` the shortest distance that puts it inside `bounds`, shrinking it only if it can't fit.
    static func shifted(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        let width = min(max(rect.width, 0), bounds.width)
        let height = min(max(rect.height, 0), bounds.height)
        return CGRect(
            x: min(max(rect.midX - width / 2, bounds.minX), bounds.maxX - width),
            y: min(max(rect.midY - height / 2, bounds.minY), bounds.maxY - height),
            width: width,
            height: height
        )
    }

    static func pdfRect(for marker: some PositionedMarker, on page: PDFPage) -> CGRect {
        pdfRect(
            centerX: marker.normalizedX,
            centerY: marker.normalizedY,
            size: marker.storedSize,
            in: page.bounds(for: .cropBox)
        )
    }
}
