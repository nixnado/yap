import Foundation
import UIKit
import YapCore
#if canImport(SCSDKCreativeKit)
import SCSDKCreativeKit
#endif

/// Hands freshly captured live camera / AR Space moments directly into Snapchat's full-screen
/// Snap Preview via Snap Creative Kit (`SCSDKCreativeKit`).
///
/// Enforces two strict product & Snap Review invariants:
/// 1. **Fresh live captures only:** Only moments registered by the live camera/AR shutter in this
///    session (never Photos library / gallery imports, never received chat photos, and never stale
///    media older than `maxFreshCaptureAge`) are eligible for Creative Kit.
/// 2. **Privacy Lock fail-closed:** Re-reads persisted lock state before and after staging the
///    EXIF-stripped copy; locked moments are never staged or handed off.
@MainActor
final class YapSnapCreativeBridge {
    /// Maximum age (seconds) for a moment to qualify as a freshly captured Snap.
    static let maxFreshCaptureAge: TimeInterval = 180

    #if canImport(SCSDKCreativeKit)
    private lazy var snapAPI = SCSDKSnapAPI()
    #endif

    /// IDs of moments captured directly by the live shutter in this session (never gallery imports).
    private var liveCapturedIDs: Set<UUID> = []
    private var staging: Task<Void, Never>?
    private var stagedCopy: YapStagedMoment?
    private var visual: YapVisualCaptureService { .shared }

    /// Records a moment ID captured directly from the live camera or AR Space shutter.
    /// Never call this for Photos library / gallery imports.
    func registerLiveCapture(_ id: UUID) {
        liveCapturedIDs.insert(id)
    }

    /// Whether the Snapchat app is installed and reachable via `snapchat://`.
    var isSnapchatInstalled: Bool {
        guard let url = URL(string: "snapchat://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    /// Strict eligibility check: freshly captured live camera/AR moment only (never gallery imports),
    /// unlocked, and Privacy Lock off.
    func canQuickSnap(_ moment: YapVisualMoment, isPrivacyLocked: Bool, now: Date = Date()) -> Bool {
        Self.isEligibleForLiveSnap(
            moment,
            isLiveShutterCapture: liveCapturedIDs.contains(moment.id),
            isPrivacyLocked: isPrivacyLocked,
            now: now
        )
    }

    static func isEligibleForLiveSnap(
        _ moment: YapVisualMoment,
        isLiveShutterCapture: Bool,
        isPrivacyLocked: Bool,
        now: Date = Date()
    ) -> Bool {
        guard isLiveShutterCapture, !isPrivacyLocked, !moment.isLocked, moment.sharedBy == nil else {
            return false
        }
        let age = now.timeIntervalSince(moment.capturedAt)
        return age >= -10 && age <= maxFreshCaptureAge
    }

    /// Sends a freshly captured photo or clip straight into Snapchat Snap Preview.
    /// Calls `onFallbackToShareSheet()` when Snapchat is not installed or Creative Kit fails.
    func sendLiveSnap(
        _ moment: YapVisualMoment,
        onFallbackToShareSheet: @escaping () -> Void
    ) {
        guard !visual.isLockedNow(),
              let current = visual.moment(moment.id),
              canQuickSnap(current, isPrivacyLocked: false)
        else {
            return
        }

        #if canImport(SCSDKCreativeKit)
        guard isSnapchatInstalled else {
            onFallbackToShareSheet()
            return
        }

        cancel()
        let store = visual.store
        let access = visual.access
        let look = current.drawnLook(YapLookSwitches.shared.rules, words: visual.words(of: current))

        staging = Task { [weak self] in
            let copy = await Task.detached(priority: .userInitiated) {
                YapMomentExport.staged(current, in: look, access: access, store: store)
            }.value

            guard let self, !Task.isCancelled else {
                copy?.remove()
                return
            }

            // Re-check persisted Privacy Lock & live-capture eligibility after async export (fail-closed).
            guard let copy,
                  !self.visual.isLockedNow(),
                  let latest = self.visual.moment(current.id),
                  self.canQuickSnap(latest, isPrivacyLocked: false)
            else {
                copy?.remove()
                return
            }

            self.stagedCopy = copy
            let content: SCSDKSnapContent
            if latest.isVideo {
                let video = SCSDKSnapVideo(videoUrl: copy.url)
                content = SCSDKVideoSnapContent(snapVideo: video)
            } else {
                let photo = SCSDKSnapPhoto(imageUrl: copy.url)
                content = SCSDKPhotoSnapContent(snapPhoto: photo)
            }

            self.snapAPI.startSending(content) { [weak self] error in
                Task { @MainActor [weak self] in
                    self?.dropStagedCopy()
                    if error != nil {
                        onFallbackToShareSheet()
                    }
                }
            }
        }
        #else
        onFallbackToShareSheet()
        #endif
    }

    func cancel() {
        staging?.cancel()
        staging = nil
        dropStagedCopy()
    }

    func clearSession() {
        cancel()
        liveCapturedIDs.removeAll()
    }

    private func dropStagedCopy() {
        stagedCopy?.remove()
        stagedCopy = nil
    }
}
