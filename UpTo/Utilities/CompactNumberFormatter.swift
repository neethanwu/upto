import Foundation

enum CompactNumberFormatter {
    static func format(_ value: Int64) -> String {
        switch abs(value) {
        case 0..<1_000:
            return "\(value)"
        case 1_000..<1_000_000:
            let k = Double(value) / 1_000
            return trimmed(k) + "K"
        case 1_000_000..<1_000_000_000:
            let m = Double(value) / 1_000_000
            return trimmed(m) + "M"
        default:
            let b = Double(value) / 1_000_000_000
            return trimmed(b) + "B"
        }
    }

    private static func trimmed(_ value: Double) -> String {
        if value == value.rounded(.down) {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}
