import SwiftUI

/// The one place colors are defined. The single accent is Apple
/// system/charging green; the warning color is used only for a
/// genuinely near-limit quota or balance.
enum DesignTokens {
    static let accent = Color(
        red: Double(0x30) / 255, green: Double(0xD1) / 255, blue: Double(0x58) / 255
    )
    static let warning = Color(
        red: Double(0xFF) / 255, green: Double(0x9F) / 255, blue: Double(0x0A) / 255
    )
}
