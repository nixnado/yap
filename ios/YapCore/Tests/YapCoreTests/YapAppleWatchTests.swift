import Foundation
import XCTest

final class YapAppleWatchTests: XCTestCase {
    private let extensions = ["YapKeyboard", "YapLiveActivity", "YapShareExtension", "YapLockedCameraCapture"]

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testAppleWatchTargetIsEmbeddedOnlyInMainApp() throws {
        let project = try text("ios/Yap.xcodeproj/project.pbxproj")
        var targets: [String: String] = [:]
        for part in project.components(separatedBy: "isa = PBXNativeTarget;").dropFirst() {
            let body = part.components(separatedBy: "productType").first ?? part
            if let name = body.components(separatedBy: "name = ").dropFirst().first?.components(separatedBy: ";").first {
                targets[name] = body
            }
        }

        let watchTarget = try XCTUnwrap(targets["YapAppleWatch"])
        XCTAssertTrue(watchTarget.contains("/* Sources */"))
        XCTAssertTrue(watchTarget.contains("/* Resources */"))

        let appTarget = try XCTUnwrap(targets["Yap"])
        XCTAssertTrue(appTarget.contains("/* Embed Watch Content */"))

        for ext in extensions {
            let extBody = try XCTUnwrap(targets[ext], ext)
            XCTAssertFalse(extBody.contains("YapAppleWatch"), ext)
            XCTAssertFalse(extBody.contains("WatchConnectivity"), ext)
        }
    }

    func testAppleWatchInfoPlistAndCompanionLink() throws {
        let plistData = try Data(contentsOf: root.appendingPathComponent("ios/YapAppleWatch/Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["CFBundleDisplayName"] as? String, "alo")
        XCTAssertEqual(plist["WKCompanionAppBundleIdentifier"] as? String, "com.yap-dictate.ios")
        XCTAssertEqual(plist["WKApplication"] as? Bool, true)
        XCTAssertEqual(plist["WKRunsIndependentlyOfCompanionApp"] as? Bool, true)
        XCTAssertNotNil(plist["NSMicrophoneUsageDescription"] as? String)
        XCTAssertNotNil(plist["NSMotionUsageDescription"] as? String)
    }

    func testAppleWatchServiceAndWireFailClosedUnderPrivacyLock() throws {
        let wire = try text("ios/YapAppleWatch/YapAppleWatchWire.swift")
        XCTAssertTrue(wire.contains("static var lockedDefault: State"))
        XCTAssertTrue(wire.contains("isPrivacyLocked: true"))
        XCTAssertTrue(wire.contains("func scrubbedForPrivacyLock() -> State"))
        XCTAssertTrue(wire.contains("var allowedWhilePrivacyLocked: Bool"))

        let service = try text("ios/Yap/Services/YapAppleWatchService.swift")
        XCTAssertTrue(service.contains("app.isPrivacyLockOnOrUnknown || app.store.loadPrivacyLockEnabled()"))
        XCTAssertTrue(service.contains("!command.allowedWhilePrivacyLocked"))
        XCTAssertTrue(service.contains("try? FileManager.default.removeItem(at: tempCopyURL)"))
        for forbidden in ["NSLog(", " print(", "dump(", "os_log("] {
            XCTAssertFalse(service.contains(forbidden), "YapAppleWatchService must not use \(forbidden)")
        }

        let watchSession = try text("ios/YapAppleWatch/WatchSessionManager.swift")
        XCTAssertTrue(watchSession.contains("state: YapAppleWatchWire.State = .lockedDefault"))
        XCTAssertTrue(watchSession.contains("recorder.cancelAndDiscard()"))
    }
}
