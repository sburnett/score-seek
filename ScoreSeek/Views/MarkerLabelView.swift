import SwiftUI

/// A marker's label inside a rectangle that looks like the marker on the score.
struct MarkerLabelView: View {
    let label: String
    let appearance: MarkerAppearance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MarkerAppearance.cornerRadius)
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(shape.fill(Color(nsColor: appearance.fillColor)))
            .overlay(
                shape.strokeBorder(
                    Color(nsColor: appearance.borderColor),
                    style: StrokeStyle(
                        // The thick border of an active marker would crowd text this small.
                        lineWidth: min(appearance.lineWidth, 1.5),
                        dash: appearance.isDashed ? MarkerAppearance.dashPattern : []
                    )
                )
            )
    }
}
