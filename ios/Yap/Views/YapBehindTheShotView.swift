import AVFoundation
import Combine
import SwiftUI
import UIKit
import YapCore

// "Behind the Shot": the photos of one opening of the camera with the reel of how they came to be. The reel plays
// small, with a mark where each photo was taken and another for each thing that was changed, and what was said
// under it. Locked with its photos, it says so and opens with Face ID.

/// Under the photos of a session in the timeline, and in what is known about one of them.
struct YapBehindTheShotRow: View {
    let session: YapSharedStore.ShownCameraSession
    let photoCount: Int
    /// Which one it is, where there is another beside it.
    var showsTime = false
    let open: () -> Void

    private var detail: String {
        let time = showsTime ? session.group.startedAt.formatted(date: .omitted, time: .shortened) + " · " : ""
        if session.isLocked { return time + "Locked" }
        let photos = time + YapEditorialFormat.count(photoCount, "photo")
        return session.group.reel.map { "\(photos) · \(YapCameraReadout.clock($0.durationSeconds))" } ?? photos
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: session.isLocked ? "lock.fill" : "play.rectangle.on.rectangle").font(.system(size: 14, weight: .semibold)).frame(width: 20)
                Text("Behind the shot").fontWeight(.semibold)
                Text(detail).opacity(0.65).monospacedDigit()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).opacity(0.4)
            }
            .font(.footnote)
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows how the photos came to be")
        .accessibilityIdentifier("behind_the_shot_row")
    }
}

/// The reel itself, and the photos of its session under it.
struct YapBehindTheShotView: View {
    let sessionID: UUID
    var openPhoto: ((YapVisualMoment) -> Void)?

    @EnvironmentObject private var model: YapAppModel
    @ObservedObject private var visual = YapVisualCaptureService.shared
    @StateObject private var player = YapReelPlayer()
    @Environment(\.dismiss) private var dismiss
    @State private var isAskingToDelete = false

    private var shown: YapSharedStore.ShownCameraSession? { visual.cameraSessions[sessionID] }
    private var photos: [YapVisualMoment] {
        visual.moments.filter { $0.cameraSessionID == sessionID }.sorted { $0.capturedAt < $1.capturedAt }
    }
    private var isOpen: Bool { shown.map { !$0.isLocked || visual.access.open.contains(sessionID) } ?? false }

    var body: some View {
        NavigationStack {
            Group {
                if model.settings.privacyLockEnabled || visual.isPrivacyLocked || shown == nil {
                    notice("lock.fill", "Hidden by Privacy Lock")
                } else if !isOpen {
                    VStack(spacing: 18) {
                        notice("lock.fill", "This reel is locked with its photos.")
                        Button("Unlock") { Task { if await visual.openLockedReel(sessionID) { load() } } }
                            .buttonStyle(YapMatteButtonStyle(height: 50))
                            .fixedSize()
                            .accessibilityIdentifier("behind_the_shot_unlock")
                    }
                } else {
                    reel
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Behind the Shot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if isOpen, shown?.hasReel == true {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Delete Reel", systemImage: "trash", role: .destructive) { isAskingToDelete = true }
                            .accessibilityIdentifier("behind_the_shot_delete")
                    }
                }
            }
            .confirmationDialog("Delete this reel?", isPresented: $isAskingToDelete, titleVisibility: .visible) {
                Button("Delete Reel", role: .destructive) {
                    player.close()
                    visual.deleteReel(sessionID)
                    dismiss()
                }
            } message: { Text("The photos stay.") }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .onAppear(perform: load)
        .onDisappear {
            player.close()
            visual.closeLockedMoment(sessionID)
        }
        .onChange(of: isOpen) { _, isOpen in if !isOpen { player.close() } }
        .onChange(of: visual.isPrivacyLocked) { _, isLocked in if isLocked { player.close() } }
    }

    private func load() {
        guard isOpen, !visual.isLockedNow() else { return }
        player.load(sessionID, visual: visual)
    }

    private func notice(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 30, weight: .semibold))
            Text(text).font(.headline)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("behind_the_shot_notice")
    }

    @ViewBuilder
    private var reel: some View {
        VStack(spacing: 14) {
            if let group = player.group, group.reel != nil {
                ZStack(alignment: .bottom) {
                    YapReelScreen(player: player.player)
                        .aspectRatio(CGFloat(max(1, group.reel?.pixelWidth ?? 9)) / CGFloat(max(1, group.reel?.pixelHeight ?? 16)), contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(alignment: .top) {
                            if let event = group.event(at: player.time) {
                                Text(event.title).font(.caption.weight(.semibold)).padding(.horizontal, 11).padding(.vertical, 5)
                                    .background(.black.opacity(0.6), in: Capsule()).padding(.top, 12).transition(.opacity).id(event.id)
                            }
                        }
                        .onTapGesture(perform: player.toggle)
                    if let caption = group.caption(at: player.time) {
                        Text(caption.text)
                            .font(.callout.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .padding(.horizontal, 18)
                            .padding(.bottom, 18)
                            .transition(.opacity)
                            .id(caption.id)
                            .accessibilityIdentifier("behind_the_shot_caption")
                    }
                }
                .animation(.easeOut(duration: 0.15), value: group.caption(at: player.time)?.id)
                .animation(.easeOut(duration: 0.15), value: group.event(at: player.time)?.id)
                .foregroundStyle(.white)
                YapReelLine(player: player, group: group)
                    .padding(.horizontal, 18)
            } else if player.hasFailed {
                notice("film", "This reel can’t be played.")
            } else {
                Spacer()
            }
            strip
        }
        .padding(.vertical, 12)
    }

    /// The photos, each of which leads to where it was taken in the reel, and once more to the photo itself.
    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(photos) { photo in
                    let mark = player.group?.shutterMarks.first { $0.momentID == photo.id }
                    Button {
                        YapHaptics.light()
                        if let mark { player.go(to: max(0, mark.seconds - 2)) } else { openPhoto?(photo) }
                    } label: {
                        VStack(spacing: 4) {
                            YapVisualThumbnail(moment: photo, side: 72, cornerRadius: 10)
                            Text(mark.map { YapCameraReadout.clock($0.seconds) } ?? " ").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(photo.isVideo ? "Clip" : "Photo") \((photos.firstIndex(of: photo) ?? 0) + 1) of \(photos.count)")
                    .accessibilityHint(mark == nil ? "Opens it" : "Goes to where it was taken")
                    .accessibilityIdentifier("behind_the_shot_photo")
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(height: 96)
    }
}

/// The reel along a line: a tall orange mark for each photo, a short one for each thing that was changed. A finger on
/// it goes through the reel, and a tap beside a photo's mark goes to it.
private struct YapReelLine: View {
    @ObservedObject var player: YapReelPlayer
    let group: YapCameraSessionGroup

    var body: some View {
        let length = max(0.1, player.duration)
        HStack(spacing: 12) {
            Button(action: player.toggle) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("behind_the_shot_play")
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                    Capsule().fill(.white).frame(width: width * min(1, player.time / length), height: 4)
                    ForEach(group.events.filter { !$0.kind.isShutter }) { event in
                        Capsule().fill(.white.opacity(0.55)).frame(width: 2, height: 9).offset(x: width * min(1, event.seconds / length) - 1)
                    }
                    ForEach(group.shutterMarks) { mark in
                        Capsule().fill(YapDeckInk.orange).frame(width: 4, height: 18).offset(x: width * min(1, mark.seconds / length) - 2)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let wanted = Double(value.location.x / max(1, width)) * length
                    let mark = group.shutterMarks.min { abs($0.seconds - wanted) < abs($1.seconds - wanted) }
                    let near = mark.flatMap { abs($0.seconds - wanted) / length * Double(width) < 14 ? $0.seconds : nil }
                    player.scrub(to: near ?? wanted)
                }.onEnded { _ in player.endScrub() })
            }
            .frame(height: 44)
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue("\(YapCameraReadout.clock(player.time)) of \(YapCameraReadout.clock(player.duration))")
            .accessibilityAdjustableAction { player.step($0 == .increment ? 1 : -1, group) }
            .accessibilityIdentifier("behind_the_shot_line")
        }
        .foregroundStyle(.white)
    }
}

/// Plays a copy of the reel, which is deleted as this goes. Without sound for as long as the microphone is in use.
@MainActor
final class YapReelPlayer: ObservableObject {
    @Published private(set) var group: YapCameraSessionGroup?
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var hasFailed = false
    let player = AVPlayer()

    private var staged: YapStagedMoment?
    private var observer: Any?
    private var wasPlaying = false

    init() {
        player.actionAtItemEnd = .pause
        // No other app's sound stops for it, and the silent switch counts.
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        // Raising the iPhone to hear it does not begin a dictation.
        YapAudiblePlayback.shared.register(self) { [weak self] in
            guard let self else { return false }
            return self.player.rate > 0 && !self.player.isMuted && self.group?.reel?.hasAudio == true
        }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] now in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = max(0, now.seconds.isFinite ? now.seconds : 0)
                let isPlaying = self.player.rate > 0
                if self.isPlaying != isPlaying { self.isPlaying = isPlaying }
            }
        }
    }

    deinit { if let observer { player.removeTimeObserver(observer) } }

    func load(_ id: UUID, visual: YapVisualCaptureService) {
        guard staged == nil else { return }
        guard let group = visual.store.openedCameraSession(id, access: visual.access, keys: visual.momentKeys), let reel = group.reel,
              let copy = visual.store.stageCameraSessionReel(id, access: visual.access) else {
            hasFailed = true
            return
        }
        staged = copy
        self.group = group
        duration = reel.durationSeconds
        player.isMuted = visual.isMicrophoneInUse
        player.replaceCurrentItem(with: AVPlayerItem(url: copy.url))
        player.play()
    }

    func toggle() {
        guard staged != nil, !YapVisualCaptureService.shared.isLockedNow() else { return close() }
        if player.rate > 0 {
            player.pause()
        } else {
            if time >= duration - 0.2 { go(to: 0) }
            player.isMuted = YapVisualCaptureService.shared.isMicrophoneInUse
            player.play()
        }
        isPlaying = player.rate > 0
    }

    func go(to seconds: Double) {
        time = min(max(0, seconds), duration)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func scrub(to seconds: Double) {
        if player.rate > 0 {
            wasPlaying = true
            player.pause()
        }
        go(to: seconds)
    }

    func endScrub() {
        if wasPlaying { player.play() }
        wasPlaying = false
    }

    /// From photo to photo, for VoiceOver.
    func step(_ by: Int, _ group: YapCameraSessionGroup) {
        let marks = group.shutterMarks.map(\.seconds)
        let next = by > 0 ? marks.first { $0 > time + 0.3 } ?? duration : marks.last { $0 < time - 0.3 } ?? 0
        go(to: next)
    }

    func close() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        staged?.remove()
        staged = nil
        group = nil
        time = 0
        isPlaying = false
    }
}

private struct YapReelScreen: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.screen.player = player
        view.screen.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {}

    final class Screen: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var screen: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
