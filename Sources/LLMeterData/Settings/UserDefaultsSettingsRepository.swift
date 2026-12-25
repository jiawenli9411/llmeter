import Foundation
import LLMeterDomain

/// `SettingsRepository` backed by UserDefaults. The DeepSeek API key
/// is deliberately not stored here; it lives in the Keychain and is
/// never written to UserDefaults or logs.
public struct UserDefaultsSettingsRepository: SettingsRepository {
    private let defaults: UserDefaults

    private enum Keys {
        static let claudeQuotaPercent = "claudeQuotaPercent"
        static let claudeResetNote = "claudeResetNote"
        static let geminiQuotaPercent = "geminiQuotaPercent"
        static let geminiResetNote = "geminiResetNote"
        static let antigravityRemaining = "antigravityQuotaRemainingPercent"
        static let deepSeekBudget = "deepSeekBudget"
        static let deepSeekManualBalance = "deepSeekManualBalance"
        static let attributeClaudeCodeToDeepSeek =
            "attributeClaudeCodeToDeepSeek"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> ManualSettings {
        let storedBudget = defaults.double(forKey: Keys.deepSeekBudget)
        return ManualSettings(
            claudeQuotaPercent: defaults.double(forKey: Keys.claudeQuotaPercent),
            claudeResetNote: defaults.string(forKey: Keys.claudeResetNote) ?? "",
            geminiQuotaPercent: defaults.double(forKey: Keys.geminiQuotaPercent),
            geminiResetNote: defaults.string(forKey: Keys.geminiResetNote) ?? "",
            antigravityQuotaRemainingPercent: defaults.object(
                forKey: Keys.antigravityRemaining
            ) == nil ? 100 : defaults.double(forKey: Keys.antigravityRemaining),
            deepSeekBudget: storedBudget > 0 ? storedBudget : 100,
            deepSeekManualBalance: defaults.double(forKey: Keys.deepSeekManualBalance),
            attributeClaudeCodeToDeepSeek: defaults.bool(
                forKey: Keys.attributeClaudeCodeToDeepSeek
            )
        )
    }

    public func save(_ settings: ManualSettings) {
        defaults.set(settings.claudeQuotaPercent, forKey: Keys.claudeQuotaPercent)
        defaults.set(settings.claudeResetNote, forKey: Keys.claudeResetNote)
        defaults.set(settings.geminiQuotaPercent, forKey: Keys.geminiQuotaPercent)
        defaults.set(settings.geminiResetNote, forKey: Keys.geminiResetNote)
        defaults.set(
            settings.antigravityQuotaRemainingPercent,
            forKey: Keys.antigravityRemaining
        )
        defaults.set(settings.deepSeekBudget, forKey: Keys.deepSeekBudget)
        defaults.set(settings.deepSeekManualBalance, forKey: Keys.deepSeekManualBalance)
        defaults.set(
            settings.attributeClaudeCodeToDeepSeek,
            forKey: Keys.attributeClaudeCodeToDeepSeek
        )
    }
}
