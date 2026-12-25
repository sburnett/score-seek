import AppKit
import PDFKit
import XCTest
@testable import ScoreSeek

@MainActor
final class MarkerOverlayClippingTests: XCTestCase {
    func testOverlayAndPDFViewClipToBoundsByDefault() {
        let pdfView = ScorePDFView(frame: NSRect(x: 0, y: 0, width: 500, height: 600))
        XCTAssertTrue(pdfView.clipsToBounds)
        XCTAssertTrue(pdfView.markerOverlay.clipsToBounds)
        XCTAssertEqual(pdfView.markerOverlay.layer?.masksToBounds, true)
    }

    func testHitTestIgnoresClippedAndOffscreenPortionsOfPills() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let overlay = MarkerOverlayView(frame: NSRect(x: 200, y: 0, width: 400, height: 400))
        container.addSubview(overlay)

        // Pill completely to the left of overlay's bounds (as if floating over left sidebar).
        let offscreenPill = MarkerPillView(markerID: UUID())
        offscreenPill.frame = NSRect(x: -60, y: 180, width: 40, height: 22)
        overlay.addSubview(offscreenPill)

        // Pill straddling the left boundary of the overlay (left half clipped, right half visible).
        let straddlingPill = MarkerPillView(markerID: UUID())
        straddlingPill.frame = NSRect(x: -16, y: 100, width: 40, height: 22)
        overlay.addSubview(straddlingPill)

        // Pill fully inside the overlay.
        let insidePill = MarkerPillView(markerID: UUID())
        insidePill.frame = NSRect(x: 120, y: 200, width: 40, height: 22)
        overlay.addSubview(insidePill)

        // Points are in container (overlay's superview) coordinates: overlay starts at x = 200.
        XCTAssertNil(overlay.hitTest(NSPoint(x: 160, y: 191)), "Off-screen pill over sidebar must not be hit")
        XCTAssertNil(overlay.hitTest(NSPoint(x: 192, y: 111)), "Clipped left half of straddling pill must not be hit")
        XCTAssertTrue(overlay.hitTest(NSPoint(x: 210, y: 111)) === straddlingPill, "Visible right half of straddling pill should be hit")
        XCTAssertTrue(overlay.hitTest(NSPoint(x: 340, y: 211)) === insidePill, "Fully visible pill should be hit")
        XCTAssertNil(overlay.hitTest(NSPoint(x: 300, y: 300)), "Empty overlay space must pass clicks through")
    }

    func testScrolledOffLeftMarkerIsHiddenAndNotHittable() throws {
        // Short, wide page: at 2x zoom it is 1200x400, so it overflows horizontally only.
        let document = try makeSinglePagePDF(width: 600, height: 200)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        // Simulate a 250pt left sidebar next to a 350pt PDF viewport.
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 500))
        let pdfView = ScorePDFView(frame: NSRect(x: 250, y: 0, width: 350, height: 500))
        window.contentView?.addSubview(sidebar)
        window.contentView?.addSubview(pdfView)

        pdfView.document = document
        pdfView.applyDisplayStyle(.continuous)
        pdfView.applyZoomFactor(2.0) // Page becomes 1200pt wide inside a 350pt viewport.
        window.layoutIfNeeded()
        pdfView.layoutSubtreeIfNeeded()

        // Scroll so page x = 240pt sits at the viewport's left edge: the marker at x = 30pt is
        // off-screen to the left (where the sidebar is), the marker at x = 330pt is on-screen.
        let page = try XCTUnwrap(document.page(at: 0))
        pdfView.go(to: PDFDestination(page: page, at: CGPoint(x: 240, y: 200)))
        pdfView.layoutSubtreeIfNeeded()

        let leftMarker = Marker(label: "A", pageIndex: 0, normalizedX: 0.05, normalizedY: 0.5)
        let centerMarker = Marker(label: "B", pageIndex: 0, normalizedX: 0.55, normalizedY: 0.5)
        let items = [
            MarkerDisplayItem(marker: leftMarker, isMapped: true, isActive: false, tooltip: "A"),
            MarkerDisplayItem(marker: centerMarker, isMapped: true, isActive: false, tooltip: "B")
        ]

        pdfView.updateMarkers(items, draft: nil)
        pdfView.layoutSubtreeIfNeeded()

        XCTAssertTrue(pdfView.bounds.contains(pdfView.markerOverlay.frame))

        let leftPill = try XCTUnwrap(pdfView.markerOverlay.pillView(for: leftMarker.id))
        XCTAssertLessThan(leftPill.frame.maxX, 0, "Expected left marker to be scrolled off the left edge")
        XCTAssertTrue(leftPill.isHidden, "Marker scrolled completely off-screen to the left should be hidden")

        // Ensure clicking in the sidebar region where the off-screen pill sits does not hit the overlay.
        let offscreenCenterInPDFView = pdfView.convert(
            NSPoint(x: leftPill.frame.midX, y: leftPill.frame.midY),
            from: pdfView.markerOverlay
        )
        XCTAssertNil(pdfView.markerOverlay.hitTest(offscreenCenterInPDFView))

        let centerPill = try XCTUnwrap(pdfView.markerOverlay.pillView(for: centerMarker.id))
        XCTAssertTrue(
            pdfView.markerOverlay.bounds.contains(NSPoint(x: centerPill.frame.midX, y: centerPill.frame.midY)),
            "Test setup: center marker should be inside the viewport, got \(centerPill.frame) in \(pdfView.markerOverlay.bounds)"
        )
        XCTAssertFalse(centerPill.isHidden, "On-screen marker should remain visible")
        let centerInPDFView = pdfView.convert(
            NSPoint(x: centerPill.frame.midX, y: centerPill.frame.midY),
            from: pdfView.markerOverlay
        )
        XCTAssertTrue(pdfView.markerOverlay.hitTest(centerInPDFView) === centerPill)
    }

    // MARK: - Helpers

    private func makeSinglePagePDF(width: CGFloat, height: CGFloat) throws -> PDFDocument {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            throw NSError(domain: "MarkerOverlayClippingTests", code: 1)
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()

        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

}
