import Foundation

/// Fetches the DeepSeek account balance. This is the only network call
/// in the app, and it only happens when the user has saved an API key.
/// The balance endpoint reports money only; DeepSeek has no usage
/// history API, so token counts come from local logs instead.
enum DeepSeekBalanceClient {
    struct BalanceResponse: Decodable {
        struct BalanceInfo: Decodable {
            var currency: String
            var totalBalance: String

            enum CodingKeys: String, CodingKey {
                case currency
                case totalBalance = "total_balance"
            }
        }

        var isAvailable: Bool
        var balanceInfos: [BalanceInfo]

        enum CodingKeys: String, CodingKey {
            case isAvailable = "is_available"
            case balanceInfos = "balance_infos"
        }
    }

    /// Returns the CNY balance when present, otherwise the first
    /// reported balance, or nil on any failure.
    static func fetchBalance(apiKey: String) async -> Double? {
        guard let url = URL(string: "https://api.deepseek.com/user/balance") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            return nil
        }
        return parseBalance(data: data)
    }

    /// Parses a balance response body. Split out from the request so
    /// tests can cover it with fixtures and no network.
    static func parseBalance(data: Data) -> Double? {
        guard let decoded = try? JSONDecoder().decode(BalanceResponse.self, from: data)
        else {
            return nil
        }
        let preferred = decoded.balanceInfos.first { $0.currency == "CNY" }
            ?? decoded.balanceInfos.first
        guard let preferred else { return nil }
        return Double(preferred.totalBalance)
    }
}
