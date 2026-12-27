import AVFoundation
import Combine
import CoreImage
import SwiftUI
import UIKit
import YapCore
import YapSpaces
import YapVision

// What is offered about the photo that was just taken, for as long as its pill is up: the sentence that was said as
// it was taken, what was said to it, the picture right after it, another page, and a photo for a photo across the
// table. Each is one tap, and nothing is done without it. When to offer what is decided in YapCore
// (`YapLiveCameraPolicies`), where it is unit tested.

@MainActor
final class YapCameraOffers: ObservableObject {
    /// In the place of "Saved to Ambient".
    enum Words: Equatable {
        case sentence(String, turn: UUID)
        case saidToIt(String, turn: UUID)

        var text: String {
            switch self {
            case .sentence(let text, _), .saidToIt(let text, _): return text
            }
        }

        var turn: UUID {
            switch self {
            case .sentence(_, let turn), .saidToIt(_, let turn): return turn
            }
        }
    }

    @Published private(set) var words: Words?
    @Published private(set) var isCaptioned = false
    /// The picture right after the photo, which came out better.
    @Published private(set) var after: UIImage?
    @Published private(set) var page: YapCameraUnderstandingPolicy.PageOffer?
    /// Who took a photo across the table at the same time.
    @Published private(set) var swapWith: String?

    private(set) var momentID: UUID?
    private var shutter = Date.distantPast
    private var afterFile: Data?
    private var ticking: Task<Void, Never>?
    private var subscription: AnyCancellable?
    private let frames = YapAfterFrames()
    private var visual: YapVisualCaptureService { .shared }

    // MARK: The Shutter

    /// The camera has taken the photo on. Only from here on are frames kept, and for a second and a half.
    func shutterWasPressed(_ camera: YapCameraController, keepsFrames: Bool) {
        clear()
        guard keepsFrames, !visual.isLockedNow() else { return }
        frames.begin(camera.frames, angle: camera.captureRotationAngle() ?? camera.previewOrientation.angle)
    }

    /// The photo is kept, and its pill is up.
    func show(for moment: YapVisualMoment, takenAt date: Date, page: YapCameraUnderstandingPolicy.PageOffer?) {
        guard !moment.isLocked, !visual.isLockedNow() else { return clear() }
        momentID = moment.id
        shutter = date
        self.page = page
        lookAfter(moment)
        YapTableSwapDesk.shared.took(moment)
        subscription = visual.app?.$turns.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.listen() }
        ticking?.cancel()
        ticking = Task { [weak self] in
            // The words are made out a little after they were said, and Ghost Mode may be being looked into.
            while !Task.isCancelled {
                self?.listen()
                guard await YapPolling.pause(0.6) else { return }
            }
        }
    }

    /// The pill is gone, the photo is locked, or Privacy Lock came on. No frame is left either.
    func clear() {
        frames.drop()
        ticking?.cancel()
        subscription = nil
        momentID = nil
        afterFile = nil
        if words != nil { words = nil }
        if isCaptioned { isCaptioned = false }
        if after != nil { after = nil }
        if page != nil { page = nil }
        if swapWith != nil { swapWith = nil }
    }

    private var moment: YapVisualMoment? { visual.moment(momentID) }

    // MARK: Words

    private func listen() {
        guard let app = visual.app, let moment, !moment.isLocked else { return clear() }
        let gate = YapCameraWordsGate(isPrivacyLocked: visual.isLockedNow(), isPhotoLocked: moment.isLocked, isGhostNearby: visual.isGhostNearby)
        guard gate.isOpen else {
            if words != nil { words = nil }
            return
        }
        let swap = YapTableSwapDesk.shared.partner(for: moment.id)
        if swapWith != swap { swapWith = swap }
        // A caption the user gave it is not offered another.
        guard !isCaptioned, moment.trimmedCaption == nil else { return }
        let isQuarantined: (Date) -> Bool = { app.speechService.isQuarantined($0) }
        let since = app.turns.filter { $0.timestamp >= shutter.addingTimeInterval(-YapPhotoBackPolicy.before) }
        for turn in since where !isQuarantined(turn.timestamp) && turn.duplicateOfTurnID == nil {
            let offset = turn.timestamp.timeIntervalSince(shutter)
            if let caption = YapTalkToItPolicy.caption(from: turn.text, offset: offset, gate: gate) {
                return set(.saidToIt(caption, turn: turn.id))
            }
        }
        guard let sentence = YapPhotoBackPolicy.sentence(for: shutter, turns: since, gate: gate, isQuarantined: isQuarantined),
              let turn = since.first(where: { $0.text.contains(sentence.trimmingCharacters(in: CharacterSet(charactersIn: "…"))) || YapPhotoBackPolicy.quotes($0, sentence) }) else {
            if words != nil { words = nil }
            return
        }
        set(.sentence(sentence, turn: turn.id))
    }

    private func set(_ next: Words) { if words != next { words = next } }

    /// The words were tapped: they are the photo's caption.
    func takeWords() {
        guard let words, let moment, !visual.isLockedNow(), !visual.isGhostNearby else { return }
        visual.setCaption(moment.id, words.text, madeOf: words.turn)
        if case .saidToIt(let text, let turn) = words, let said = visual.app?.turns.first(where: { $0.id == turn })?.timestamp { visual.reel?.said(text, at: said) }
        isCaptioned = true
        YapHaptics.success()
        AccessibilityNotification.Announcement("Caption added").post()
    }

    // MARK: The One After

    private func lookAfter(_ moment: YapVisualMoment) {
        guard !moment.isVideo, moment.page == nil, let photo = visual.store.visualMomentImageData(for: moment) else { return frames.drop() }
        let id = moment.id, start = shutter
        Task { [weak self] in
            // Until the last of them is in.
            guard await YapPolling.pause(YapOneAfterPolicy.window), let self, self.momentID == id else { return }
            let kept = self.frames.take()
            guard !kept.isEmpty, !self.visual.isLockedNow() else { return }
            let laughed = self.visual.app?.turns.contains {
                $0.soundTags.contains(.laughter) && abs($0.timestamp.timeIntervalSince(start)) < 3
            } ?? false
            let chosen = await Task.detached(priority: .utility) { () -> Data? in
                guard let photo = YapVisualImageProcessor.decode(photo, maxPixel: 960), let before = YapCameraVision.faceQualities(in: photo), !before.isEmpty else { return nil }
                let looked = kept.map { frame in
                    YapOneAfterPolicy.Frame(
                        offset: frame.offset,
                        faceQualities: YapVisualImageProcessor.decode(frame.file, maxPixel: 960).flatMap(YapCameraVision.faceQualities) ?? [], hasLaughter: laughed)
                }
                let place = YapOneAfterPolicy.choice(photo: before, frames: looked, isPrivacyLocked: !YapSharedStore.shared.isPrivacyLockConfirmedOff())
                return place.map { kept[$0].file }
            }.value
            guard let chosen, self.momentID == id, !self.visual.isLockedNow() else { return }
            self.afterFile = chosen
            self.after = YapVisualImageProcessor.decode(chosen, maxPixel: 320).map { UIImage(cgImage: $0) }
        }
    }

    /// The one after takes the photo's place.
    func takeAfter(undoFor seconds: TimeInterval) async -> YapVisualMoment? {
        guard let file = afterFile, let moment else { return nil }
        afterFile = nil
        after = nil
        return await visual.replace(moment, with: file, flattensPage: false, undoFor: seconds)
    }

    func dropPage() { page = nil }
}

extension YapPhotoBackPolicy {
    /// Whether a sentence is the beginning of what was said in a turn.
    static func quotes(_ turn: YapTranscriptTurn, _ sentence: String) -> Bool {
        let words = turn.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.hasPrefix(sentence.trimmingCharacters(in: CharacterSet(charactersIn: "…")))
    }
}

/// The frames of the second and a half after the shutter. In memory, a few of them, and gone once one is chosen or
/// none is. There are never any from before it.
private final class YapAfterFrames: @unchecked Sendable {
    struct Frame: Sendable {
        let offset: TimeInterval
        let file: Data
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.yap-dictate.ios.camera.after", qos: .utility)
    private var kept: [Frame] = []
    private var generation = 0
    private weak var tap: YapCameraFrameTap?
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true])
    private static let key = "one-after"

    func begin(_ frames: YapCameraFrameTap, angle: CGFloat) {
        drop()
        let pressed = ProcessInfo.processInfo.systemUptime
        let mine = lock.withLock { () -> Int in
            tap = frames
            return generation
        }
        let spacing = YapOneAfterPolicy.window / Double(YapOneAfterPolicy.maximumFrames)
        frames.listen(Self.key) { [weak self, weak frames] sample in
            guard let self, let frame = CMSampleBufferGetImageBuffer(sample) else { return }
            let offset = ProcessInfo.processInfo.systemUptime - pressed
            guard offset <= YapOneAfterPolicy.window else {
                frames?.listen(Self.key, nil)
                return
            }
            let isDue = self.lock.withLock {
                self.generation == mine && !self.isBusy && offset - (self.kept.last?.offset ?? 0) >= spacing * 0.9
                    && YapOneAfterPolicy.accepts(offset: offset, kept: self.kept.count)
            }
            guard isDue else { return }
            self.lock.withLock { self.isBusy = true }
            nonisolated(unsafe) let picture = frame
            self.queue.async {
                defer { self.lock.withLock { self.isBusy = false } }
                guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return self.drop() }
                let file: Data? = autoreleasepool {
                    let image = CIImage(cvPixelBuffer: picture).yapTurned(clockwise: angle)
                    return self.context.createCGImage(image, from: image.extent).flatMap { YapVisualImageProcessor.jpegData($0, quality: 0.92) }
                }
                guard let file else { return }
                self.lock.withLock { if self.generation == mine { self.kept.append(Frame(offset: offset, file: file)) } }
            }
        }
    }

    private var isBusy = false

    func take() -> [Frame] {
        let frames = lock.withLock { kept }
        drop()
        return frames
    }

    func drop() {
        let tap = lock.withLock { () -> YapCameraFrameTap? in
            generation += 1
            kept = []
            defer { self.tap = nil }
            return self.tap
        }
        tap?.listen(Self.key, nil)
    }
}

// MARK: - The Other Side of the Table

/// A photo for a photo, between two who sit at one table. The others hear that a photo was taken, and when. Which
/// one goes, and that it goes, is said for each by whoever took it.
@MainActor
final class YapTableSwapDesk {
    static let shared = YapTableSwapDesk()

    private weak var app: YapAppModel?
    private var mine: [UUID: YapTableSwap.Shot] = [:]
    /// By the name a photo has at the table, which is not the one it has here.
    private var photos: [UUID: UUID] = [:]
    private var theirs: [UUID: YapTableSwap.Shot] = [:]
    private var swaps: [UUID: YapTableSwap] = [:]
    var onSwapped: (String) -> Void = { _ in }

    private var session: YapTableSession? { app?.spaces.table.session }
    private var visual: YapVisualCaptureService { .shared }

    func attach(to app: YapAppModel) {
        guard self.app !== app else { return }
        self.app = app
        let session = app.spaces.table.session
        session.onSnapped = { [weak self] photo, author, date in
            MainActor.assumeIsolated { self?.heard(photo, author, date) }
        }
        session.onSwapOffered = { [weak self] mine, theirs in
            MainActor.assumeIsolated { self?.offered(mine, theirs) }
        }
        session.onSwapped = { [weak self] photo, _ in
            MainActor.assumeIsolated { self?.received(photo) }
        }
    }

    private func settle() {
        guard let session, session.isSeated, !visual.isLockedNow() else {
            (mine, photos, theirs, swaps) = ([:], [:], [:], [:])
            return
        }
    }

    /// Something was taken here.
    func took(_ moment: YapVisualMoment) {
        settle()
        guard let session, session.isSeated, let table = session.id, let me = session.myID, !moment.isLocked, !moment.isVideo else { return }
        let name = UUID()
        photos[name] = moment.id
        mine[name] = YapTableSwap.Shot(id: moment.id, table: table, seat: Data(me.utf8), takenAt: moment.capturedAt)
        session.snapped(name, at: moment.capturedAt)
    }

    private func heard(_ photo: UUID, _ author: String, _ date: Date) {
        settle()
        guard let table = session?.id else { return }
        theirs[photo] = YapTableSwap.Shot(id: photo, table: table, seat: Data(author.utf8), takenAt: date)
    }

    private func name(of moment: UUID) -> UUID? { photos.first { $0.value == moment }?.key }

    private func swap(for name: UUID) -> YapTableSwap? {
        if let known = swaps[name] { return known }
        guard let shot = mine[name], let moment = visual.moment(shot.id) else { return nil }
        return YapTableSwap.offer(for: shot, among: Array(theirs.values), isPrivacyLocked: visual.isLockedNow(), isPhotoLocked: moment.isLocked)
    }

    /// The first name of whoever took one at the same time, for the key.
    func partner(for moment: UUID) -> String? {
        settle()
        guard let name = name(of: moment), let swap = swap(for: name), !swap.isMineApproved,
              let author = String(data: swap.theirs.seat, encoding: .utf8), let seats = session?.seats else { return nil }
        guard let seat = seats.first(where: { $0.id == author && $0.state == .here }) else { return nil }
        return YapSpaceWords.firstNames([seat.name])
    }

    /// The user gives this photo for theirs. Asked at the door first, as for every photo that goes.
    func approve(_ moment: YapVisualMoment, from presenter: () -> UIViewController?) async -> Bool {
        guard let name = name(of: moment.id), var swap = swap(for: name) else { return false }
        guard let ready = await YapPhotoDoor.shared.ask([moment], from: presenter), !ready.isEmpty, !visual.isLockedNow() else { return false }
        swap.approveMine()
        swaps[name] = swap
        session?.offerSwap(mine: name, theirs: swap.theirs.id)
        send(name)
        return true
    }

    private func offered(_ name: UUID, _ photo: UUID) {
        guard var swap = swap(for: name), swap.theirs.id == photo || swaps[name] == nil else { return }
        if swap.theirs.id != photo {
            guard let shot = mine[name], let other = theirs[photo], let next = YapTableSwap(mine: shot, theirs: other) else { return }
            swap = next
        }
        swap.theyApproved()
        swaps[name] = swap
        send(name)
    }

    /// Goes once both have said so, and only as it is by now.
    private func send(_ name: UUID) {
        guard let swap = swaps[name], let session else { return }
        let moment = visual.moment(swap.mine.id)
        guard swap.sendsMine(moment: moment, isPrivacyLocked: visual.isLockedNow(), isGhostNearby: visual.isGhostNearby), let moment,
              let data = visual.store.visualMomentImageData(for: moment) else { return }
        Task { [weak self] in
            let copy = await Task.detached(priority: .userInitiated) { YapSpacePicture.displayCopy(data) }.value
            guard let self, let copy,
                  swap.sendsMine(moment: self.visual.moment(moment.id), isPrivacyLocked: self.visual.isLockedNow(), isGhostNearby: self.visual.isGhostNearby) else { return }
            try? session.swap(mine: name, theirs: swap.theirs.id, jpeg: copy, takenAt: moment.capturedAt)
        }
    }

    private func received(_ photo: YapTablePhoto) {
        guard !visual.isLockedNow(), let seat = session?.seats.first(where: { $0.id == photo.author }) else { return }
        let name = seat.name
        Task { [weak self] in
            guard let self, await self.visual.capture(
                photoData: photo.jpeg, kind: .ambientPhoto, capturedAt: photo.takenAt, look: .unattested, isFromLibrary: true, sharedBy: name) != nil else { return }
            self.onSwapped(YapSpaceWords.firstNames([name]))
        }
    }
}
