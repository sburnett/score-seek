import SwiftUI

/// A marker's label inside a rectangle that looks like the marker on the score.
struct MarkerLabelView: View {
    let label: String
    let appearance: MarkerAppearance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MarkerAppearance.cornerRadius)
        Text(label)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(alignment: .leading) {
                if appearance.hasSideBar {
                    Color(nsColor: appearance.borderColor)
                        .frame(width: MarkerAppearance.sideBarWidth)
                }
            }
            .background(Color(nsColor: appearance.fillColor))
            .clipShape(shape)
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
