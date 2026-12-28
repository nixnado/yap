import Combine
import CoreMotion
import Foundation
import WatchKit

/// Privacy-safe wrist sensor monitor for Apple Watch.
///
/// Uses CoreMotion (`CMMotionActivityManager`) + `WKInterfaceDevice` battery state to surface
/// coarse activity (`still` / `walking` / `running` / `inTransit`) and watch battery level.
/// Never collects raw health/heart-rate/GPS data, and stops immediately when Privacy Lock or Ghost Mode is active.
@MainActor
final class WatchSensorMonitor: ObservableObject {
    @Published private(set) var motionState: YapAppleWatchWire.MotionState = .unknown
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var isMotionAuthorized = false

    private let activityManager = CMMotionActivityManager()
    private let motionQueue = OperationQueue()
    private var isMonitoring = false
    private var lastReportedMotion: YapAppleWatchWire.MotionState = .unknown
    private var lastReportedAt: Date = .distantPast

    var onContextChanged: ((YapAppleWatchWire.MotionState, Int?) -> Void)?

    init() {
        motionQueue.name = "com.yap-dictate.watch.motion"
        motionQueue.maxConcurrentOperationCount = 1
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        refreshBattery()
    }

    func updatePrivacyGate(isLocked: Bool, isGhost: Bool) {
        refreshBattery()
        if isLocked || isGhost {
            stop()
        } else {
            startIfAvailable()
        }
    }

    func refreshBattery() {
        let level = WKInterfaceDevice.current().batteryLevel
        if level >= 0 {
            batteryPercent = Int((level * 100.0).rounded())
        } else {
            batteryPercent = nil
        }
    }

    private func startIfAvailable() {
        guard !isMonitoring else { return }
        guard CMMotionActivityManager.isActivityAvailable() else {
            isMotionAuthorized = false
            return
        }
        let status = CMMotionActivityManager.authorizationStatus()
        if status == .denied || status == .restricted {
            isMotionAuthorized = false
            return
        }

        isMonitoring = true
        activityManager.startActivityUpdates(to: motionQueue) { [weak self] activity in
            guard let activity else { return }
            let mapped = Self.classify(activity)
            Task { @MainActor [weak self] in
                guard let self, self.isMonitoring else { return }
                self.isMotionAuthorized = true
                self.refreshBattery()
                self.motionState = mapped
                let now = Date()
                if mapped != self.lastReportedMotion || now.timeIntervalSince(self.lastReportedAt) >= 180 {
                    self.lastReportedMotion = mapped
                    self.lastReportedAt = now
                    self.onContextChanged?(mapped, self.batteryPercent)
                }
            }
        }
    }

    func stop() {
        guard isMonitoring else { return }
        activityManager.stopActivityUpdates()
        isMonitoring = false
        motionState = .unknown
    }

    private nonisolated static func classify(_ activity: CMMotionActivity) -> YapAppleWatchWire.MotionState {
        if activity.automotive || activity.cycling {
            return .inTransit
        }
        if activity.running {
            return .running
        }
        if activity.walking {
            return .walking
        }
        if activity.stationary {
            return .still
        }
        return .unknown
    }
}
