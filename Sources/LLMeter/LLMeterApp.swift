import LLMeterData
import LLMeterDomain
import LLMeterPresentation
import SwiftUI

/// Composition root: the only place concrete Data implementations are
/// constructed and injected into the presentation view models.
/// Everything else in the app depends on Domain protocols.
@main
struct LLMeterApp: App {
    @StateObject private var usageViewModel: UsageViewModel
    @StateObject private var settingsViewModel: SettingsViewModel

    init() {
        let balanceProvider = DeepSeekBalanceService()
        let settingsRepository = UserDefaultsSettingsRepository()
        _usageViewModel = StateObject(
            wrappedValue: UsageViewModel(
                repository: LocalUsageRepository(),
                balanceProvider: balanceProvider,
                quotaProvider: ManualQuotaProvider(),
                settingsRepository: settingsRepository
            )
        )
        _settingsViewModel = StateObject(
            wrappedValue: SettingsViewModel(
                settingsRepository: settingsRepository,
                balanceProvider: balanceProvider,
                launchAtLoginProvider: SMAppServiceLaunchAtLogin()
            )
        )
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(viewModel: usageViewModel, settings: settingsViewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "gauge")
                Text(UsageFormatting.compactTokens(usageViewModel.todayCountableTotal))
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(
                viewModel: settingsViewModel,
                usageViewModel: usageViewModel
            )
        }
    }
}
