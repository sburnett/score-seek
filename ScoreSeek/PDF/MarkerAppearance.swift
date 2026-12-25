import AppKit

/// Colors and borders of a marker rectangle, shared by the score and the sidebar so that they match.
enum MarkerAppearance: Equatable {
    case mapped
    case active
    case unmapped
    /// A rectangle that is still being drawn.
    case draft

    static let cornerRadius: CGFloat = 3
    static let dashPattern: [CGFloat] = [3.5, 2.5]

    init(isMapped: Bool, isActive: Bool) {
        self = isActive ? .active : (isMapped ? .mapped : .unmapped)
    }

    var fillColor: NSColor {
        switch self {
        case .active: NSColor.controlAccentColor.withAlphaComponent(0.38)
        case .mapped: NSColor.controlAccentColor.withAlphaComponent(0.16)
        // Orange stands out from grayscale scores and from the default blue accent, including with
        // red/green color blindness. The dashes keep it distinct from similar accent colors.
        case .unmapped: NSColor.systemOrange.withAlphaComponent(0.22)
        case .draft: NSColor.controlAccentColor.withAlphaComponent(0.2)
        }
    }

    var borderColor: NSColor {
        switch self {
        case .active, .draft: NSColor.controlAccentColor
        case .mapped: NSColor.controlAccentColor.withAlphaComponent(0.6)
        case .unmapped: NSColor.systemOrange
        }
    }

    var lineWidth: CGFloat {
        switch self {
        case .active: 2.5
        case .mapped: 1
        case .unmapped, .draft: 1.5
        }
    }

    var isDashed: Bool {
        self == .unmapped || self == .draft
    }
}
