import Foundation

/// The seams between layers. Presentation depends only on these
/// protocols; the Data layer provides the implementations and the
/// app target wires them together. No implementation type (file,
/// database, network, defaults) appears in any signature here.

/// Scans the countable local sources and returns merged daily
/// totals together with diagnostics describing that same scan.
/// One method, not two: a separate diagnostics call would either
/// rescan (and could describe different files than the totals) or
/// need shared mutable state between calls.
/// Implementations do file/database I/O and are safe to call off
/// the main thread.
public protocol UsageRepository: Sendable {
    /// When `attributeClaudeCodeToDeepSeek` is true, DeepSeek usage
    /// is counted from the Claude Code logs with every record
    /// attributed to DeepSeek (see `ManualSettings`); otherwise
    /// CC Switch records are preferred and the logs are the
    /// fallback. The flag is passed per scan so a settings change
    /// takes effect on the next refresh.
    func scan(attributeClaudeCodeToDeepSeek: Bool) -> ScanResult
}

/// Seam for quota/balance ring values. In v0.1 Muse, Gemini and
/// Antigravity quota values are manual entries because none of them
/// exposes a public usage API or local token records; an automatic
/// source can replace the implementation later without touching
/// the views.
public protocol QuotaProviding: Sendable {
    func quotaValues(
        settings: ManualSettings,
        deepSeekBalance: Double?
    ) -> [QuotaValue]
}

/// The optional DeepSeek balance: API-key custody plus the balance
/// query. The key itself never crosses this boundary.
public protocol BalanceProviding: Sendable {
    var hasAPIKey: Bool { get }
    /// Balance from the API, or nil when no key is saved or the
    /// query fails.
    func fetchBalance() async -> Double?
    func saveAPIKey(_ key: String) -> Bool
    @discardableResult
    func deleteAPIKey() -> Bool
}

/// Persistence for the manual settings value.
public protocol SettingsRepository {
    func load() -> ManualSettings
    func save(_ settings: ManualSettings)
}

/// Launch-at-login registration with the operating system.
public protocol LaunchAtLoginProviding: Sendable {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}
