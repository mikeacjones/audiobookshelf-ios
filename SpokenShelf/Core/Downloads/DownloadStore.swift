import Foundation
import Observation

@Observable
@MainActor
final class DownloadStore {
    private(set) var records: [String: DownloadRecord] = [:]
    private let directory: URL
    private let metadataURL: URL

    init(directory: URL = DownloadStore.defaultDirectory()) {
        self.directory = directory
        self.metadataURL = directory.appendingPathComponent("downloads.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.migrateLegacyIfNeeded(to: directory)
        load()
    }

    /// Downloads live under `Documents/Downloads` so they show up in the
    /// iOS Files app under "On My iPhone -> SpokenShelf". This matches the
    /// `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` Info.plist
    /// flags that actually make the folder user-visible.
    nonisolated static func defaultDirectory() -> URL {
        let fm = FileManager.default
        let docs = (try? fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return docs.appendingPathComponent("Downloads", isDirectory: true)
    }

    /// Earlier builds stored downloads under Application Support; move any
    /// leftover files + metadata into the user-visible Documents location
    /// so existing downloads survive the relocation.
    nonisolated static func migrateLegacyIfNeeded(to newDir: URL) {
        let fm = FileManager.default
        guard let support = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else { return }
        let legacy = support.appendingPathComponent("Downloads", isDirectory: true)
        guard fm.fileExists(atPath: legacy.path) else { return }
        let items = (try? fm.contentsOfDirectory(atPath: legacy.path)) ?? []
        for name in items {
            let src = legacy.appendingPathComponent(name)
            let dst = newDir.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) { continue }
            try? fm.moveItem(at: src, to: dst)
        }
        try? fm.removeItem(at: legacy)
    }

    var completed: [DownloadRecord] {
        records.values.filter { $0.status == .completed }.sorted { $0.startedAt > $1.startedAt }
    }

    var active: [DownloadRecord] {
        records.values
            .filter { $0.status == .downloading || $0.status == .queued }
            .sorted { $0.startedAt < $1.startedAt }
    }

    func record(for id: String) -> DownloadRecord? {
        records[id]
    }

    func cachedItem(for id: String) -> LibraryItem? {
        records[id]?.cachedItem
    }

    func chapters(for id: String) -> [BookChapter] {
        records[id]?.chapters ?? []
    }

    func isComplete(_ id: String) -> Bool {
        guard let rec = records[id], rec.status == .completed else { return false }
        return FileManager.default.fileExists(atPath: localURL(for: rec).path)
    }

    func localURL(for record: DownloadRecord) -> URL {
        directory.appendingPathComponent(record.fileName)
    }

    func localURL(for id: String) -> URL? {
        guard let rec = records[id], rec.status == .completed else { return nil }
        let url = localURL(for: rec)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @discardableResult
    func upsert(_ record: DownloadRecord) -> DownloadRecord {
        records[record.id] = record
        persist()
        return record
    }

    func cacheMetadata(for item: LibraryItem, chapters: [BookChapter]? = nil) {
        guard var record = records[item.id] else { return }
        record.cachedItem = item
        if let chapters {
            record.chapters = chapters
        }
        records[item.id] = record
        persist()
    }

    func cacheMetadata(for items: [LibraryItem]) {
        var changed = false
        for item in items where records[item.id] != nil {
            records[item.id]?.cachedItem = item
            changed = true
        }
        if changed { persist() }
    }

    func remove(id: String) {
        if let rec = records[id] {
            try? FileManager.default.removeItem(at: localURL(for: rec))
        }
        records.removeValue(forKey: id)
        persist()
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(Array(records.values))
            try data.write(to: metadataURL, options: .atomic)
        } catch {
            #if DEBUG
            print("[DownloadStore] persist failed: \(error)")
            #endif
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL) else { return }
        do {
            let list = try JSONDecoder().decode([DownloadRecord].self, from: data)
            records = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        } catch {
            #if DEBUG
            print("[DownloadStore] load failed: \(error)")
            #endif
        }
    }
}
