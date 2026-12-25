import Foundation
import LLMeterDomain

/// v0.1 `QuotaProviding`: Muse, Gemini and Antigravity quota values
/// are the manual entries from Settings, because none of them exposes
/// a public usage API or local token records. The ring arithmetic
/// itself is pure and lives in the Domain layer (`QuotaValues`).
public struct ManualQuotaProvider: QuotaProviding {
    public init() {}

    public func quotaValues(
        settings: ManualSettings,
        deepSeekBalance: Double?
    ) -> [QuotaValue] {
        QuotaValues.make(settings: settings, deepSeekBalance: deepSeekBalance)
    }
}
