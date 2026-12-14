import Foundation

/// OPUS-MT en→zh 的推理封装：编码一次，再逐个 token 贪心解码。
///
/// 模型目录里需要三个文件（与 HF `Xenova/opus-mt-en-zh` 的 onnx 导出同名即可）：
/// `encoder.onnx`、`decoder.onnx`、`tokenizer.json`，外加 `config.json`。
///
/// 这里用的是**不带 KV cache** 的 `decoder_model`：带 cache 的 `decoder_model_merged`
/// 在 past 长度为 0 时会在 `encoder_attn/Reshape` 上抛维度错（本机实测），而一句话
/// 二三十个 token 的重复计算只要 0.2–0.7 秒，对 5 秒一块的直播字幕够用。
package final class OpusMT {
    private let tokenizer: UnigramTokenizer
    private let encoder: ONNXSession
    private let decoder: ONNXSession
    private let startToken: Int64
    private let hiddenSize: Int
    private let vocabularySize: Int

    package init(directory: URL) throws {
        let configURL = directory.appendingPathComponent("config.json")
        let config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: configURL)))
            as? [String: Any] ?? [:]
        startToken = Int64((config["decoder_start_token_id"] as? NSNumber)?.intValue ?? 65000)
        hiddenSize = (config["d_model"] as? NSNumber)?.intValue ?? 512
        vocabularySize = (config["decoder_vocab_size"] as? NSNumber)?.intValue ?? 65001

        tokenizer = try UnigramTokenizer(
            tokenizerJSON: directory.appendingPathComponent("tokenizer.json"))
        encoder = try ONNXSession(modelPath: directory.appendingPathComponent("encoder.onnx").path)
        decoder = try ONNXSession(modelPath: directory.appendingPathComponent("decoder.onnx").path)
    }

    package var endToken: Int { tokenizer.endToken }

    /// 英译中。空串直接返回空串，一句话最多 `maxTokens` 个 token。
    package func translate(_ text: String, maxTokens: Int = 96) throws -> String {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return "" }

        let ids = tokenizer.encode(source).map(Int64.init)
        let length = Int64(ids.count)
        let mask = Array(repeating: Int64(1), count: ids.count)
        let hidden = try encoder.run(
            [("input_ids", ids, nil, [1, length]),
             ("attention_mask", mask, nil, [1, length])],
            output: "last_hidden_state")

        var produced: [Int] = []
        produced.reserveCapacity(maxTokens)
        for _ in 0..<maxTokens {
            let decoderInput = [startToken] + produced.map { Int64($0) }
            let logits = try decoder.run(
                [("encoder_attention_mask", mask, nil, [1, length]),
                 ("input_ids", decoderInput, nil, [1, Int64(decoderInput.count)]),
                 ("encoder_hidden_states", nil, hidden, [1, length, Int64(hiddenSize)])],
                output: "logits")

            let offset = (decoderInput.count - 1) * vocabularySize
            var bestIndex = 0
            var bestValue = -Float.greatestFiniteMagnitude
            for index in 0..<vocabularySize {
                let value = logits[offset + index]
                if value > bestValue {
                    bestValue = value
                    bestIndex = index
                }
            }
            if bestIndex == tokenizer.endToken || bestIndex == tokenizer.padToken { break }
            produced.append(bestIndex)
        }
        return tokenizer.decode(produced)
    }
}