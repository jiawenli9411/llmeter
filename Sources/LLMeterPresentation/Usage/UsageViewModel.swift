import Foundation
import LLMeterDomain

/// View model for the popover. Depends only on Domain protocols,
/// injected by the app target (the composition root).
@MainActor
public final class UsageViewModel: ObservableObject {
    @Published public var period: UsagePeriod = .today
    @Published public private(set) var daily: DailyTotals = [:]
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var isRefreshing = false
    /// Balance from the DeepSeek API, when a key is configured and the
    /// last fetch succeeded. Nil means the manual balance is shown.
    @Published public private(set) var deepSeekBalance: Double?
    /// Diagnostics from the most recent scan, shown in Settings.
    /// Nil until the first refresh finishes.
    @Published public private(set) var diagnostics: ScanDiagnostics?

    private let repository: any UsageRepository
    private let balanceProvider: any BalanceProviding
    private let quotaProvider: any QuotaProviding
    private let settingsRepository: any SettingsRepository
    private var refreshTask: Task<Void, Never>?

    public init(
        repository: any UsageRepository,
        balanceProvider: any BalanceProviding,
        quotaProvider: any QuotaProviding,
        settingsRepository: any SettingsRepository
    ) {
        self.repository = repository
        self.balanceProvider = balanceProvider
        self.quotaProvider = quotaProvider
        self.settingsRepository = settingsRepository
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
            }
        }
    }

    deinit {
        refreshTask?.cancel()
    }

    public func totals(for period: UsagePeriod) -> [CountableProvider: TokenTotals] {
        Aggregation.totals(in: daily, period: period)
    }

    /// Countable total (DeepSeek + Antigravity) for the selected period.
    public var countableTotal: Int {
        totals(for: period).values.reduce(0) { $0 + $1.totalTokens }
    }

    public var todayCountableTotal: Int {
        totals(for: .today).values.reduce(0) { $0 + $1.totalTokens }
    }

    public func quotaValues(settings: ManualSettings) -> [QuotaValue] {
        quotaProvider.quotaValues(
            settings: settings,
            deepSeekBalance: deepSeekBalance
        )
    }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let repository = self.repository
        // Read the flag fresh each refresh so toggling it in
        // Settings takes effect on the rescan it triggers.
        let attributeClaudeCodeToDeepSeek =
            settingsRepository.load().attributeClaudeCodeToDeepSeek
        let result = await Task.detached(priority: .utility) {
            repository.scan(
                attributeClaudeCodeToDeepSeek:
                    attributeClaudeCodeToDeepSeek
            )
        }.value
        daily = result.dailyTotals
        diagnostics = result.diagnostics

        if balanceProvider.hasAPIKey {
            if let balance = await balanceProvider.fetchBalance() {
                deepSeekBalance = balance
            }
        } else {
            deepSeekBalance = nil
        }

        lastUpdated = Date()
    }
}
