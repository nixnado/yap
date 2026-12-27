import Accelerate
import CoreAudio
import Foundation

/// Hands what Ambient hears on this Mac to the engine: the turns of a finished stretch of transcript,
/// and the microphone for sounds. Nothing runs while there is no approved rule.
///
/// What is read live goes to `hearLive`: the same words in the finished transcript a minute later are
/// taken for what they are, and fire nothing twice.
final class MacAmbientEventRuntime: @unchecked Sendable {
    private struct Signature: Equatable {
        var events: Date?
        var voices: Date?
    }

    let store: AmbientEventRuleStore
    let engine: AmbientEventEngine
    private let privacy: @Sendable () -> AmbientEventPrivacy
    private let voiceprints: @Sendable () -> [String: [Float]]
    private let voiceprintsURL: URL
    private let headphones: @Sendable () -> Bool?
    private let listen: @Sendable ([Float]) -> AmbientSoundFeatures?
    private let unload: @Sendable () -> Void
    private let onContent: @Sendable (AmbientEventStoreContent) -> Void

    /// Told whenever the rules are read whether the microphone is worth reading live for them
    /// (`hearLive`). Set before `start`. Any thread.
    var onLiveWordsWanted: @Sendable (Bool) -> Void = { _ in }

    private let lock = NSLock()
    private var signature: Signature?
    private var epoch = 0
    private var seen: [String: Set<String>] = [:]
    private var seenOrder: [String] = []
    private var knownHeadphones: (on: Bool?, at: Date)?
    private var asksHeadphones = false
    private let turns: AsyncStream<@Sendable () async -> Void>.Continuation
    private var worker: Task<Void, Never>?
    private var watcher: DispatchSourceFileSystemObject?

    private let soundQueue = DispatchQueue(label: "yap.ambient-events.sound", qos: .utility)
    /// Only on the thread of the microphone.
    private var ring: [Float] = []
    private var sinceLook = 0
    private var lastChunkAt = 0.0
    private var isListening = false
    /// Only on `soundQueue`.
    private var lastSoundAt = 0.0

    init(
        store: AmbientEventRuleStore, judge: any AmbientEventJudge, privacy: @escaping @Sendable () -> AmbientEventPrivacy,
        voiceprints: @escaping @Sendable () -> [String: [Float]] = { MacAmbientEventPeople.voiceprints() },
        voiceprintsURL: URL = SpeakerVoiceprintStore.fileURL(),
        headphones: @escaping @Sendable () -> Bool? = { MacAmbientEventHeadphones.areOn() },
        listen: @escaping @Sendable ([Float]) -> AmbientSoundFeatures? = { MacAmbientEventRuntime.detector.features(samples16k: $0) },
        unload: @escaping @Sendable () -> Void = { MacAmbientEventRuntime.detector.unload() },
        onContent: @escaping @Sendable (AmbientEventStoreContent) -> Void = { _ in }, deliver: @escaping AmbientEventEngine.Deliver
    ) {
        self.store = store
        self.privacy = privacy
        self.voiceprints = voiceprints
        self.voiceprintsURL = voiceprintsURL
        self.headphones = headphones
        self.listen = listen
        self.unload = unload
        self.onContent = onContent
        engine = AmbientEventEngine(
            judge: judge, privacy: privacy,
            // The file as it is now: what was removed or changed a second ago does nothing any more.
            isStillApproved: { rule in
                let content = store.load()
                return content.approvals[rule.id] == .approved && content.rules.contains(rule)
            },
            deliver: deliver)
        let (stream, turns) = AsyncStream.makeStream(of: (@Sendable () async -> Void).self, bufferingPolicy: .bufferingNewest(64))
        self.turns = turns
        worker = Task.detached(priority: .utility) { for await work in stream { await work() } }
    }

    deinit {
        turns.finish()
        watcher?.cancel()
    }

    /// Off the Neural Engine, which is dictation's, and not the one room alerts use: each lets go of
    /// its own when it is done.
    static let detector = MeetingSoundEventDetector(computeUnits: .cpuOnly)

    // MARK: - Rules

    /// Follows the file, which the `yap` command writes too.
    func start() {
        reload()
        let folder = store.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: soundQueue)
        source.setEventHandler { [weak self] in self?.reloadIfChanged() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    private func currentSignature() -> Signature {
        func changed(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
        return Signature(events: changed(store.url), voices: changed(voiceprintsURL))
    }

    private func reloadIfChanged() {
        let now = currentSignature()
        if lock.withLock({ signature != now }) { reload() }
    }

    func reload() {
        let signature = currentSignature(), content = store.load(), active = content.active
        // Whose voice is whose is only read when somebody asks for one.
        let voices = active.contains { $0.speaker != nil } ? voiceprints() : [:]
        engine.update(AmbientEventMatcher(
            rules: active, voiceprints: voices, templates: content.templates, meaning: MacAmbientEventMeaning(), nameCall: Self.nameCall))
        lock.withLock {
            self.signature = signature
            asksHeadphones = active.contains { $0.when.headphones != nil }
        }
        onLiveWordsWanted(engine.listensForLiveWords)
        onContent(content)
    }

    /// "Hey Raj" and not "I told Raj", as the room alerts tell them apart.
    static let nameCall: AmbientEventMatcher.NameCall = { text, names in
        let targets = AmbientNameCallout.targets(for: names)
        guard let hit = AmbientNameCallout.hits(in: text, targets: targets).first(where: AmbientNameCallout.isCall) else { return nil }
        return names.first { AmbientNameCallout.fold($0) == hit.name } ?? hit.name
    }

    // MARK: - What Is Said

    /// Something was locked, muted or forgotten: what is still being looked at comes to nothing.
    func privacyClosed() { lock.withLock { epoch += 1 } }

    private func pass(_ isWanted: @escaping @Sendable () -> Bool) -> @Sendable () -> Bool {
        let started = lock.withLock { epoch }
        return { [weak self] in
            guard let self, self.lock.withLock({ self.epoch == started }) else { return false }
            return isWanted()
        }
    }

    /// - Parameters:
    ///   - since: in seconds of the episode. What ended before it was here before.
    ///   - isSealed: the conversation is encrypted with the Vault.
    func hear(
        _ doc: MeetingTranscriptDocument, since: Double, isSealed: Bool, isWanted: @escaping @Sendable () -> Bool
    ) {
        reloadIfChanged()
        guard engine.hasRules, let began = PageLoading.parseISO8601Date(doc.createdAt) else { return }
        let speakers = Dictionary(doc.speakers.map { ($0.id, $0) }) { first, _ in first }
        for turn in doc.segments.sorted(by: { $0.start < $1.start })
        where !turn.isProvisional && !turn.isPeerMuted && turn.end >= since && !turn.text.isEmpty && isNew(turn.id, of: doc.id) {
            let speaker = speakers[turn.speakerId]
            hear(AmbientEventWindow(
                text: turn.text, heardAt: began.addingTimeInterval(turn.start), duration: turn.end - turn.start, voiceprint: speaker?.embedding,
                isSelf: turn.speakerId == "YOU" || speaker?.isYou == true, sessionID: doc.id, segmentID: turn.id, isSealed: isSealed),
                isWanted: isWanted)
        }
    }

    /// A few seconds, read while somebody still talks. Any thread.
    func hearLive(_ text: String, from start: Date, lasting seconds: Double) {
        guard engine.hasRules, !text.isEmpty else { return }
        hear(AmbientEventWindow(text: text, heardAt: start, duration: seconds, isLive: true))
    }

    func hear(_ window: AmbientEventWindow, isWanted: @escaping @Sendable () -> Bool = { true }) {
        let isWanted = pass(isWanted)
        turns.yield { [weak self] in
            guard let self else { return }
            var window = window
            window.headphones = window.headphones ?? self.headphonesNow()
            _ = await self.engine.heard(window, isWanted: isWanted)
        }
    }

    private func isNew(_ turn: String, of doc: String) -> Bool {
        lock.withLock {
            if seen[doc] == nil {
                seen[doc] = []
                seenOrder.append(doc)
                if seenOrder.count > 4 { seen[seenOrder.removeFirst()] = nil }
            }
            return seen[doc]?.insert(turn).inserted ?? false
        }
    }

    private func headphonesNow() -> Bool? {
        let now = Date()
        let (isAsked, known) = lock.withLock { (asksHeadphones, knownHeadphones) }
        guard isAsked else { return nil }
        if let known, now.timeIntervalSince(known.at) < 3 { return known.on }
        let on = headphones()
        lock.withLock { knownHeadphones = (on, now) }
        return on
    }

    // MARK: - What Is Heard

    /// 16 kHz from the microphone, on Ambient's own thread: only copies, and only with a rule for it.
    func hearMicrophone(_ chunk: [Float]) {
        let now = ProcessInfo.processInfo.systemUptime
        // Something else had the microphone in between.
        if now - lastChunkAt > 1.5 { ring.removeAll(keepingCapacity: true) }
        lastChunkAt = now
        guard engine.listensForSounds else { return }
        ring += chunk
        if ring.count > AmbientSoundTemplateMatcher.windowSamples { ring.removeFirst(ring.count - AmbientSoundTemplateMatcher.windowSamples) }
        sinceLook += chunk.count
        guard sinceLook >= MeetingSoundEventDetector.hopSamples, ring.count >= AmbientSoundTemplateMatcher.windowSamples else { return }
        sinceLook = 0
        var peak: Float = 0
        vDSP_maxmgv(ring, 1, &peak, vDSP_Length(ring.count))
        // Behind already: this one is let go, and not queued up.
        guard peak >= 0.02, lock.withLock({ isListening ? false : { isListening = true; return true }() }) else { return }
        let samples = ring, isWanted = pass { true }, seconds = Double(samples.count) / 16_000, heardAt = Date().addingTimeInterval(-seconds)
        soundQueue.async { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { self.isListening = false } }
            let state = self.privacy()
            guard !state.isPaused, isWanted(), let features = self.listen(samples) else { return }
            self.lastSoundAt = ProcessInfo.processInfo.systemUptime
            self.soundQueue.asyncAfter(deadline: .now() + 61) { [weak self] in
                guard let self, ProcessInfo.processInfo.systemUptime - self.lastSoundAt >= 60 else { return }
                self.unload()
            }
            self.hear(AmbientEventWindow(heardAt: heardAt, duration: seconds, sound: features, clip: self.engine.needsClips ? samples : nil), isWanted: isWanted)
        }
    }

    /// For tests: waits until everything handed over so far was looked at.
    func settle() async {
        await withCheckedContinuation { done in soundQueue.async { done.resume() } }
        await withCheckedContinuation { done in turns.yield { done.resume() } }
    }
}

/// Apple's sentence vectors, which come with macOS.
struct MacAmbientEventMeaning: AmbientEventMeaning {
    func vector(for text: String) -> [Float]? {
        // Of two languages the numbers have nothing to do with each other.
        YapAppleEmbeddings.shared.sentenceVector(for: text.lowercased(), language: "en")
    }
}

/// The second look on this Mac. For words, Apple's model, and where that will not answer, the local one if it is
/// running already. For a sound, Gemma 4 E2B in a `yap-mlx` that can hear. Neither is started for this:
/// it takes gigabytes, and dictation comes first.
enum MacAmbientEventModel {
    static func judge(isDictating: @escaping @Sendable () -> Bool) -> any AmbientEventJudge {
        AmbientEventJudgeChain([Patient(judge: YapAmbientEventAppleModel(), isBusy: isDictating), Patient(judge: Local(), isBusy: isDictating)])
    }

    static func related(to terms: [String]) async -> [String] {
        let words = await YapAmbientEventAppleModel().related(to: terms)
        return words.isEmpty ? await Local().related(to: terms) : words
    }

    /// Waits for a dictation to be over.
    private struct Patient: AmbientEventJudge {
        let judge: any AmbientEventJudge
        let isBusy: @Sendable () -> Bool

        func verdict(on question: AmbientEventQuestion) async -> AmbientEventVerdict {
            while isBusy() {
                guard (try? await Task.sleep(nanoseconds: 250_000_000)) != nil else { return .unavailable }
            }
            return await judge.verdict(on: question)
        }
    }

    /// Gemma or whichever model the user chose, through `yap-mlx` on this Mac.
    private struct Local: AmbientEventJudge, AmbientEventWordExpander {
        func verdict(on question: AmbientEventQuestion) async -> AmbientEventVerdict {
            if let clip = question.clip {
                guard !clip.isEmpty else { return .unavailable }
                return await SpeechRewriter.shared.completeHearing(clip, instructions: question.instructions, prompt: question.prompt, maxTokens: 6)
                    .map(question.verdict) ?? .unavailable
            }
            return await answer(question.instructions, question.prompt, maxTokens: 6).map(question.verdict) ?? .unavailable
        }

        func related(to terms: [String]) async -> [String] {
            await answer(AmbientEventWords.instructions, terms.prefix(8).joined(separator: ", ") + ":", maxTokens: 80)
                .map(AmbientEventWords.read) ?? []
        }

        private func answer(_ instructions: String, _ prompt: String, maxTokens: Int) async -> String? {
            guard await SpeechRewriter.shared.isRunning else { return nil }
            return await SpeechRewriter.shared.complete(
                messages: [["role": "system", "content": instructions], ["role": "user", "content": prompt]],
                maxTokens: maxTokens, timeoutSeconds: 6, priority: "background")
        }
    }
}

/// Whether the sound of this Mac goes to something worn on the ears.
enum MacAmbientEventHeadphones {
    /// Nil when there is no telling: a Bluetooth device can be a loudspeaker just as well.
    static func areOn() -> Bool? {
        guard let device: AudioDeviceID = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, 0),
              device != kAudioObjectUnknown else { return nil }
        switch CallAudioGuard.currentOutputRoute() {
        case .wiredHeadphones: return true
        case .builtInSpeakers: return false
        default: break
        }
        guard let transport: UInt32 = read(device, kAudioDevicePropertyTransportType, 0) else { return nil }
        return areHeadphones(isBluetooth: [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport), name: name(device))
    }

    static func areHeadphones(isBluetooth: Bool, name: String) -> Bool? {
        let name = name.lowercased()
        let worn = ["airpods", "buds", "headphone", "headset", "earphone", "earpods", "beats studio", "beats solo", "beats fit", "powerbeats", "wh-", "wf-", "quietcomfort", "hearing"]
        if worn.contains(where: name.contains) { return true }
        // A display, a dock, AirPlay: nothing anybody wears.
        return isBluetooth ? nil : false
    }

    private static func read<Value: FixedWidthInteger>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: Value) -> Value? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = start, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func name(_ device: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return "" }
        return name?.takeRetainedValue() as String? ?? ""
    }
}
