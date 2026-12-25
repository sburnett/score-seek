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
}
