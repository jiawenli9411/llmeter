import Foundation
import LLMeterDomain

/// View model for Settings. Field edits persist through the injected
/// `SettingsRepository`; the API key goes through `BalanceProviding`
/// (Keychain in the Data layer) and is never held here beyond the
/// draft the view passes in.
@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var claudeQuotaPercent: Double {
        didSet { persist() }
    }
    @Published public var claudeResetNote: String {
        didSet { persist() }
    }
    @Published public var geminiQuotaPercent: Double {
        didSet { persist() }
    }
    @Published public var geminiResetNote: String {
        didSet { persist() }
    }
    @Published public var antigravityQuotaRemainingPercent: Double {
        didSet { persist() }
    }
    /// Denominator for the DeepSeek balance ring.
    @Published public var deepSeekBudget: Double {
        didSet { persist() }
    }
    /// Used only when no DeepSeek API key is configured.
    @Published public var deepSeekManualBalance: Double {
        didSet { persist() }
    }
    /// Count every Claude Code log record as DeepSeek usage.
    /// Only correct when Claude Code runs DeepSeek exclusively.
    @Published public var attributeClaudeCodeToDeepSeek: Bool {
        didSet { persist() }
    }

    @Published public private(set) var hasSavedKey: Bool
    @Published public var launchAtLogin: Bool
    @Published public private(set) var launchAtLoginError: String?

    private let settingsRepository: any SettingsRepository
    private let balanceProvider: any BalanceProviding
    private let launchAtLoginProvider: any LaunchAtLoginProviding

    public init(
        settingsRepository: any SettingsRepository,
        balanceProvider: any BalanceProviding,
        launchAtLoginProvider: any LaunchAtLoginProviding
    ) {
        self.settingsRepository = settingsRepository
        self.balanceProvider = balanceProvider
        self.launchAtLoginProvider = launchAtLoginProvider

        let settings = settingsRepository.load()
        claudeQuotaPercent = settings.claudeQuotaPercent
        claudeResetNote = settings.claudeResetNote
        geminiQuotaPercent = settings.geminiQuotaPercent
        geminiResetNote = settings.geminiResetNote
        antigravityQuotaRemainingPercent = settings.antigravityQuotaRemainingPercent
        deepSeekBudget = settings.deepSeekBudget
        deepSeekManualBalance = settings.deepSeekManualBalance
        attributeClaudeCodeToDeepSeek =
            settings.attributeClaudeCodeToDeepSeek

        hasSavedKey = balanceProvider.hasAPIKey
        launchAtLogin = launchAtLoginProvider.isEnabled
    }

    /// Current field values as one Domain value, for the popover rings.
    public var manualSettings: ManualSettings {
        ManualSettings(
            claudeQuotaPercent: claudeQuotaPercent,
            claudeResetNote: claudeResetNote,
            geminiQuotaPercent: geminiQuotaPercent,
            geminiResetNote: geminiResetNote,
            antigravityQuotaRemainingPercent: antigravityQuotaRemainingPercent,
            deepSeekBudget: deepSeekBudget,
            deepSeekManualBalance: deepSeekManualBalance,
            attributeClaudeCodeToDeepSeek: attributeClaudeCodeToDeepSeek
        )
    }

    /// Re-reads state owned outside the app (saved key, login-item
    /// registration) when the settings window appears.
    public func refreshExternalState() {
        hasSavedKey = balanceProvider.hasAPIKey
        launchAtLogin = launchAtLoginProvider.isEnabled
    }

    public func saveAPIKey(_ key: String) -> Bool {
        guard balanceProvider.saveAPIKey(key) else { return false }
        hasSavedKey = true
        return true
    }

    public func deleteAPIKey() {
        balanceProvider.deleteAPIKey()
        hasSavedKey = false
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLoginProvider.setEnabled(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "无法更改登录启动设置：\(error.localizedDescription)"
            launchAtLogin = launchAtLoginProvider.isEnabled
        }
    }

    private func persist() {
        settingsRepository.save(manualSettings)
    }
}
