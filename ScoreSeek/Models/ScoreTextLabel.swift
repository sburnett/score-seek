import Foundation

enum ScoreTextLabel {
    private static let maxLength = 40

    /// Turns text found under a marker into a label, or returns `nil` if it is unlikely to be one.
    /// Music fonts often map notation to private-use or symbol characters, which make useless labels.
    static func label(from rawText: String?) -> String? {
        guard let rawText else { return nil }
        let collapsed = rawText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty, collapsed.count <= maxLength else { return nil }

        var hasLetterOrDigit = false
        for scalar in collapsed.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .privateUse, .unassigned, .control, .surrogate:
                return nil
            default:
                if scalar == "\u{FFFD}" { return nil }
                if CharacterSet.alphanumerics.contains(scalar) { hasLetterOrDigit = true }
            }
        }
        return hasLetterOrDigit ? collapsed : nil
    }
}
