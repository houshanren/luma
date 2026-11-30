import Foundation

/// 模型单价：按「每百万 token」计，输入与输出分开。
/// 各厂商调价频繁，这里不内置任何报价，只提供换算；单价由用户在助手设置里填，
/// 没填就不估算金额，避免拿过期价格冒充真实账单。
package struct AIModelPrice: Codable, Equatable, Sendable {
    package var inputPerMillion: Double = 0
    package var outputPerMillion: Double = 0
    /// 展示用符号：人民币 ¥、美元 $ 等，只影响显示。
    package var currencySymbol: String = "¥"

    package init() {}

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputPerMillion = max(0, (try? container.decodeIfPresent(Double.self, forKey: .inputPerMillion)) ?? 0)
        outputPerMillion = max(0, (try? container.decodeIfPresent(Double.self, forKey: .outputPerMillion)) ?? 0)
        let symbol = (try? container.decodeIfPresent(String.self, forKey: .currencySymbol)) ?? "¥"
        currencySymbol = symbol.isEmpty ? "¥" : String(symbol.prefix(3))
    }

    package init(inputPerMillion: Double,
                 outputPerMillion: Double,
                 currencySymbol: String = "¥") {
        self.inputPerMillion = max(0, inputPerMillion)
        self.outputPerMillion = max(0, outputPerMillion)
        self.currencySymbol = currencySymbol
    }

    /// 两项都为 0 时视为「未定价」。
    package var isConfigured: Bool {
        inputPerMillion > 0 || outputPerMillion > 0
    }

    /// 一次请求的估算金额；未定价返回 nil，界面显示「未定价」而不是 0。
    package func cost(promptTokens: Int, completionTokens: Int) -> Double? {
        guard isConfigured else { return nil }
        let input = Double(max(0, promptTokens)) / 1_000_000 * max(0, inputPerMillion)
        let output = Double(max(0, completionTokens)) / 1_000_000 * max(0, outputPerMillion)
        return input + output
    }

    /// 金额文案：小于 1 元保留四位，大于等于 1 元保留两位。
    package func amountText(_ value: Double) -> String {
        Self.amountText(value, symbol: currencySymbol)
    }

    package static func amountText(_ value: Double, symbol: String) -> String {
        let digits = value < 1 ? 4 : 2
        return symbol + String(format: "%.\(digits)f", value)
    }
}
