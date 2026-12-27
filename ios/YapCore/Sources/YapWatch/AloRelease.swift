import Foundation

/// What the latest release of `alo os` has for a board: a name, and what the file has to add up to. `AloReleaseFeed` makes
/// one out of nothing but a list that is signed.
public struct AloRelease: Equatable, Sendable {
    public let version: AloOSVersion
    let board: AloWatchBoard
    let name: String
    let sha256: Data

    /// Out of the release's `SHA256SUMS`: one line each, the digest in hex and the name of the file.
    ///
    /// Nil unless there is exactly one file for this board. The name has to say so in full: `getafix_dvt` is not found
    /// in `getafix_dvt2`.
    init?(sums: String, board: AloWatchBoard) {
        var found: [AloRelease] = []
        for line in sums.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " *")) }
            guard parts.count == 2, let digest = Self.digest(parts[0]), let release = AloRelease(name: parts[1], sha256: digest, board: board) else { continue }
            found.append(release)
        }
        guard found.count == 1 else { return nil }
        self = found[0]
    }

    /// `normal_getafix_dvt2_v4.48.0-alo-os-0.1.0-dirty.pbz`. Not the halves of one, which are in a folder.
    private init?(name: String, sha256: Data, board: AloWatchBoard) {
        let start = "normal_\(board.hardware)_v"
        guard name.hasPrefix(start), name.hasSuffix(".pbz"), name.utf8.count < 128,
              name.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || [0x2D, 0x2E, 0x5F].contains($0) }),
              !name.contains(".."), !name.contains("_slot"), let version = AloOSVersion(tag: name) else { return nil }
        (self.name, self.sha256, self.board, self.version) = (name, sha256, board, version)
    }

    private static func digest(_ text: String) -> Data? {
        let digits = Array(text.utf8)
        guard digits.count == 64 else { return nil }
        var data = Data()
        for index in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(String(decoding: digits[index...index + 1], as: UTF8.self), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }
}

/// Gets `alo os` when somebody asks for it. None of it comes with the app.
public struct AloReleaseFeed: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case locked
        /// There is no release, or none for this board.
        case nothingThere
        case offline
        /// The list of checksums has no signature, or not that of who makes `alo os`.
        case notSigned
        case wrongFile
    }

    /// Where the releases are. The firmware is as open as the app is.
    static let folder = URL(string: "https://github.com/xrehpicx/alo-os/releases/latest/download/")!
    static let maxSumsBytes = 64 * 1024

    let load: @Sendable (URL, Int) async throws -> Data
    let key: AloReleaseKey
    /// Privacy Lock as it is saved, read each time.
    let isLocked: @Sendable () -> Bool

    init(isLocked: @escaping @Sendable () -> Bool, key: AloReleaseKey = .alo, load: @escaping @Sendable (URL, Int) async throws -> Data) {
        self.isLocked = isLocked
        self.key = key
        self.load = load
    }

    public init(isLocked: @escaping @Sendable () -> Bool) { self.init(isLocked: isLocked) { try await AloDownload.data($0, limit: $1) } }

    private func get(_ name: String, limit: Int) async throws -> Data {
        guard !isLocked() else { throw Failure.locked }
        let data = try await load(Self.folder.appendingPathComponent(name), limit)
        guard !isLocked() else { throw Failure.locked }
        return data
    }

    /// Before a name or a number on the list is believed, and before anything else is fetched, it has to be signed.
    public func latest(for board: AloWatchBoard) async throws -> AloRelease {
        let sums = try await get("SHA256SUMS", limit: Self.maxSumsBytes), signature: Data
        do { signature = try await get("SHA256SUMS.sig", limit: AloReleaseKey.signatureBytes) } catch Failure.nothingThere, Failure.wrongFile {
            throw Failure.notSigned
        }
        guard key.hasSigned(sums, signature) else { throw Failure.notSigned }
        guard let release = AloRelease(sums: String(decoding: sums, as: UTF8.self), board: board) else { throw Failure.nothingThere }
        return release
    }

    /// The firmware, checked as a whole.
    public func bundle(_ release: AloRelease) async throws -> AloFirmwareBundle {
        let data = try await get(release.name, limit: AloFirmwareBundle.maxBytes)
        do { return try AloFirmwareBundle(data, sha256: release.sha256, for: release.board) } catch { throw Failure.wrongFile }
    }
}

/// One download that is kept nowhere: no cookies, no cache, and only from where releases are.
private final class AloDownload: NSObject, URLSessionTaskDelegate {
    static func data(_ url: URL, limit: Int) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let file: URL, response: URLResponse
        do { (file, response) = try await session.download(from: url, delegate: AloDownload()) } catch {
            if Task.isCancelled { throw CancellationError() }
            throw AloReleaseFeed.Failure.offline
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let status = (response as? HTTPURLResponse)?.statusCode, let last = response.url, isAllowed(last) else { throw AloReleaseFeed.Failure.offline }
        guard status == 200 else { throw status == 404 ? AloReleaseFeed.Failure.nothingThere : .offline }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? nil
        guard let size, size <= limit, let data = try? Data(contentsOf: file) else { throw AloReleaseFeed.Failure.wrongFile }
        return data
    }

    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(Self.isAllowed) == true ? request : nil)
    }
}
