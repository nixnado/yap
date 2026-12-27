import Foundation

/// The one line somebody types, and what Yap makes of it, for the page on the iPhone and the sheet on
/// the Mac. What the user changes by hand (the words, what to do) stays until the line itself changes.
public struct AmbientEventEditor: Equatable, Sendable {
    public private(set) var line = ""
    /// The words listened for, separated by commas.
    public var terms = ""
    public var actions: [AmbientEventRule.Action] = [.notify]
    public var includeText = false
    public private(set) var problem: AmbientEventRuleCompiler.Problem?
    /// The line names a sound Yap has no name for.
    public private(set) var needsRecording = false
    /// The rule that is being changed. Nil for a new one.
    public let original: AmbientEventRule?
    private var draft: AmbientEventRule?
    /// What this device can do. An iPhone has no hooks and no agents.
    private let available: Set<AmbientEventRule.Action>

    public init(editing original: AmbientEventRule? = nil, available: [AmbientEventRule.Action] = AmbientEventRule.Action.allCases) {
        self.original = original
        self.available = Set(available)
        guard let original else { return }
        line = original.source
        draft = original
        take(original)
    }

    private mutating func take(_ rule: AmbientEventRule) {
        terms = rule.termsLine
        actions = rule.actions.filter(available.contains)
        if actions.isEmpty { actions = [.notify] }
        includeText = rule.privacy.includeText
    }

    public mutating func write(_ line: String, with compiler: AmbientEventRuleCompiler, now: Date = Date()) {
        guard line != self.line else { return }
        self.line = line
        draft = nil
        problem = nil
        needsRecording = false
        do {
            let made = try compiler.compile(line, options: .init(includeText: includeText), now: now)
            needsRecording = made.needsRecording
            draft = made.rule
            take(made.rule)
        } catch {
            problem = error as? AmbientEventRuleCompiler.Problem ?? .notUnderstood
        }
    }

    public var kind: AmbientEventRule.Kind? { draft?.kind }
    public var hasTerms: Bool { draft.map { $0.kind != .sound && !($0.words + $0.phrases).isEmpty } ?? false }

    public mutating func add(term: String) { terms += (terms.trimmingCharacters(in: .whitespaces).isEmpty ? "" : ", ") + term }

    /// Ready to be saved, or nil when something is missing.
    public var rule: AmbientEventRule? {
        guard var rule = draft, !needsRecording else { return nil }
        if hasTerms {
            rule.setTerms(terms)
            // With no word left it would be about anything they say.
            guard !(rule.words + rule.phrases).isEmpty else { return nil }
        }
        rule.actions = actions
        rule.privacy.includeText = includeText
        if let original {
            rule.id = original.id
            rule.createdBy = original.createdBy
        }
        return rule.problem == nil ? rule : nil
    }
}
