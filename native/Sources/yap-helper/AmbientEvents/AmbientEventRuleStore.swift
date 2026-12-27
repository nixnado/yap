import CryptoKit
import Darwin
import Foundation

public struct AmbientEventStoreError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// What the file says. With `problem` set nothing in it runs, and nobody writes over it.
public struct AmbientEventStoreContent: Equatable, Sendable {
    public var rules: [AmbientEventRule] = []
    public var approvals: [String: AmbientEventApproval] = [:]
    public var templates: [AmbientSoundTemplate] = []
    public var problem: String?
    /// Entries nobody can read. They stay in the file and never run.
    public var unreadable = 0

    public init() {}

    public var active: [AmbientEventRule] { rules.filter { approvals[$0.id] == .approved } }
    /// Waiting for the user: new ones, and those that were changed behind their back.
    public var waiting: [AmbientEventRule] { rules.filter { approvals[$0.id] == .pending || approvals[$0.id] == .changed } }
}

/// The rules and the recorded sounds, in one file only this user can read. The app and the `yap`
/// command both write it: one at a time, and always all of it at once.
public struct AmbientEventRuleStore: Sendable {
    static let fileVersion = 1
    public let url: URL
    private let sealer: AmbientEventSealer

    public init(url: URL, keys: any AmbientEventKeyProviding) {
        self.url = url
        sealer = AmbientEventSealer(keys: keys)
    }

    // MARK: Reading

    public func load() -> AmbientEventStoreContent {
        do { return content(try read()) } catch {
            var content = AmbientEventStoreContent()
            content.problem = (error as? AmbientEventStoreError)?.message ?? "The rules could not be read."
            return content
        }
    }

    private struct Raw {
        var rules: [AmbientEventRule] = []
        var templates: [AmbientSoundTemplate] = []
        /// As they were, for writing back.
        var unreadable: [Any] = []
        var unreadableTemplates: [Any] = []
    }

    private func content(_ raw: Raw) -> AmbientEventStoreContent {
        var content = AmbientEventStoreContent()
        content.rules = raw.rules
        content.templates = raw.templates
        content.unreadable = raw.unreadable.count
        for rule in raw.rules { content.approvals[rule.id] = sealer.approval(of: rule) }
        return content
    }

    private func read() throws -> Raw {
        let name = url.lastPathComponent
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            guard errno == ENOENT else { throw AmbientEventStoreError("\(name) could not be read.") }
            return Raw()
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() else {
            throw AmbientEventStoreError("\(name) is not a file of this user.")
        }
        guard info.st_mode & 0o077 == 0 else {
            throw AmbientEventStoreError("\(name) is open to other users. Run: chmod 600 \(url.path)")
        }
        guard let data = FileManager.default.contents(atPath: url.path) else { throw AmbientEventStoreError("\(name) could not be read.") }
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let version = top["version"] as? Int else {
            throw AmbientEventStoreError("\(name) is damaged.")
        }
        guard version <= Self.fileVersion else { throw AmbientEventStoreError("\(name) was written by a newer Yap.") }
        guard let rules = (top["rules"] ?? []) as? [Any], let sounds = (top["sounds"] ?? []) as? [Any] else {
            throw AmbientEventStoreError("\(name) is damaged.")
        }
        func each<T: Decodable>(_ list: [Any], _ type: T.Type, isNew: (T) -> Bool) -> (good: [T], bad: [Any]) {
            var good: [T] = [], bad: [Any] = []
            for item in list {
                if let object = item as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: object),
                   let value = try? AmbientEventRule.decoder().decode(T.self, from: data), isNew(value) { good.append(value) } else { bad.append(item) }
            }
            return (good, bad)
        }
        var seen = Set<String>(), seenSounds = Set<String>()
        let read = each(rules, AmbientEventRule.self) { seen.insert($0.id).inserted }
        let heard = each(sounds, AmbientSoundTemplate.self) { $0.isIntact && seenSounds.insert($0.id).inserted }
        return Raw(rules: read.good, templates: heard.good, unreadable: read.bad, unreadableTemplates: heard.bad)
    }

    // MARK: Writing

    /// Saves it as something the user has yet to approve, whatever it says of itself.
    @discardableResult
    public func addPending(_ rule: AmbientEventRule, template: AmbientSoundTemplate? = nil) throws -> AmbientEventRule {
        var rule = rule
        rule.approvalState = .pending
        rule.seal = nil
        try put(rule, template)
        return rule
    }

    /// Saves it as approved. Only for what the user did in Yap, or proved to be there for.
    @discardableResult
    public func saveApproved(_ rule: AmbientEventRule, template: AmbientSoundTemplate? = nil) throws -> AmbientEventRule {
        let rule = try sealer.approved(rule)
        try put(rule, template)
        return rule
    }

    /// Approves the rule the user was shown. One that has changed since is not the one they said yes to.
    @discardableResult
    public func approve(_ shown: AmbientEventRule) throws -> AmbientEventRule {
        try change { raw in
            guard let index = raw.rules.firstIndex(where: { $0.id == shown.id }) else { throw AmbientEventStoreError("There is no event \(shown.id).") }
            guard raw.rules[index] == shown else { throw AmbientEventStoreError("The event was changed in the meantime. Look at it again.") }
            raw.rules[index] = try sealer.approved(shown)
            return raw.rules[index]
        }
    }

    public func reject(id: String) throws {
        try change { raw in
            guard let index = raw.rules.firstIndex(where: { $0.id == id }) else { throw AmbientEventStoreError("There is no event \(id).") }
            raw.rules[index].approvalState = .rejected
            raw.rules[index].seal = nil
        }
    }

    public func remove(id: String) throws {
        try change { raw in
            guard raw.rules.contains(where: { $0.id == id }) else { throw AmbientEventStoreError("There is no event \(id).") }
            raw.rules.removeAll { $0.id == id }
        }
    }

    /// Those that ran out more than a day ago, and those that were turned down a week ago: until then
    /// whoever asked can find out what became of it.
    public func removeOld(now: Date = Date()) throws {
        func isOld(_ rule: AmbientEventRule) -> Bool {
            rule.isExpired(at: now.addingTimeInterval(-86_400))
                || (rule.approvalState == .rejected && rule.createdAt < now.addingTimeInterval(-7 * 86_400))
        }
        guard load().rules.contains(where: isOld) else { return }
        try change { $0.rules.removeAll(where: isOld) }
    }

    private func put(_ rule: AmbientEventRule, _ template: AmbientSoundTemplate?) throws {
        if let problem = rule.problem { throw AmbientEventStoreError("That can’t be saved: \(problem).") }
        try change { raw in
            if let index = raw.rules.firstIndex(where: { $0.id == rule.id }) { raw.rules[index] = rule } else { raw.rules.append(rule) }
            if let template, !raw.templates.contains(where: { $0.id == template.id }) { raw.templates.append(template) }
            if let id = rule.sound?.templateID, !raw.templates.contains(where: { $0.id == id }) {
                throw AmbientEventStoreError("The recording of that sound is missing.")
            }
        }
    }

    private func change<T>(_ body: (inout Raw) throws -> T) throws -> T {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try locked {
            var raw = try read()
            let result = try body(&raw)
            let used = Set(raw.rules.compactMap { $0.sound?.templateID })
            // While a rule is there that nobody can read, a sound without one may be its.
            if raw.unreadable.isEmpty { raw.templates.removeAll { !used.contains($0.id) } }
            try write(raw)
            return result
        }
    }

    private func write(_ raw: Raw) throws {
        func objects<T: Encodable>(_ values: [T]) throws -> [Any] {
            try values.map { try JSONSerialization.jsonObject(with: AmbientEventRule.encoder().encode($0)) }
        }
        let top: [String: Any] = [
            "version": Self.fileVersion,
            "rules": try objects(raw.rules) + raw.unreadable,
            "sounds": try objects(raw.templates) + raw.unreadableTemplates,
        ]
        let data = try JSONSerialization.data(withJSONObject: top, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw AmbientEventStoreError("The rules could not be saved.")
        }
        guard rename(temporary.path, url.path) == 0 else {
            unlink(temporary.path)
            throw AmbientEventStoreError("The rules could not be saved.")
        }
    }

    /// Held on a file of its own that is never removed, so that everybody waits for the same one.
    private func locked<T>(_ body: () throws -> T) throws -> T {
        let path = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).lock").path
        var descriptor: Int32 = -1
        // Of several processes that create it at once, APFS can turn some away with ENOENT.
        for _ in 0..<20 where descriptor < 0 {
            descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            if descriptor < 0 {
                guard errno == ENOENT || errno == EINTR else { break }
                usleep(2_000)
            }
        }
        guard descriptor >= 0 else { throw AmbientEventStoreError("The rules could not be saved.") }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw AmbientEventStoreError("The rules could not be saved.") }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}
