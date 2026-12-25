import Foundation

/// User-editable values behind the subscription-and-balance rings.
/// Persisted by the Data layer; the DeepSeek API key is deliberately
/// not part of this value — it lives in the Keychain.
public struct ManualSettings: Equatable, Sendable {
    public var claudeQuotaPercent: Double
    public var claudeResetNote: String
    public var geminiQuotaPercent: Double
    public var geminiResetNote: String
    public var antigravityQuotaRemainingPercent: Double
    /// Denominator for the DeepSeek balance ring.
    public var deepSeekBudget: Double
    /// Used only when no DeepSeek API key is configured.
    public var deepSeekManualBalance: Double
    /// When true, every Claude Code log record counts as DeepSeek
    /// usage. Only correct when Claude Code runs DeepSeek
    /// exclusively (e.g. through CC Switch, where the logs record
    /// only the mapped Claude alias and the real provider cannot
    /// be told apart per record). Default off.
    public var attributeClaudeCodeToDeepSeek: Bool

    public init(
        claudeQuotaPercent: Double = 0,
        claudeResetNote: String = "",
        geminiQuotaPercent: Double = 0,
        geminiResetNote: String = "",
        antigravityQuotaRemainingPercent: Double = 100,
        deepSeekBudget: Double = 100,
        deepSeekManualBalance: Double = 0,
        attributeClaudeCodeToDeepSeek: Bool = false
    ) {
        self.claudeQuotaPercent = claudeQuotaPercent
        self.claudeResetNote = claudeResetNote
        self.geminiQuotaPercent = geminiQuotaPercent
        self.geminiResetNote = geminiResetNote
        self.antigravityQuotaRemainingPercent = antigravityQuotaRemainingPercent
        self.deepSeekBudget = deepSeekBudget
        self.deepSeekManualBalance = deepSeekManualBalance
        self.attributeClaudeCodeToDeepSeek = attributeClaudeCodeToDeepSeek
    }
}

/// One ring in the subscription-and-balance section.
public struct QuotaValue: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        case usedPercent
        case remainingPercent
        case balance
    }

    public var id: String
    public var name: String
    public var kind: Kind
    /// 0...1 arc fraction.
    public var fraction: Double
    /// Center text, e.g. "62%" or "¥86.40".
    public var centerText: String
    /// Small note under the name, e.g. reset time.
    public var note: String
    /// True when the value is close enough to its limit to warn about.
    public var isNearLimit: Bool

    public init(
        id: String,
        name: String,
        kind: Kind,
        fraction: Double,
        centerText: String,
        note: String,
        isNearLimit: Bool
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.fraction = fraction
        self.centerText = centerText
        self.note = note
        self.isNearLimit = isNearLimit
    }
}

/// Builds the four ring values from manual settings and, when
/// available, the DeepSeek balance fetched from the API. Pure
/// calculation; where the inputs come from is the Data layer's job.
public enum QuotaValues {
    public static func make(
        settings: ManualSettings,
        deepSeekBalance: Double?
    ) -> [QuotaValue] {
        let balance = deepSeekBalance ?? settings.deepSeekManualBalance
        let budget = max(settings.deepSeekBudget, 1)
        let balanceFraction = clamped(balance / budget)

        return [
            QuotaValue(
                id: "claude",
                name: "Muse",
                kind: .usedPercent,
                fraction: clamped(settings.claudeQuotaPercent / 100),
                centerText: percentText(settings.claudeQuotaPercent),
                note: noteOrPlaceholder(settings.claudeResetNote, fallback: "已用"),
                isNearLimit: settings.claudeQuotaPercent >= 90
            ),
            QuotaValue(
                id: "gemini",
                name: "Gemini",
                kind: .usedPercent,
                fraction: clamped(settings.geminiQuotaPercent / 100),
                centerText: percentText(settings.geminiQuotaPercent),
                note: noteOrPlaceholder(settings.geminiResetNote, fallback: "已用"),
                isNearLimit: settings.geminiQuotaPercent >= 90
            ),
            QuotaValue(
                id: "antigravity",
                name: "Antigravity",
                kind: .remainingPercent,
                fraction: clamped(settings.antigravityQuotaRemainingPercent / 100),
                centerText: percentText(settings.antigravityQuotaRemainingPercent),
                note: "配额剩余",
                isNearLimit: settings.antigravityQuotaRemainingPercent <= 10
            ),
            QuotaValue(
                id: "deepseek",
                name: "DeepSeek",
                kind: .balance,
                fraction: balanceFraction,
                centerText: String(format: "¥%.2f", balance),
                note: "余额 · 预算 ¥\(Int(budget))",
                isNearLimit: balanceFraction <= 0.1
            )
        ]
    }

    private static func clamped(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private static func percentText(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    private static func noteOrPlaceholder(_ note: String, fallback: String) -> String {
        let trimmed = note.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
