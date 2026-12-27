import SwiftUI

/// Settings → Ambient → Alerts & Suggestions: one line, and a sheet behind it.
struct MacAmbientEventSettingsRow: View {
    @ObservedObject var desk: MacAmbientEventDesk
    @State private var isOpen = false

    var body: some View {
        LabeledContent {
            Button(desk.content.waiting.isEmpty ? "Edit…" : "Review…") { isOpen = true }
                .buttonStyle(MatteButtonStyle(prominent: !desk.content.waiting.isEmpty))
        } label: {
            Text("Ambient Events")
            Text(summary)
        }
        .sheet(isPresented: $isOpen) { MacAmbientEventSheet(desk: desk) { isOpen = false } }
    }

    private var summary: String {
        let waiting = desk.content.waiting.count, active = desk.content.active.count
        if desk.content.problem != nil { return "Paused. The file with your events needs attention." }
        if waiting > 0 { return waiting == 1 ? "1 is waiting for your approval." : "\(waiting) are waiting for your approval." }
        if active > 0 { return active == 1 ? "Listening for 1 thing." : "Listening for \(active) things." }
        return "Be told when somebody talks about something, or a sound is heard."
    }
}

struct MacAmbientEventSheet: View {
    @ObservedObject var desk: MacAmbientEventDesk
    var onDone: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var editor = AmbientEventEditor()
    @State private var suggestions: [String] = []
    @State private var isAsking = false
    @State private var isRecordingSound = false
    @FocusState private var isWriting: Bool

    /// For previews: a line that is typed already.
    init(desk: MacAmbientEventDesk, line: String = "", suggestions: [String] = [], onDone: @escaping () -> Void) {
        self.desk = desk
        self.onDone = onDone
        var editor = AmbientEventEditor()
        editor.write(line, with: desk.compiler)
        _editor = State(initialValue: editor)
        _suggestions = State(initialValue: suggestions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ambient Events").font(.system(size: 14, weight: .semibold))
                    Text("Say what to listen for. It all happens on this Mac, while Ambient is on.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button("Done", action: onDone).buttonStyle(MatteButtonStyle())
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Rectangle().fill(Surface.faintHairline(scheme)).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let problem = desk.content.problem ?? desk.problem {
                        Text(problem).font(.system(size: 11.5)).foregroundStyle(Palette.accent).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if desk.isLocked {
                        Text("Privacy Lock or the Ambient Vault is on: only your name and sounds are listened for.")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !desk.content.waiting.isEmpty { section("Waiting for your approval", desk.content.waiting, row: pending) }
                    compose
                    if !desk.content.active.isEmpty { section("Listening for", desk.content.active, row: active) }
                }
                .padding(18)
            }
        }
        .frame(width: 540, height: 480)
        .background(Palette.paper(scheme).opacity(scheme == .dark ? 1 : 0.6))
        .onAppear { desk.opened() }
        .sheet(isPresented: $isRecordingSound) {
            MacAmbientSoundSheet(desk: desk, name: editor.line) { didSave in
                isRecordingSound = false
                if didSave { clear() }
            }
        }
    }

    // MARK: - Writing One

    private var compose: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("When Pooja talks about chocolates", text: Binding(
                get: { editor.line },
                set: { line in
                    editor.write(line, with: desk.compiler)
                    suggestions = []
                }))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($isWriting)
                .onSubmit(save)
                .accessibilityLabel("What to listen for")

            if let rule = editor.rule {
                Text(rule.summary())
                    .font(.system(size: 12.5, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("alo understood: \(rule.summary())")
            } else if editor.needsRecording {
                Text("alo doesn’t know that sound yet. Record it three times.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            } else if let problem = editor.problem, !editor.line.isEmpty {
                Text(problem.localizedDescription).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if editor.hasTerms { words }

            HStack(spacing: 10) {
                if editor.kind != nil, !editor.needsRecording {
                    Picker("Then", selection: action) {
                        ForEach(choices, id: \.self) { Text(Self.title($0)).tag($0) }
                    }
                    .fixedSize()
                    if editor.kind != .sound {
                        Toggle("Include what was said", isOn: $editor.includeText)
                            .toggleStyle(.checkbox)
                            .help("Puts the sentence into the notification, and into what an agent or a hook gets.")
                    }
                }
                Spacer(minLength: 0)
                if editor.original != nil { Button("Cancel", action: clear).buttonStyle(MatteButtonStyle()) }
                if editor.rule != nil {
                    Button(editor.original == nil ? "Add" : "Save", action: save).buttonStyle(MatteButtonStyle(prominent: true))
                } else {
                    Button("Record a Sound…") { isRecordingSound = true }.buttonStyle(MatteButtonStyle(prominent: editor.needsRecording))
                }
            }
            .font(.system(size: 12))
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TextField("Words, separated by commas", text: $editor.terms)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .accessibilityLabel("Words to listen for")
                if editor.kind == .topic {
                    Button(isAsking ? "Thinking…" : "Suggest", action: suggest)
                        .buttonStyle(MatteButtonStyle())
                        .disabled(isAsking)
                        .help("Related words from the model on this Mac. Only those you pick are added.")
                }
            }
            if !suggestions.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(suggestions, id: \.self) { word in
                        Button("+ \(word)") {
                            editor.add(term: word)
                            suggestions.removeAll { $0 == word }
                        }
                        .buttonStyle(ChipButtonStyle(selected: false))
                        .accessibilityLabel("Add \(word)")
                    }
                }
            }
        }
    }

    private var choices: [AmbientEventRule.Action] {
        let all: [AmbientEventRule.Action] = [.notify, .liveActivityBanner, .bookmarkMoment, .airpodsWhisper, .agentWake, .hook]
        return editor.kind == .sound ? all.filter { $0 != .bookmarkMoment } : all
    }

    /// One thing to do. A line that says two, "bookmark it and notify me", keeps both until it is changed here.
    private var action: Binding<AmbientEventRule.Action> {
        Binding(get: { editor.actions.first ?? .notify }, set: { editor.actions = [$0] })
    }

    static func title(_ action: AmbientEventRule.Action) -> String {
        switch action {
        case .notify: return "Notify me"
        case .liveActivityBanner: return "Show a banner"
        case .bookmarkMoment: return "Bookmark the moment"
        case .airpodsWhisper: return "Whisper in my headphones"
        case .agentWake: return "Wake a waiting agent"
        case .hook: return "Run my hooks"
        }
    }

    private func suggest() {
        guard let rule = editor.rule else { return }
        isAsking = true
        let line = editor.line
        Task {
            let found = AmbientEventWords.suggestions(await MacAmbientEventModel.related(to: rule.words + rule.phrases), besides: editor.rule ?? rule)
            isAsking = false
            if editor.line == line { suggestions = found }
        }
    }

    private func save() {
        guard let rule = editor.rule, desk.save(rule) else { return }
        clear()
    }

    private func clear() {
        editor = AmbientEventEditor()
        suggestions = []
    }

    // MARK: - Those There Are

    private func section(
        _ title: String, _ rules: [AmbientEventRule], @ViewBuilder row: @escaping (AmbientEventRule) -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(rules) { rule in
                    if rule.id != rules.first?.id { Rectangle().fill(Surface.faintHairline(scheme)).frame(height: 0.5) }
                    row(rule).padding(.horizontal, 12).padding(.vertical, 9)
                }
            }
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Surface.card(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Surface.hairline(scheme), lineWidth: 0.5))
        }
    }

    /// Everything it will do is on the card: that is what is being said yes to.
    private func pending(_ rule: AmbientEventRule) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(rule.source).font(.system(size: 12.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(rule.summary(maxTerms: AmbientEventRule.maxTerms)).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            Text(Self.details(rule, isChanged: desk.content.approvals[rule.id] == .changed))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Approve") { desk.approve(rule) }.buttonStyle(MatteButtonStyle(prominent: true))
                Button("Reject") { desk.reject(rule) }.buttonStyle(MatteButtonStyle())
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func details(_ rule: AmbientEventRule, isChanged: Bool, now: Date = Date()) -> String {
        var parts = [isChanged ? "Changed since you approved it" : "From \(rule.createdBy)"]
        if rule.privacy.includeText { parts.append("gets what was said") }
        if let expiry = rule.expiresAt {
            parts.append(expiry <= now ? "expired" : "until " + expiry.formatted(date: .abbreviated, time: .shortened))
        }
        if rule.cooldownSeconds >= 1 { parts.append("at most every \(Int(rule.cooldownSeconds)) s") }
        return parts.joined(separator: " · ")
    }

    private func active(_ rule: AmbientEventRule) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.source).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                HStack(spacing: 6) {
                    Text(rule.isExpired(at: Date()) ? "Expired" : rule.summary()).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    if let sound = rule.sound, sound.templateID != nil, sound.reliabilityScore < 0.5 {
                        MacAmbientSoundBadge(reliability: .unreliable(reason: ""))
                    }
                }
            }
            Spacer(minLength: 8)
            if rule.sound?.templateID == nil {
                Button("Edit") {
                    editor = AmbientEventEditor(editing: rule)
                    suggestions = []
                    isWriting = true
                }
                .buttonStyle(QuietButtonStyle()).font(.system(size: 11.5))
            }
            Button("Remove") { desk.remove(rule) }
                .buttonStyle(QuietButtonStyle()).font(.system(size: 11.5)).foregroundStyle(.secondary)
                .accessibilityLabel("Remove \(rule.source)")
        }
    }
}

struct MacAmbientSoundBadge: View {
    let reliability: AmbientSoundReliability
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(reliability.badge)
            .onOneLine()
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(reliability.isReliable ? Palette.ink(scheme).opacity(0.75) : Palette.accent)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(Capsule().fill(reliability.isReliable ? Surface.control(scheme) : Palette.accent.opacity(scheme == .dark ? 0.18 : 0.12)))
    }
}

/// The same sound, three times, and an honest word about it.
struct MacAmbientSoundSheet: View {
    enum Phase: Equatable {
        case ready, recording, checking
        case done(AmbientSoundEnrollment)
    }

    @ObservedObject var desk: MacAmbientEventDesk
    var onClose: (_ didSave: Bool) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var name: String
    @State private var clips: [[Float]]
    @State private var phase: Phase
    @State private var problem: String?

    init(
        desk: MacAmbientEventDesk, name: String = "", clips: [[Float]] = [], phase: Phase = .ready, onClose: @escaping (Bool) -> Void
    ) {
        self.desk = desk
        self.onClose = onClose
        _name = State(initialValue: name)
        _clips = State(initialValue: clips)
        _phase = State(initialValue: phase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Record a Sound").font(.system(size: 14, weight: .semibold))
                Text("Play the same chime, bell or buzzer three times, without talking. The recordings are not kept.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextField("Name, like “Intercom buzzer”", text: $name).textFieldStyle(.roundedBorder).font(.system(size: 12.5))
            HStack(spacing: 8) {
                ForEach(0..<AmbientSoundTemplateMatcher.clipCount, id: \.self) { index in slot(index) }
            }
            result
            HStack {
                if !clips.isEmpty, phase != .recording, phase != .checking {
                    Button("Start Over") {
                        clips = []
                        phase = .ready
                        problem = nil
                    }
                    .buttonStyle(QuietButtonStyle()).font(.system(size: 12))
                }
                Spacer()
                Button("Cancel") { close(false) }.buttonStyle(MatteButtonStyle())
                if case .done(let enrollment) = phase {
                    Button(enrollment.reliability.isReliable ? "Add" : "Add Anyway") { save(enrollment) }
                        .buttonStyle(MatteButtonStyle(prominent: true))
                        .disabled(trimmedName.isEmpty)
                } else {
                    Button(phase == .recording ? "Listening…" : clips.isEmpty ? "Record" : "Record Again", action: record)
                        .buttonStyle(MatteButtonStyle(prominent: true))
                        .disabled(phase != .ready)
                }
            }
        }
        .padding(18)
        .frame(width: 400)
        .background(Palette.paper(scheme).opacity(scheme == .dark ? 1 : 0.6))
        .onDisappear { if phase == .recording { desk.stopRecording() } }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func slot(_ index: Int) -> some View {
        let isDone = index < clips.count, isNow = phase == .recording && index == clips.count
        return Image(systemName: isDone ? "checkmark" : isNow ? "waveform" : "\(index + 1).circle")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(isNow ? Palette.accent : isDone ? Palette.ink(scheme) : Palette.ink(scheme).opacity(0.35))
            .frame(maxWidth: .infinity).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Surface.control(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isNow ? Palette.accent : Surface.hairline(scheme), lineWidth: isNow ? 1 : 0.5))
            .accessibilityLabel("Recording \(index + 1): \(isDone ? "done" : isNow ? "listening" : "to do")")
    }

    @ViewBuilder private var result: some View {
        if phase == .checking {
            Text("Checking how well alo can tell it apart…").font(.system(size: 11.5)).foregroundStyle(.secondary)
        } else if case .done(let enrollment) = phase {
            VStack(alignment: .leading, spacing: 5) {
                MacAmbientSoundBadge(reliability: enrollment.reliability)
                Text(enrollment.reliability.reason ?? "alo can tell it from hiss, a fan and mains hum.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if let problem {
            Text(problem).font(.system(size: 11.5)).foregroundStyle(Palette.accent).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func record() {
        problem = nil
        phase = .recording
        desk.record { heard in
            guard phase == .recording else { return }
            phase = .ready
            switch heard {
            case .failure(let error): problem = error.message
            case .success(let samples):
                guard AmbientSoundTemplateMatcher.isAudible(samples) else {
                    problem = AmbientSoundTemplateMatcher.Problem.tooQuiet(clip: clips.count + 1).localizedDescription
                    return
                }
                clips.append(samples)
                if clips.count == AmbientSoundTemplateMatcher.clipCount { check() }
            }
        }
    }

    private func check() {
        phase = .checking
        Task {
            switch await MacAmbientEventDesk.enroll(clips) {
            case .success(let enrollment): phase = .done(enrollment)
            case .failure(let error):
                problem = error.message
                clips = []
                phase = .ready
            }
        }
    }

    private func save(_ enrollment: AmbientSoundEnrollment) {
        let rule = AmbientEventRule(source: String(trimmedName.prefix(AmbientEventRule.maxSourceLength)), kind: .sound, sound: enrollment.sound)
        if desk.save(rule, template: enrollment.template) { close(true) } else { problem = desk.problem }
    }

    private func close(_ didSave: Bool) {
        if phase == .recording { desk.stopRecording() }
        phase = .ready
        onClose(didSave)
    }
}
