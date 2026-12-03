import Foundation
import Observation

/// 人物笔记：挂在稳定业务键上，不挂自增 id。
/// 资料库重建会重排 `actresses.id`，用 `AtlasPerson.stableKey` 才能对上同一个人。
struct AtlasNote: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let personKey: String
    var text: String
    var tags: [String]
    let createdAt: Date
    var updatedAt: Date
}

@MainActor
@Observable
final class AtlasNotesStore {
    static let shared = AtlasNotesStore()

    private(set) var notesByKey: [String: [AtlasNote]] = [:]

    private init() {
        load()
    }

    func notes(for personKey: String) -> [AtlasNote] {
        notesByKey[personKey] ?? []
    }

    var totalCount: Int {
        notesByKey.values.reduce(0) { $0 + $1.count }
    }

    func recentNotes(limit: Int = 3) -> [AtlasNote] {
        notesByKey.values
            .flatMap { $0 }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    @discardableResult
    func add(text: String, tags: [String] = [], for personKey: String) -> AtlasNote? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let now = Date()
        let note = AtlasNote(id: UUID().uuidString,
                             personKey: personKey,
                             text: trimmed,
                             tags: normalized(tags),
                             createdAt: now,
                             updatedAt: now)
        notesByKey[personKey, default: []].insert(note, at: 0)
        persist()
        return note
    }

    func update(_ note: AtlasNote, text: String, tags: [String]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var list = notesByKey[note.personKey],
              let index = list.firstIndex(where: { $0.id == note.id }) else { return }
        list[index].text = trimmed
        list[index].tags = normalized(tags)
        list[index].updatedAt = Date()
        notesByKey[note.personKey] = list
        persist()
    }

    func delete(_ note: AtlasNote) {
        guard var list = notesByKey[note.personKey] else { return }
        list.removeAll { $0.id == note.id }
        notesByKey[note.personKey] = list.isEmpty ? nil : list
        persist()
    }

    private func normalized(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? JSONDecoder().decode([String: [AtlasNote]].self, from: data) else {
            return
        }
        notesByKey = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(notesByKey) else { return }
        let url = Self.fileURL
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Luma/atlas-notes.json")
    }
}