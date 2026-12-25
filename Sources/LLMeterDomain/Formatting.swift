import Foundation

public enum UsageFormatting {
    /// Compact token count: 812, 12.4K, 1.94M, 118M.
    public static func compactTokens(_ value: Int) -> String {
        let sign = value < 0 ? "-" : ""
        let magnitude = abs(value)
        switch magnitude {
        case ..<1_000:
            return "\(sign)\(magnitude)"
        case ..<1_000_000:
            return sign + trimmed(Double(magnitude) / 1_000) + "K"
        case ..<1_000_000_000:
            return sign + trimmed(Double(magnitude) / 1_000_000) + "M"
        default:
            return sign + trimmed(Double(magnitude) / 1_000_000_000) + "B"
        }
    }

    /// Two significant decimals at most, no trailing zeros: 1.94, 13.2, 118.
    private static func trimmed(_ value: Double) -> String {
        if value >= 100 {
            return String(format: "%.0f", value)
        }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text
    }

    /// Whole-percent text for a 0...1 fraction: 0.49 -> "49%".
    public static func percent(_ fraction: Double) -> String {
        let clamped = min(max(fraction, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }
}
