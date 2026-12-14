import Foundation

/// OPUS-MT 用的 Unigram 分词器（SentencePiece 的 unigram 模式）。
///
/// 只实现这条链路真正需要的部分：按空白切词 → 每词前置 `▁` → Viterbi 求最高分切分 →
/// 末尾补 `</s>`；解码则把 `▁` 还原成空格。`tokenizer.json` 里的 normalizer 是坏的
/// （`precompiled_charsmap` 为 null，HF 的 Rust 实现会直接 panic），英文输入本来也用不到，
/// 这里索性不做归一化——与 HF 关掉 normalizer 后的结果逐 id 一致。
package struct UnigramTokenizer {
    private struct Piece {
        let characters: [Character]
        let score: Float
        let id: Int
    }

    private let pieces: [String]
    private let byFirstCharacter: [Character: [Piece]]
    private let unknownID: Int
    private let eosID: Int
    private let padID: Int
    /// 解码时要跳过的特殊 token（`</s>` / `<unk>` / `<pad>`），来自 `added_tokens`。
    private let specialIDs: Set<Int>
    private let unknownScore: Float

    package init(tokenizerJSON url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = root["model"] as? [String: Any],
              let vocab = model["vocab"] as? [[Any]] else {
            throw ONNXError.failure("tokenizer.json 结构不对：\(url.lastPathComponent)")
        }

        var pieces: [String] = []
        var scores: [Float] = []
        pieces.reserveCapacity(vocab.count)
        scores.reserveCapacity(vocab.count)
        for entry in vocab {
            guard entry.count == 2, let piece = entry[0] as? String else {
                throw ONNXError.failure("tokenizer.json 词表项格式不对")
            }
            pieces.append(piece)
            scores.append((entry[1] as? NSNumber)?.floatValue ?? -100)
        }

        var grouped: [Character: [Piece]] = [:]
        grouped.reserveCapacity(96)
        for (id, piece) in pieces.enumerated() {
            let characters = Array(piece)
            guard let first = characters.first else { continue }
            grouped[first, default: []].append(
                Piece(characters: characters, score: scores[id], id: id))
        }

        self.pieces = pieces
        self.byFirstCharacter = grouped
        self.unknownID = (model["unk_id"] as? NSNumber)?.intValue ?? 1
        self.eosID = pieces.firstIndex(of: "</s>") ?? 0
        self.padID = pieces.firstIndex(of: "<pad>") ?? 65000
        let added = root["added_tokens"] as? [[String: Any]] ?? []
        self.specialIDs = Set(added.compactMap { entry in
            guard (entry["special"] as? Bool) == true else { return nil }
            return (entry["id"] as? NSNumber)?.intValue
        })
        self.unknownScore = (scores.min() ?? -100) - 10
    }

    package var endToken: Int { eosID }
    package var padToken: Int { padID }

    /// 与 HF `tokenizers` 的 `encode()` 逐 id 一致（含末尾 `</s>`）。
    package func encode(_ text: String) -> [Int] {
        var ids: [Int] = []
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            ids.append(contentsOf: segment("▁" + word))
        }
        ids.append(eosID)
        return ids
    }

    package func decode(_ ids: [Int]) -> String {
        var text = ""
        for id in ids {
            guard !specialIDs.contains(id), pieces.indices.contains(id) else { continue }
            text += pieces[id]
        }
        return text.replacingOccurrences(of: "▁", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Viterbi：在词表里找总得分最高的切分，未登录字符退化成 `<unk>`。
    private func segment(_ word: String) -> [Int] {
        let characters = Array(word)
        let count = characters.count
        guard count > 0 else { return [] }

        var best = [Float](repeating: -.greatestFiniteMagnitude, count: count + 1)
        var previous = [Int](repeating: -1, count: count + 1)
        var chosen = [Int](repeating: unknownID, count: count + 1)
        best[0] = 0

        for start in 0..<count where best[start] > -.greatestFiniteMagnitude {
            var matched = false
            for piece in byFirstCharacter[characters[start]] ?? [] {
                let length = piece.characters.count
                let end = start + length
                guard end <= count else { continue }
                var same = true
                for offset in 0..<length where characters[start + offset] != piece.characters[offset] {
                    same = false
                    break
                }
                guard same else { continue }
                matched = true
                let score = best[start] + piece.score
                if score > best[end] {
                    best[end] = score
                    previous[end] = start
                    chosen[end] = piece.id
                }
            }
            if !matched {
                let end = start + 1
                let score = best[start] + unknownScore
                if score > best[end] {
                    best[end] = score
                    previous[end] = start
                    chosen[end] = unknownID
                }
            }
        }

        var ids: [Int] = []
        var cursor = count
        while cursor > 0, previous[cursor] >= 0 {
            ids.append(chosen[cursor])
            cursor = previous[cursor]
        }
        return ids.reversed()
    }
}