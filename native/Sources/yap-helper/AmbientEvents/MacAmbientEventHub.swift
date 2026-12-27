import Darwin
import Foundation

// `yap event wait`: a coding agent waits on a socket, and the app answers when the rule fires. What
// happened goes from the app to the waiting process and is never written to a file.

private enum MacAmbientEventSocket {
    static func address(_ url: URL) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: path) }
        return address
    }

    static func with<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = address
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func isSameUser(_ descriptor: Int32) -> Bool {
        var user: uid_t = 0, group: gid_t = 0
        return getpeereid(descriptor, &user, &group) == 0 && user == geteuid()
    }

    /// A line to somebody who may have gone: that is no reason for Yap to go too.
    static func send(_ line: String, to descriptor: Int32) -> Bool {
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var bytes = Array((line + "\n").utf8)[...]
        while !bytes.isEmpty {
            let sent = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if sent < 0, errno == EINTR { continue }
            guard sent > 0 else { return false }
            bytes = bytes.dropFirst(sent)
        }
        return true
    }
}

/// The app's end. Only this user's processes get on.
final class MacAmbientEventHub: @unchecked Sendable {
    static var socketURL: URL { Paths.support.appendingPathComponent("ambient-events.sock") }
    private static let maxWaiting = 64

    private struct Waiting {
        var ruleID: String?
        var source: DispatchSourceRead
    }

    private let url: URL
    private let queue = DispatchQueue(label: "yap.ambient-events.hub")
    private var listener: DispatchSourceRead?
    private var waiting: [Int32: Waiting] = [:]

    init(url: URL = MacAmbientEventHub.socketURL) { self.url = url }

    deinit {
        listener?.cancel()
        waiting.values.forEach { $0.source.cancel() }
    }

    @discardableResult
    func start() -> Bool {
        queue.sync {
            guard listener == nil, let address = MacAmbientEventSocket.address(url) else { return listener != nil }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            unlink(url.path)
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            let mask = umask(0o177)
            let isBound = MacAmbientEventSocket.with(address) { bind(descriptor, $0, $1) } == 0
            umask(mask)
            guard isBound, listen(descriptor, 16) == 0 else {
                close(descriptor)
                Log.info("ambient events: the socket could not be opened (errno \(errno))")
                return false
            }
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL, 0) | O_NONBLOCK)
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.accept(on: descriptor) }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            listener = source
            return true
        }
    }

    func stop() {
        queue.sync {
            guard listener != nil else { return }
            listener?.cancel()
            listener = nil
            waiting.values.forEach { $0.source.cancel() }
            waiting = [:]
            unlink(url.path)
        }
    }

    private func accept(on listener: Int32) {
        while true {
            let descriptor = Darwin.accept(listener, nil, nil)
            guard descriptor >= 0 else { return }
            guard MacAmbientEventSocket.isSameUser(descriptor), waiting.count < Self.maxWaiting else {
                close(descriptor)
                continue
            }
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL, 0) | O_NONBLOCK)
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.read(descriptor) }
            source.setCancelHandler { close(descriptor) }
            waiting[descriptor] = Waiting(ruleID: nil, source: source)
            source.resume()
        }
    }

    /// The id of the rule, in one line. Anything after it, also that nobody is there any more, ends it.
    private func read(_ descriptor: Int32) {
        var buffer = [UInt8](repeating: 0, count: 256)
        let count = Darwin.read(descriptor, &buffer, buffer.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0, var entry = waiting[descriptor], entry.ruleID == nil, buffer[count - 1] == 0x0A,
              case let id = String(decoding: buffer[..<(count - 1)], as: UTF8.self), AmbientEventRule.isValidID(id),
              MacAmbientEventSocket.send("ok", to: descriptor) else { return drop(descriptor) }
        entry.ruleID = id
        waiting[descriptor] = entry
    }

    private func drop(_ descriptor: Int32) { waiting.removeValue(forKey: descriptor)?.source.cancel() }

    /// Hands `firing` to everybody who waits for its rule, and lets them go.
    func publish(_ firing: AmbientEventFiring) {
        queue.async { [self] in
            for (descriptor, entry) in waiting where entry.ruleID == firing.ruleID {
                _ = MacAmbientEventSocket.send(firing.jsonLine, to: descriptor)
                drop(descriptor)
            }
        }
    }

    /// For tests: how many wait for `id` now.
    func waitingCount(for id: String) -> Int { queue.sync { waiting.values.filter { $0.ruleID == id }.count } }
}

/// The command's end.
enum MacAmbientEventWait {
    enum Outcome: Equatable {
        case fired(String)
        case timedOut
        /// Yap is not running, or went away and did not come back.
        case notRunning
        case ended(String)
    }

    /// How often it is looked whether the rule is still there, and Yap.
    private static let lookSeconds = 5.0

    /// Sleeps in the kernel until the rule fires. Blocking.
    ///
    /// - Parameter problem: why there is no point in waiting any longer. Nil while there is.
    static func wait(
        for id: String, seconds: Double?, socketURL: URL = MacAmbientEventHub.socketURL, lookSeconds: Double = MacAmbientEventWait.lookSeconds,
        problem: () -> String?
    ) -> Outcome {
        let end = seconds.map { ProcessInfo.processInfo.systemUptime + $0 }
        func left() -> Double { end.map { $0 - ProcessInfo.processInfo.systemUptime } ?? .infinity }
        var hasConnected = false, misses = 0
        while true {
            if let problem = problem() { return .ended(problem) }
            guard left() > 0 else { return .timedOut }
            guard let descriptor = connect(id, socketURL) else {
                misses += 1
                // Yap may be restarting for an update: it is given a minute.
                guard hasConnected, Double(misses) * lookSeconds < 60 else { return .notRunning }
                usleep(UInt32(min(lookSeconds, max(0.01, left())) * 1_000_000))
                continue
            }
            hasConnected = true
            misses = 0
            defer { close(descriptor) }
            var line: [UInt8] = []
            reading: while true {
                var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&poller, 1, Int32(max(1, min(lookSeconds, left()) * 1_000)))
                if ready < 0, errno == EINTR { continue }
                guard ready > 0 else {
                    if let problem = problem() { return .ended(problem) }
                    guard left() > 0 else { return .timedOut }
                    continue
                }
                var buffer = [UInt8](repeating: 0, count: 4_096)
                let count = read(descriptor, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break reading }
                line += buffer[..<count]
                while let newline = line.firstIndex(of: 0x0A) {
                    let text = String(decoding: line[..<newline], as: UTF8.self)
                    line.removeSubrange(...newline)
                    if text != "ok" { return .fired(text) }
                }
            }
        }
    }

    private static func connect(_ id: String, _ url: URL) -> Int32? {
        guard let address = MacAmbientEventSocket.address(url) else { return nil }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        guard MacAmbientEventSocket.with(address, { Darwin.connect(descriptor, $0, $1) }) == 0, MacAmbientEventSocket.isSameUser(descriptor),
              MacAmbientEventSocket.send(id, to: descriptor) else {
            close(descriptor)
            return nil
        }
        return descriptor
    }
}
