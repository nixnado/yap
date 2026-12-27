import CryptoKit
import Foundation
import LocalAuthentication

/// `yap event …`: lets a coding agent ask to be told when something is said or heard, and wait for it.
/// Prints JSON. What an agent adds does nothing until the user approves it in Yap.
struct MacAmbientEventCLI {
    static let usage = """
        usage: event <add|list|approve|reject|remove|wait>
          add "<what to listen for>" [--action notify|agent_wake|hook|bookmark_moment|airpods_whisper|live_activity_banner …]
              [--ttl 2h] [--cooldown <sec>] [--include-text] [--check-sound] [--created-by <agent>] [--interactive]
          list
          approve <id>        asks for Touch ID or your password
          reject <id> | remove <id>
          wait <id> [--timeout 2h]
        e.g. event add "when Pooja talks about chocolates" --action agent_wake --ttl 2h
        """

    /// What `wait` ends with.
    enum Exit {
        static let ok: Int32 = 0, failed: Int32 = 1, timedOut: Int32 = 2, ended: Int32 = 3
    }

    var store = AmbientEventRuleStore(url: Paths.ambientEvents, keys: MacAmbientEventKeys())
    var socketURL = MacAmbientEventHub.socketURL
    var isPrivacyLocked: () -> Bool = { JournalCLI.isPrivacyLocked() }
    var compiler: () -> AmbientEventRuleCompiler = { MacAmbientEventPeople.compiler() }
    /// Whether the user is there and says yes. A program cannot answer for them.
    var confirmOwner: (String) -> Bool = Self.askOwner
    var environment = ProcessInfo.processInfo.environment
    var lookSeconds = 5.0
    var now: () -> Date = { Date() }
    var out: (String) -> Void = { print($0); fflush(stdout) }
    var err: (String) -> Void = { FileHandle.standardError.write(Data(("yap-helper: " + $0 + "\n").utf8)) }

    static func run(_ arguments: [String]) -> Never { exit(MacAmbientEventCLI().run(arguments)) }

    func run(_ arguments: [String]) -> Int32 {
        let rest = Array(arguments.dropFirst())
        do {
            switch arguments.first ?? "list" {
            case "add": try add(rest)
            case "list", "ls": try list(rest)
            case "approve": try approve(try id(rest))
            case "reject":
                let id = try id(rest)
                try store.reject(id: id)
                json(["id": id, "approvalState": "rejected"])
            case "remove", "rm":
                let id = try id(rest)
                try store.remove(id: id)
                json(["id": id, "removed": true])
            case "wait": return try wait(rest)
            case "help", "--help", "-h": out(Self.usage)
            default: throw AmbientEventStoreError(Self.usage)
            }
            return Exit.ok
        } catch {
            err(error.localizedDescription)
            return Exit.failed
        }
    }

    // MARK: - Commands

    private func add(_ arguments: [String]) throws {
        var line: String?
        var options = AmbientEventRuleCompiler.Options(createdBy: environment["YAP_HOOK_ID"].map { "hook:\($0)" } ?? "cli")
        var actions: [AmbientEventRule.Action] = [], isInteractive = false
        var rest = arguments[...]
        func value(_ flag: String) throws -> String {
            guard let value = rest.popFirst(), !value.hasPrefix("--") else { throw AmbientEventStoreError("\(flag) needs a value") }
            return value
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--action":
                let raw = try value(argument)
                guard let action = AmbientEventRule.Action(rawValue: raw) else {
                    throw AmbientEventStoreError(
                        "unknown action \"\(raw)\" (\(AmbientEventRule.Action.allCases.map(\.rawValue).joined(separator: ", ")))")
                }
                if !actions.contains(action) { actions.append(action) }
            case "--ttl":
                options.timeToLive = try Self.seconds(try value(argument), argument)
            case "--cooldown":
                options.cooldownSeconds = try Self.seconds(try value(argument), argument)
            case "--created-by":
                options.createdBy = String(try value(argument).prefix(60))
            case "--check-sound": options.checksSound = true
            case "--include-text": options.includeText = true
            case "--interactive": isInteractive = true
            default:
                guard !argument.hasPrefix("--") else { throw AmbientEventStoreError("unknown option \(argument)\n\(Self.usage)") }
                guard line == nil else { throw AmbientEventStoreError("put what to listen for in quotes, as one argument") }
                line = argument
            }
        }
        guard let line else { throw AmbientEventStoreError(Self.usage) }
        // Whose voices Yap knows is not to be found out by trying.
        guard !isPrivacyLocked() else { throw AmbientEventStoreError("Privacy Lock is on. Turn it off to add an event.") }
        options.actions = actions.isEmpty ? nil : actions
        let draft = try compiler().compile(line, options: options, now: now())
        guard !draft.needsRecording else {
            throw AmbientEventStoreError("Yap has no name for that sound. Record it in Yap → Settings → Ambient → Ambient Events.")
        }
        guard draft.rule.kind == .sound || !options.checksSound else {
            throw AmbientEventStoreError("--check-sound has a model listen to a sound. What is said is checked already.")
        }
        try? store.removeOld(now: now())
        var rule = try store.addPending(draft.rule)
        var state = AmbientEventApproval.pending
        // Never for what a hook runs: nobody is there to be asked.
        if isInteractive, environment["YAP_HOOK_DEPTH"] == nil, confirmOwner("let Yap listen for “\(rule.source)”") {
            rule = try store.approve(rule)
            state = .approved
        }
        json([
            "added": true, "id": rule.id, "approvalState": state.rawValue, "summary": rule.summary(), "rule": object(rule),
            "message": state == .approved
                ? "Yap listens for it while Ambient is on."
                : "Waiting for approval in Yap → Settings → Ambient → Ambient Events. Until then it does nothing.",
        ])
    }

    private func list(_ arguments: [String]) throws {
        guard arguments.isEmpty else { throw AmbientEventStoreError(Self.usage) }
        let content = store.load(), isLocked = isPrivacyLocked(), now = now()
        var top: [String: Any] = [
            "privacyLocked": isLocked,
            "events": content.rules.map { rule -> [String: Any] in
                let state = (content.approvals[rule.id] ?? .changed).rawValue
                // What somebody listens for says enough about them.
                guard !isLocked else { return ["id": rule.id, "kind": rule.kind.rawValue, "approvalState": state] }
                var event = object(rule)
                event["approvalState"] = state
                event["summary"] = rule.summary()
                event["expired"] = rule.isExpired(at: now)
                return event
            },
        ]
        if let problem = content.problem { top["error"] = problem }
        if content.unreadable > 0 { top["unreadable"] = content.unreadable }
        json(top)
    }

    private func approve(_ id: String) throws {
        guard !isPrivacyLocked() else { throw AmbientEventStoreError("Privacy Lock is on. Turn it off to approve an event.") }
        let content = store.load()
        if let problem = content.problem { throw AmbientEventStoreError(problem) }
        guard let rule = content.rules.first(where: { $0.id == id }) else { throw AmbientEventStoreError("There is no event \(id).") }
        if content.approvals[id] != .approved {
            guard environment["YAP_HOOK_DEPTH"] == nil, confirmOwner("let Yap listen for “\(rule.source)”") else {
                throw AmbientEventStoreError("Not approved. You can also do it in Yap → Settings → Ambient → Ambient Events.")
            }
            try store.approve(rule)
        }
        json(["id": id, "approvalState": "approved", "summary": rule.summary()])
    }

    private func wait(_ arguments: [String]) throws -> Int32 {
        guard let id = arguments.first, !id.hasPrefix("--") else { throw AmbientEventStoreError("usage: event wait <id> [--timeout 2h]") }
        var seconds: Double?
        switch arguments.count {
        case 1: break
        case 3 where arguments[1] == "--timeout": seconds = try Self.seconds(arguments[2], "--timeout")
        default: throw AmbientEventStoreError("usage: event wait <id> [--timeout 2h]")
        }
        var hasSaidPending = false
        let outcome = MacAmbientEventWait.wait(for: id, seconds: seconds, socketURL: socketURL, lookSeconds: lookSeconds) {
            let content = store.load()
            if let problem = content.problem { return problem }
            guard let rule = content.rules.first(where: { $0.id == id }) else { return "There is no event \(id)." }
            if rule.isExpired(at: now()) { return "The event has expired." }
            switch content.approvals[id] {
            case .approved: return nil
            case .rejected: return "The event was turned down in Yap."
            case .pending, .changed, nil:
                if !hasSaidPending { err("waiting for approval in Yap → Settings → Ambient → Ambient Events") }
                hasSaidPending = true
                return nil
            }
        }
        switch outcome {
        case .fired(let line):
            out(line)
            return Exit.ok
        case .timedOut:
            err("timed out")
            return Exit.timedOut
        case .ended(let why):
            err(why)
            return Exit.ended
        case .notRunning:
            err("Yap is not running. Start it with `yap start`.")
            return Exit.failed
        }
    }

    // MARK: - Reading and Writing

    private func id(_ arguments: [String]) throws -> String {
        guard arguments.count == 1, AmbientEventRule.isValidID(arguments[0]) else { throw AmbientEventStoreError(Self.usage) }
        return arguments[0]
    }

    /// "90", "90s", "10m", "2h", "1d".
    static func seconds(_ raw: String, _ flag: String) throws -> Double {
        let units: [Character: Double] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400]
        let unit = raw.last.flatMap { units[$0] }
        guard let number = Double(unit == nil ? raw : String(raw.dropLast())), number.isFinite, number >= 0,
              number > 0 || flag == "--cooldown", number * (unit ?? 1) <= 366 * 86_400 else {
            throw AmbientEventStoreError("\(flag) expects a time like 90s, 10m, 2h or 1d")
        }
        return number * (unit ?? 1)
    }

    /// Without the seal, which is nobody's business, and without the numbers of a recorded sound.
    private func object(_ rule: AmbientEventRule) -> [String: Any] {
        var rule = rule
        rule.seal = nil
        rule.sound?.spectralFingerprint = []
        guard let data = try? AmbientEventRule.encoder().encode(rule) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func json(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return }
        out(String(decoding: data, as: UTF8.self))
    }

    private static func askOwner(_ reason: String) -> Bool {
        let context = LAContext(), done = DispatchSemaphore(value: 0), isOwner = LockedValue(false)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { answer, _ in
            isOwner.set(answer)
            done.signal()
        }
        done.wait()
        return isOwner.get()
    }
}

/// The key the hooks are sealed with, which is in the Keychain. The two kinds of seal are not
/// interchangeable (`AmbientEventSealer`).
struct MacAmbientEventKeys: AmbientEventKeyProviding {
    func ambientEventKey() throws -> SymmetricKey { try KeychainHookKeyProvider.shared.key() }
}

/// Whom Yap knows by voice on this Mac, and what the user is called.
enum MacAmbientEventPeople {
    static func compiler(
        entries: [SpeakerVoiceprintStore.Entry] = SpeakerVoiceprintStore.load(), config: Config = Config.load()
    ) -> AmbientEventRuleCompiler {
        let own = SpeakerVoiceprintStore.selfEntry(in: entries)
        // The names room alerts listen for, spelled as they were written.
        let names = AmbientEventText.terms([own?.name, config.resolvedCollabDisplayName, config.ambientAlertNames].compactMap { $0 }.joined(separator: ","))
        return AmbientEventRuleCompiler(
            people: entries.filter(\.hasVoiceprint).map { .init(voiceprintId: $0.id, name: $0.name, isSelf: $0.isSelfProfile) },
            ownNames: names)
    }

    static func voiceprints(_ entries: [SpeakerVoiceprintStore.Entry] = SpeakerVoiceprintStore.load()) -> [String: [Float]] {
        Dictionary(entries.filter(\.hasVoiceprint).map { ($0.id, $0.centroid) }) { first, _ in first }
    }
}
