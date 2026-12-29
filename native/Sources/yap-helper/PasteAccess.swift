import AppKit

/// The permission that lets alo paste for the user and notice keys like fn or Right ⌘. alo works
/// without it: a plain shortcut starts a take and the words wait on the clipboard (`PlainShortcuts`,
/// `ReadyToPasteCard`).
enum PasteAccess {
    /// Opens the page the permission is on, on every macOS.
    static let settingsPane = "Privacy_Accessibility"

    /// What System Settings calls that page. macOS 27.3 renamed it, and left the name
    /// "Accessibility" to a page alo is never listed on.
    static func pageName(
        for version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> String {
        isRenamed(version) ? "System & App Protection Override" : "Accessibility"
    }

    /// How to allow alo there. The renamed page does not list an app until it is added by hand, and
    /// can limit it to the apps the user picks.
    static func steps(
        for version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> String {
        isRenamed(version)
            ? "Click + and add alo. Choose Apps limits it to the apps you pick."
            : "Turn on alo in the list."
    }

    private static func isRenamed(_ version: OperatingSystemVersion) -> Bool {
        (version.majorVersion, version.minorVersion) >= (27, 3)
    }

    /// Whether alo may paste into this app. From macOS 27.3 the user can allow some apps only, and
    /// a ⌘V posted to any other is dropped without a word. Never cached: it can change at any time.
    static func allows(_ bundleID: String?) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let targetOption, let target = bundleID ?? allApplications else { return true }
        return AXIsProcessTrustedWithOptions([targetOption: target] as CFDictionary)
    }

    /// Whether alo may paste into every app, and not just some.
    static var isEverywhere: Bool { allows(allApplications) }

    // Looked up by name, so alo still builds with an Xcode from before macOS 27.3.
    private static let targetOption = constant("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let allApplications = constant("kAXTrustedCheckTargetAllApplications")

    private static func constant(_ name: String) -> String? {
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let symbol = dlsym(anywhere, name) else { return nil }
        return symbol.assumingMemoryBound(to: CFString?.self).pointee as String?
    }
}
