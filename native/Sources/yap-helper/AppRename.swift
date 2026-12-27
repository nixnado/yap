import AppKit
import Foundation

/// Yap became alo. The bundle identifier, the Team ID, the data and the executable kept their names:
/// the permissions and everything on disk hang on them. Only the app's file is called something
/// else, and this moves an install from `Yap.app` to `alo.app` without leaving two of them.
///
/// The updater in Yap 0.1.102 and earlier puts the new app where the old one was, so the first alo
/// starts as `Yap.app`. It then renames itself, once, before anything is loaded from the bundle.
/// The updater from here on puts an update straight into `alo.app`.
enum AppRename {
    static let formerName = "Yap.app"
    static let name = "alo.app"

    private static let triedKey = "yap.rename.triedVersion"
    private static let loginItemKey = "yap.rename.hadLoginItem"

    // MARK: Where the app belongs

    /// Where an app that is at `app` belongs: `alo.app` beside it when it still has the former name,
    /// and otherwise where it is. A name the user chose stays, and so does the former one while
    /// something is at `alo.app` already. Disks that ignore case count `ALO.app`, another app, too.
    static func home(for app: URL) -> URL {
        guard app.lastPathComponent == formerName else { return app }
        let renamed = app.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        return isTaken(renamed) ? app : renamed
    }

    private static func isTaken(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    static func bundleIdentifier(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }

    static func version(of app: URL) -> SemVer? {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String)
            .flatMap(SemVer.init)
    }

    // MARK: At launch

    /// Where this launch should move its own app, or nil to go on as it is.
    ///
    /// - Parameters:
    ///   - isOfficial: signed for release. A local build is the CLI's to place.
    ///   - fromLaunchServices: opened like an app. `yap run` keeps its terminal.
    ///   - triedVersion: the version that tried this before. One that did not get away with it, in a
    ///     folder it may not write to say, must not restart itself for ever.
    static func destinationAtLaunch(
        app: URL, version: String, isOfficial: Bool, fromLaunchServices: Bool, triedVersion: String?
    ) -> URL? {
        guard isOfficial, fromLaunchServices, triedVersion != version, !app.path.contains("/AppTranslocation/"),
            FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
            FileManager.default.isWritableFile(atPath: app.path)
        else { return nil }
        let home = home(for: app)
        return home == app ? nil : home
    }

    /// Called first thing when Yap is opened as an app. Does not return when the app moves: a helper
    /// waits for this process to end, renames the app and opens it again.
    static func moveIfNeeded(arguments: [String], defaults: UserDefaults = .standard) {
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard app.pathExtension == "app",
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            app.lastPathComponent == formerName,
            let destination = destinationAtLaunch(
                app: app, version: version, isOfficial: Updater.teamIdentifier(of: app) == Updater.officialTeamID,
                fromLaunchServices: getppid() == 1, triedVersion: defaults.string(forKey: triedKey))
        else { return }
        defaults.set(version, forKey: triedKey)
        rememberLoginItem(defaults: defaults)
        defaults.synchronize()
        do {
            try launchHelper(from: app, to: destination, pid: ProcessInfo.processInfo.processIdentifier, arguments: arguments)
        } catch {
            Log.info("rename: could not start the helper: \(error.localizedDescription)")
            return
        }
        Log.info("rename: \(formerName) becomes \(name); restarting")
        exit(0)
    }

    /// Waits for the app to end, renames it and opens it. Whatever goes wrong, the app is there under
    /// one of its names and is opened.
    static let script = """
        #!/bin/sh
        # alo: rename Yap.app to alo.app once it has quit.
        PID="$1"; FROM="$2"; TO="$3"; OPEN="$4"; shift 4
        i=0
        while kill -0 "$PID" 2>/dev/null; do
          if [ "$i" -ge 300 ]; then exit 1; fi
          sleep 0.1
          i=$((i + 1))
        done
        # Never into, or over, something that turned up there since.
        if [ -e "$TO" ] || [ -L "$TO" ] || ! mv "$FROM" "$TO"; then
          "$OPEN" -n "$FROM" --args "$@"
          exit 1
        fi
        if ! "$OPEN" -n "$TO" --args "$@"; then
          mv "$TO" "$FROM"
          "$OPEN" -n "$FROM" --args "$@"
          exit 1
        fi
        exit 0
        """

    private static func launchHelper(from app: URL, to destination: URL, pid: Int32, arguments: [String]) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "alo-rename", String(pid), app.path, destination.path, "/usr/bin/open"] + arguments
        helper.currentDirectoryURL = URL(fileURLWithPath: "/")
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }

    // MARK: Start at login

    /// macOS keeps the login item by bundle identifier, and may still let go of it when the app is
    /// renamed. What it was is written down before, and looked at after.
    static func rememberLoginItem(defaults: UserDefaults = .standard, isEnabled: () -> Bool = { LoginItem.isEnabled }) {
        if isEnabled() { defaults.set(true, forKey: loginItemKey) }
    }

    /// Puts "Start alo at login" back when it was on before the rename and is off now.
    static func restoreLoginItem(
        app: URL = Bundle.main.bundleURL, defaults: UserDefaults = .standard, isEnabled: () -> Bool = { LoginItem.isEnabled },
        enable: () -> Void = { LoginItem.setEnabled(true) }
    ) {
        guard app.lastPathComponent != formerName, defaults.bool(forKey: loginItemKey) else { return }
        defaults.removeObject(forKey: loginItemKey)
        if !isEnabled() { enable() }
    }

    // MARK: Two copies

    /// `Yap.app` beside an `alo.app` that was dragged in by hand: the same app, no newer than this
    /// one. Nil for anything else that may be there.
    static func formerCopy(beside app: URL, isOfficial: (URL) -> Bool = { Updater.teamIdentifier(of: $0) == Updater.officialTeamID }) -> URL? {
        guard app.lastPathComponent == name, let mine = version(of: app), let identifier = bundleIdentifier(of: app) else { return nil }
        let former = app.deletingLastPathComponent().appendingPathComponent(formerName, isDirectory: true)
        guard bundleIdentifier(of: former) == identifier, let theirs = version(of: former), theirs <= mine, isOfficial(app), isOfficial(former)
        else { return nil }
        return former
    }

    /// The former copy still runs, so it holds the hotkey and this one would only bring it forward.
    /// It is asked to quit, as from its menu, unless it is recording a meeting. True when it has.
    static func retire(
        _ running: NSRunningApplication, beside app: URL = Bundle.main.bundleURL.resolvingSymlinksInPath(), isRecording: Bool
    ) -> Bool {
        guard !isRecording, let former = formerCopy(beside: app),
            running.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == former.standardizedFileURL, running.terminate()
        else { return false }
        for _ in 0..<100 where !running.isTerminated {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return running.isTerminated
    }

    /// After a launch, off the main thread: what a rename or a second copy left to put right.
    static func tidyUp() {
        if formerCopy(beside: Bundle.main.bundleURL.resolvingSymlinksInPath()) != nil {
            rememberLoginItem()
            trashFormerCopy()
        }
        restoreLoginItem()
    }

    /// Moves the former copy to the Trash, where it can be got back. It has the same bundle
    /// identifier, and macOS would open either of the two.
    private static func trashFormerCopy(beside app: URL = Bundle.main.bundleURL.resolvingSymlinksInPath()) {
        guard let former = formerCopy(beside: app),
            !NSWorkspace.shared.runningApplications.contains(where: {
                $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == former.standardizedFileURL
            })
        else { return }
        do {
            try FileManager.default.trashItem(at: former, resultingItemURL: nil)
            Log.info("rename: the former \(formerName) is in the Trash")
        } catch {
            Log.info("rename: the former \(formerName) could not be moved to the Trash: \(error.localizedDescription)")
        }
    }
}

/// "Yap is now alo", once, for people who had it under the former name.
enum RenameNotice {
    static let title = "Yap is now alo"
    static let body = "The same app, with the same journal, vault and settings, all still on this Mac. Only the name is new."
    static let notificationIdentifier = "yap.renamed-to-alo"

    /// - `pending`: for somebody who had Yap; not on screen yet.
    /// - `done`: shown, or never meant for them.
    enum State: String { case pending, done }

    private static let key = "yap.renameNotice"

    static func state(in defaults: UserDefaults = .standard) -> State? {
        defaults.string(forKey: key).flatMap(State.init)
    }

    /// Decides once, at the first launch of a version called alo, and before it has written anything
    /// itself: from then on a new install has data as well. True in that one launch, and only for
    /// somebody who had Yap.
    @discardableResult
    static func settle(defaults: UserDefaults = .standard, hadYap: () -> Bool = { hasEarlierData() }) -> Bool {
        guard defaults.string(forKey: key) == nil else { return false }
        let isUpgrade = hadYap()
        defaults.set((isUpgrade ? State.pending : .done).rawValue, forKey: key)
        return isUpgrade
    }

    /// It was on screen, or closed.
    static func finish(defaults: UserDefaults = .standard) {
        defaults.set(State.done.rawValue, forKey: key)
    }

    /// Whether an earlier version ran here: its settings, what it kept, or a mark its first launch left.
    static func hasEarlierData(
        config: URL = Paths.config, support: URL = Paths.support, defaults: UserDefaults = .standard
    ) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: config.path)
            || ["history.jsonl", "state.json", "Meetings"].contains { fm.fileExists(atPath: support.appendingPathComponent($0).path) }
            || defaults.object(forKey: Config.defaultLocalPolishMigrationKey) != nil
    }
}
