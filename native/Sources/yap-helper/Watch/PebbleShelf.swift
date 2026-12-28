import Foundation

/// A watchface or an app that was put on the watch from here.
public struct PebbleShelfItem: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let maker: String
    public let isWatchface: Bool
}

/// The files of what was installed. A watch has room for the names of many apps and for the files of a few: it asks
/// for one again when it is opened, and it cannot say what is on it. So this is the list.
public final class PebbleShelf: @unchecked Sendable {
    public enum Failure: Error, Equatable, Sendable { case notSaved }
    public static let limit = 50

    private let folder: URL
    private let lock = NSLock()

    /// - Parameter folder: in the app's own container, where no extension can look.
    public init(folder: URL) { self.folder = folder }

    private var list: URL { folder.appendingPathComponent("apps.json") }
    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".pbw") }

    public var items: [PebbleShelfItem] { lock.withLock { read() } }

    /// Total on-disk size in bytes of all installed `.pbw` packages held for this watch.
    public var totalBytes: Int {
        lock.withLock {
            read().reduce(0) { sum, item in
                let size = (try? file(item.id).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return sum + max(0, size)
            }
        }
    }

    private func read() -> [PebbleShelfItem] {
        (try? Data(contentsOf: list)).flatMap { try? JSONDecoder().decode([PebbleShelfItem].self, from: $0) } ?? []
    }

    func data(_ id: UUID) -> Data? { try? Data(contentsOf: file(id)) }

    func add(_ header: PebbleAppHeader, file data: Data) throws {
        try lock.withLock {
            var items = read().filter { $0.id != header.id }
            items.insert(PebbleShelfItem(id: header.id, name: header.name, maker: header.maker, isWatchface: header.isWatchface), at: 0)
            guard items.count <= Self.limit else { throw Failure.notSaved }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file(header.id), options: Self.options)
                try JSONEncoder().encode(items).write(to: list, options: Self.options)
            } catch { throw Failure.notSaved }
        }
    }

    func remove(_ id: UUID) {
        lock.withLock {
            let items = read().filter { $0.id != id }
            if let data = try? JSONEncoder().encode(items) { try? data.write(to: list, options: Self.options) }
            try? FileManager.default.removeItem(at: file(id))
        }
    }

    func reorder(_ ids: [UUID]) {
        lock.withLock {
            let existing = read()
            let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
            var ordered: [PebbleShelfItem] = []
            var seen = Set<UUID>()
            for id in ids where seen.insert(id).inserted {
                if let item = byID[id] { ordered.append(item) }
            }
            for item in existing where seen.insert(item.id).inserted {
                ordered.append(item)
            }
            if let data = try? JSONEncoder().encode(ordered) { try? data.write(to: list, options: Self.options) }
        }
    }

    /// With the watch goes what was on it.
    func removeAll() { lock.withLock { try? FileManager.default.removeItem(at: folder) } }

    #if os(iOS)
    /// The watch may ask while this iPhone is in a pocket.
    private static let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
    private static let options: Data.WritingOptions = [.atomic]
    #endif
}
