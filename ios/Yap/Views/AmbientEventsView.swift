import SwiftUI
import YapCore

/// Settings → Ambient & Meetings → Ambient Events: one line to write, and what Yap listens for.
struct AmbientEventsView: View {
    @EnvironmentObject private var model: YapAppModel
    @ObservedObject private var events = YapAmbientEventService.shared
    @ObservedObject private var notifier = YapLocalNotifier.shared
    @State private var editor = AmbientEventEditor(available: YapAmbientEventService.actions)
    @State private var suggestions: [String] = []
    @State private var isAsking = false
    @State private var isRecording = false

    var body: some View {
        Form {
            if model.settings.privacyLockEnabled {
                Section {
                    Label("Hidden while Privacy Lock is on.", systemImage: "lock").foregroundStyle(.secondary)
                } footer: {
                    Text("Only your name and sounds are listened for, and a notification doesn’t say which.")
                }
            } else {
                if let problem = events.content.problem ?? events.problem {
                    Section { Text(problem).foregroundStyle(YapTheme.danger) }
                }
                if !events.content.waiting.isEmpty { waitingSection }
                composeSection
                if !events.content.active.isEmpty { activeSection }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Ambient Events")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { events.reload() }
        .task { await notifier.refresh() }
        .sheet(isPresented: $isRecording) {
            AmbientSoundRecorderView(name: editor.line) { clear() }
        }
        .onChange(of: model.settings.privacyLockEnabled) { _, isOn in
            guard isOn else { return }
            clear()
            isRecording = false
        }
    }

    // MARK: - Writing One

    private var composeSection: some View {
        Section {
            TextField("When Pooja talks about chocolates", text: Binding(
                get: { editor.line },
                set: { line in
                    editor.write(line, with: events.compiler)
                    suggestions = []
                }))
                .submitLabel(.done)
                .onSubmit(save)
                .accessibilityLabel("What to listen for")
                .accessibilityIdentifier("ambient_events_line")

            if let rule = editor.rule {
                Text(rule.summary())
                    .font(.subheadline.weight(.medium))
                    .accessibilityLabel("alo understood: \(rule.summary())")
                    .accessibilityIdentifier("ambient_events_summary")
            } else if let problem = editor.problem, !editor.line.isEmpty {
                Text(problem.localizedDescription).font(.footnote).foregroundStyle(.secondary)
            }

            if editor.hasTerms {
                TextField("Words, separated by commas", text: $editor.terms, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Words to listen for")
                    .accessibilityIdentifier("ambient_events_words")
                if editor.kind == .topic, YapAmbientEventAppleModel.isAvailable, suggestions.isEmpty {
                    Button(isAsking ? "Thinking…" : "Suggest Related Words", action: suggest).disabled(isAsking)
                }
                ForEach(suggestions, id: \.self) { word in
                    Button {
                        editor.add(term: word)
                        suggestions.removeAll { $0 == word }
                    } label: {
                        Label(word, systemImage: "plus")
                    }
                    .accessibilityLabel("Add \(word)")
                }
            }

            if editor.rule != nil {
                Picker("Then", selection: Binding(get: { editor.actions.first ?? .notify }, set: { editor.actions = [$0] })) {
                    ForEach(choices, id: \.self) { Text(Self.title($0)).tag($0) }
                }
                if editor.kind != .sound { Toggle("Show What Was Said", isOn: $editor.includeText) }
                Button(editor.original == nil ? "Add" : "Save", action: save)
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("ambient_events_save")
                if editor.original != nil { Button("Cancel", role: .cancel, action: clear) }
            } else {
                Button(editor.needsRecording ? "Record It 3 Times" : "Record a Sound") { isRecording = true }
                    .accessibilityIdentifier("ambient_events_record")
            }
        } header: {
            Text(editor.original == nil ? "Tell Me When" : "Edit")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if editor.needsRecording { Text("alo doesn’t know that sound yet. Play it three times.") }
                Text("It’s worked out on this iPhone while Ambient Listening or a meeting is on. Who is speaking is told by voice, for people you’ve named.")
                if notifier.permission == .denied { Text("Notifications are turned off for alo.").foregroundStyle(YapTheme.danger) }
            }
        }
    }

    private var choices: [AmbientEventRule.Action] {
        YapAmbientEventService.actions.filter { editor.kind != .sound || $0 != .bookmarkMoment }
    }

    private static func title(_ action: AmbientEventRule.Action) -> String {
        switch action {
        case .liveActivityBanner: return "Quiet Notification"
        case .bookmarkMoment: return "Bookmark the Moment"
        default: return "Notify Me"
        }
    }

    private func suggest() {
        guard let rule = editor.rule else { return }
        isAsking = true
        let line = editor.line
        Task {
            let words = await YapAmbientEventAppleModel().related(to: rule.words + rule.phrases)
            isAsking = false
            if editor.line == line { suggestions = AmbientEventWords.suggestions(words, besides: editor.rule ?? rule) }
        }
    }

    private func save() {
        guard let rule = editor.rule, events.save(rule) else { return }
        YapHaptics.success()
        clear()
    }

    private func clear() {
        editor = AmbientEventEditor(available: YapAmbientEventService.actions)
        suggestions = []
    }

    // MARK: - Those There Are

    private var waitingSection: some View {
        Section("Waiting for Your Approval") {
            ForEach(events.content.waiting) { rule in
                VStack(alignment: .leading, spacing: 6) {
                    Text(rule.source).fontWeight(.semibold)
                    Text(rule.summary(maxTerms: AmbientEventRule.maxTerms)).font(.subheadline)
                    Text(events.content.approvals[rule.id] == .changed ? "Changed since you approved it" : "From \(rule.createdBy)")
                        .font(.footnote).foregroundStyle(.secondary)
                    if rule.privacy.includeText { Text("Shows what was said").font(.footnote).foregroundStyle(.secondary) }
                    HStack(spacing: 12) {
                        Button("Approve") { events.approve(rule) }.buttonStyle(.borderedProminent)
                        Button("Reject") { events.reject(rule) }.buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    .padding(.top, 4)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var activeSection: some View {
        Section("Listening For") {
            ForEach(events.content.active) { rule in
                Button {
                    guard rule.sound?.templateID == nil else { return }
                    editor = AmbientEventEditor(editing: rule, available: YapAmbientEventService.actions)
                    suggestions = []
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rule.source).foregroundStyle(YapTheme.textPrimary)
                        Text(rule.isExpired(at: Date()) ? "Expired" : rule.summary()).font(.footnote).foregroundStyle(.secondary)
                        if let sound = rule.sound, sound.templateID != nil, sound.reliabilityScore < 0.5 {
                            AmbientSoundBadge(reliability: .unreliable(reason: ""))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .swipeActions { Button("Remove", role: .destructive) { events.remove(rule) } }
                .accessibilityAction(named: "Remove") { events.remove(rule) }
            }
        }
    }
}

struct AmbientSoundBadge: View {
    let reliability: AmbientSoundReliability

    var body: some View {
        Label(reliability.badge, systemImage: reliability.isReliable ? "checkmark.circle" : "exclamationmark.triangle")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(reliability.isReliable ? YapTheme.textPrimary : YapTheme.accent)
            .accessibilityIdentifier("ambient_sound_badge")
    }
}

/// The same sound, three times, and an honest word about it.
struct AmbientSoundRecorderView: View {
    private enum Phase: Equatable {
        case ready, recording, checking
        case done(AmbientSoundEnrollment)
    }

    var onSaved: () -> Void
    @ObservedObject private var events = YapAmbientEventService.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var name: String
    @State private var clips: [[Float]] = []
    @State private var phase = Phase.ready
    @State private var problem: String?
    @State private var work: Task<Void, Never>?
    @FocusState private var isNaming: Bool

    init(name: String = "", onSaved: @escaping () -> Void) {
        self.onSaved = onSaved
        _name = State(initialValue: name)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like “Intercom buzzer”", text: $name)
                        .submitLabel(.done)
                        .focused($isNaming)
                        .accessibilityIdentifier("ambient_sound_name")
                }
                Section {
                    HStack(spacing: 10) { ForEach(0..<AmbientSoundTemplateMatcher.clipCount, id: \.self, content: slot) }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    if case .done(let enrollment) = phase {
                        VStack(alignment: .leading, spacing: 6) {
                            AmbientSoundBadge(reliability: enrollment.reliability)
                            Text(enrollment.reliability.reason ?? "alo can tell it from hiss, a fan and mains hum.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Start Over", action: startOver)
                    } else {
                        Button(action: record) {
                            Text(phase == .recording ? "Listening…" : phase == .checking ? "Checking…" : "Record \(clips.count + 1) of \(AmbientSoundTemplateMatcher.clipCount)")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .disabled(phase != .ready)
                        .accessibilityIdentifier("ambient_sound_record")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem { Text(problem).foregroundStyle(YapTheme.danger) }
                        Text("Play the same chime, bell or buzzer each time, without talking. The recordings are not kept.")
                    }
                }
            }
            .navigationTitle("Record a Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if case .done(let enrollment) = phase {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(enrollment.reliability.isReliable ? "Add" : "Add Anyway") { save(enrollment) }
                            .disabled(trimmedName.isEmpty)
                            .accessibilityIdentifier("ambient_sound_add")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { work?.cancel() }
        // Yap may listen in the background, and this must not.
        .onChange(of: scenePhase) { _, scene in if scene == .background { work?.cancel() } }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func slot(_ index: Int) -> some View {
        let isDone = index < clips.count, isNow = phase == .recording && index == clips.count
        return Image(systemName: isDone ? "checkmark" : isNow ? "waveform" : "\(index + 1).circle")
            .font(.title3.weight(.medium))
            .foregroundStyle(isNow ? YapTheme.accent : isDone ? YapTheme.textPrimary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isNow ? YapTheme.accent : .clear, lineWidth: 1.5))
            .accessibilityLabel("Recording \(index + 1): \(isDone ? "done" : isNow ? "listening" : "to do")")
    }

    private func record() {
        problem = nil
        phase = .recording
        isNaming = false
        YapHaptics.light()
        work = Task {
            let heard = await events.record()
            phase = .ready
            switch heard {
            case .failure(let error): problem = error.message
            case .success(let samples):
                guard AmbientSoundTemplateMatcher.isAudible(samples) else {
                    problem = AmbientSoundTemplateMatcher.Problem.tooQuiet(clip: clips.count + 1).localizedDescription
                    return
                }
                clips.append(samples)
                if clips.count == AmbientSoundTemplateMatcher.clipCount { await check() }
            }
        }
    }

    private func check() async {
        phase = .checking
        switch await YapAmbientEventService.enroll(clips) {
        case .success(let enrollment): phase = .done(enrollment)
        case .failure(let error):
            startOver()
            problem = error.message
        }
    }

    private func startOver() {
        clips = []
        phase = .ready
        problem = nil
    }

    private func save(_ enrollment: AmbientSoundEnrollment) {
        let rule = AmbientEventRule(source: String(trimmedName.prefix(AmbientEventRule.maxSourceLength)), kind: .sound, sound: enrollment.sound)
        guard events.save(rule, template: enrollment.template) else {
            problem = events.problem
            return
        }
        YapHaptics.success()
        onSaved()
        dismiss()
    }
}
