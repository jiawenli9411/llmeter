import Foundation
import LLMeterDomain

/// `BalanceProviding` over the Keychain key store and the DeepSeek
/// balance endpoint. The API key stays inside this slice; callers
/// only see whether one is saved and the resulting balance.
public struct DeepSeekBalanceService: BalanceProviding {
    private let keyStore = KeychainAPIKeyStore()

    public init() {}

    public var hasAPIKey: Bool {
        keyStore.hasAPIKey
    }

    public func fetchBalance() async -> Double? {
        guard let apiKey = keyStore.readAPIKey() else { return nil }
        return await DeepSeekBalanceClient.fetchBalance(apiKey: apiKey)
    }

    public func saveAPIKey(_ key: String) -> Bool {
        keyStore.saveAPIKey(key)
    }

    @discardableResult
    public func deleteAPIKey() -> Bool {
        keyStore.deleteAPIKey()
    }
}
