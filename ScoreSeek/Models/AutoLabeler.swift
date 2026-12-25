import Foundation

enum AutoLabeler {
    private static let trailingIntegerRegex = try! NSRegularExpression(pattern: "^(.*?)(\\d+)$")

    /// Generates the next smart label based on the immediately preceding marker's label
    /// in score order (Section 7.3).
    static func nextLabel(after previousLabel: String?, totalMarkerCount: Int) -> String {
        guard let trimmed = previousLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return "Marker \(totalMarkerCount + 1)"
        }

        // Pure integer: "14" -> "15"
        if let intValue = Int(trimmed), trimmed.allSatisfy(\.isNumber) {
            return "\(intValue + 1)"
        }

        // Single uppercase ASCII letter "A"..."Y" -> next letter "B"..."Z"
        if trimmed.count == 1,
           let scalar = trimmed.unicodeScalars.first,
           scalar.value >= 65 && scalar.value < 90,
           let nextScalar = UnicodeScalar(scalar.value + 1) {
            return String(Character(nextScalar))
        }

        // Prefix + integer: "m. 24" -> "m. 25", "R3" -> "R4"
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        if let match = trailingIntegerRegex.firstMatch(in: trimmed, options: [], range: nsRange),
           let prefixRange = Range(match.range(at: 1), in: trimmed),
           let numberRange = Range(match.range(at: 2), in: trimmed),
           !prefixRange.isEmpty,
           let number = Int(trimmed[numberRange]) {
            let prefix = String(trimmed[prefixRange])
            return "\(prefix)\(number + 1)"
        }

        return "Marker \(totalMarkerCount + 1)"
    }

    /// Finds the marker immediately preceding `(pageIndex, normalizedX, normalizedY)` in score order.
    static func precedingMarker(
        in markers: [Marker],
        pageIndex: Int,
        normalizedX: Double,
        normalizedY: Double
    ) -> Marker? {
        let sorted = markers.sorted { lhs, rhs in
            if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
            if lhs.normalizedY != rhs.normalizedY { return lhs.normalizedY < rhs.normalizedY }
            if lhs.normalizedX != rhs.normalizedX { return lhs.normalizedX < rhs.normalizedX }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        return sorted.last { marker in
            if marker.pageIndex != pageIndex { return marker.pageIndex < pageIndex }
            if marker.normalizedY != normalizedY { return marker.normalizedY < normalizedY }
            return marker.normalizedX <= normalizedX
        }
    }
}
