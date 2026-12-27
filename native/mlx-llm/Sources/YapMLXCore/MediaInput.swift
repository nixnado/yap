import Darwin
import Foundation

/// One piece of a multimodal message, in the order the caller wrote it.
public enum ChatPart: Hashable, Sendable {
    case text(String)
    case image(MediaSource)
    case audio(MediaSource)

    public var isMedia: Bool {
        if case .text = self { return false }
        return true
    }
}

/// Where an image or a clip comes from. There is deliberately no remote case: `yap-mlx` never fetches.
public enum MediaSource: Hashable, Sendable {
    case data(Data)
    /// An absolute path, not yet checked. `MediaAccess.resolve` turns it into `.data` or refuses.
    case file(String)
}

/// Why a request with an image or a clip was refused.
public enum MediaError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case malformed(String)
    case tooLarge(String)
    case forbidden(String)
    case unsupported(String)
    /// Yap is locked, or its settings could not be read.
    case locked

    public var httpStatus: Int {
        switch self {
        case .malformed, .unsupported: return 400
        case .forbidden: return 403
        case .tooLarge: return 413
        case .locked: return 423
        }
    }

    public var type: String { self == .locked ? "privacy_locked" : "invalid_request_error" }

    public var description: String {
        switch self {
        case .malformed(let m), .tooLarge(let m), .forbidden(let m), .unsupported(let m): return m
        case .locked: return "Privacy Lock is on"
        }
    }

    public var errorDescription: String? { description }
}

public enum MediaLimits {
    public static let maxImages = 4
    public static let maxClips = 4
    public static let maxImageBytes = 20 * 1024 * 1024
    /// 30 s of 48 kHz stereo float is 11.5 MB.
    public static let maxClipBytes = 16 * 1024 * 1024
    /// Header dimensions above this are refused before any pixel is decoded.
    public static let maxImagePixels = 100_000_000
    /// Both models resize below this, so nothing they can see is lost.
    public static let maxDecodedSide = 2048
    /// Gemma 4 hears at most 750 soft tokens of 40 ms per clip.
    public static let maxClipSeconds = 30.0
}

// MARK: - Parsing

enum MediaParser {
    /// Placeholder tokens the chat templates and processors count. Text that spells one out would be
    /// read as another image or clip.
    static let reservedMarkers = [
        "<|image|>", "<|audio|>", "<|video|>", "<|image_pad|>", "<|video_pad|>",
        "<|vision_start|>", "<|vision_end|>",
    ]

    /// Parses one entry of a `content` array, or returns nil for a type `yap-mlx` does not know.
    static func part(_ raw: [String: Any]) throws -> ChatPart? {
        switch raw["type"] as? String ?? "text" {
        case "text":
            return (raw["text"] as? String).map(ChatPart.text)
        case "image_url":
            let url = (raw["image_url"] as? [String: Any])?["url"] as? String ?? raw["image_url"] as? String
            guard let url else { throw MediaError.malformed("`image_url` needs a `url`") }
            return .image(try source(url: url, kind: "image", maxBytes: MediaLimits.maxImageBytes))
        case "input_audio":
            guard let audio = raw["input_audio"] as? [String: Any], let data = audio["data"] as? String else {
                throw MediaError.malformed("`input_audio` needs base64 `data`")
            }
            return .audio(.data(try base64(data[...], kind: "audio", maxBytes: MediaLimits.maxClipBytes)))
        case "audio_url":
            guard let url = (raw["audio_url"] as? [String: Any])?["url"] as? String else {
                throw MediaError.malformed("`audio_url` needs a `url`")
            }
            return .audio(try source(url: url, kind: "audio", maxBytes: MediaLimits.maxClipBytes))
        default:
            return nil
        }
    }

    static func source(url: String, kind: String, maxBytes: Int) throws -> MediaSource {
        if url.lowercased().hasPrefix("data:") {
            guard let comma = url.firstIndex(of: ",") else { throw MediaError.malformed("malformed data URI") }
            let header = url[url.index(url.startIndex, offsetBy: 5)..<comma].lowercased()
            guard header.hasPrefix("\(kind)/"), header.hasSuffix(";base64") else {
                throw MediaError.malformed("data URI must be base64 `\(kind)/*`")
            }
            return .data(try base64(url[url.index(after: comma)...], kind: kind, maxBytes: maxBytes))
        }
        if url.hasPrefix("/") { return .file(try checkedPath(url)) }
        guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "file" else {
            throw MediaError.forbidden("only data URIs and local files are accepted; yap-mlx never fetches a URL")
        }
        guard parts.host == nil || parts.host == "" || parts.host == "localhost",
            parts.query == nil, parts.fragment == nil,
            let path = parts.percentEncodedPath.removingPercentEncoding
        else { throw MediaError.malformed("malformed file URL") }
        return .file(try checkedPath(path))
    }

    private static func checkedPath(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count < Int(PATH_MAX) else {
            throw MediaError.malformed("file path must be absolute")
        }
        return path
    }

    private static func base64(_ text: Substring, kind: String, maxBytes: Int) throws -> Data {
        // Refuse on the encoded length, before a decoded copy exists.
        guard text.utf8.count / 4 * 3 <= maxBytes + 3 else { throw tooLarge(kind, maxBytes) }
        guard let data = Data(base64Encoded: String(text)), !data.isEmpty else {
            throw MediaError.malformed("\(kind) is not valid base64")
        }
        guard data.count <= maxBytes else { throw tooLarge(kind, maxBytes) }
        return data
    }

    static func tooLarge(_ kind: String, _ maxBytes: Int) -> MediaError {
        .tooLarge("\(kind) is larger than \(maxBytes / (1024 * 1024)) MB")
    }
}

// MARK: - Access

/// Decides whether a request may use an image or a clip at all, and reads local files for it.
public struct MediaAccess: Sendable {
    /// Directories local files may come from.
    public var roots: [URL]
    /// Re-read on every call; true also when the state cannot be determined.
    public var isLocked: @Sendable () -> Bool

    public init(roots: [URL], isLocked: @escaping @Sendable () -> Bool) {
        self.roots = roots
        self.isLocked = isLocked
    }

    /// Yap's own support folder plus `extraRoots`, gated by Yap's saved Privacy Lock.
    public static func standard(
        extraRoots: [URL] = [], environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> MediaAccess {
        // Same rule as `Paths.home` in yap-helper.
        var home = FileManager.default.homeDirectoryForCurrentUser
        if let raw = environment["YAP_HOME_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), raw.hasPrefix("/") {
            home = URL(fileURLWithPath: raw, isDirectory: true)
        }
        let config = home.appendingPathComponent(".config/yap/config.json")
        return MediaAccess(
            roots: [home.appendingPathComponent("Library/Application Support/yap", isDirectory: true)] + extraRoots,
            isLocked: { PrivacyLockState.isLocked(configURL: config, environment: environment) })
    }

    public func requireUnlocked() throws {
        if isLocked() { throw MediaError.locked }
    }

    /// Replaces every local file in `request` with its bytes, so nothing after this touches a path again.
    public func resolve(_ request: ChatCompletionRequest) throws -> ChatCompletionRequest {
        try requireUnlocked()
        var request = request
        for m in request.messages.indices {
            for p in request.messages[m].parts.indices {
                switch request.messages[m].parts[p] {
                case .image(.file(let path)):
                    request.messages[m].parts[p] = .image(
                        .data(try read(path, kind: "image", maxBytes: MediaLimits.maxImageBytes)))
                case .audio(.file(let path)):
                    request.messages[m].parts[p] = .audio(
                        .data(try read(path, kind: "audio", maxBytes: MediaLimits.maxClipBytes)))
                default: break
                }
            }
        }
        // The lock may have come on while the files were read.
        try requireUnlocked()
        return request
    }

    /// Opens first and checks what was opened, so a link swapped in between cannot escape the roots.
    func read(_ path: String, kind: String, maxBytes: Int) throws -> Data {
        let refused = MediaError.forbidden("\(kind) file is missing or outside the folders yap-mlx may read")
        // O_NONBLOCK: opening a FIFO must not hang the server.
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw refused }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, let real = Self.path(of: fd),
            roots.contains(where: { Self.contains(real, root: $0) })
        else { throw refused }
        guard info.st_size <= maxBytes else { throw MediaParser.tooLarge(kind, maxBytes) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        // One byte over the limit shows a file that grew after `fstat`.
        guard let data = try? handle.read(upToCount: maxBytes + 1), !data.isEmpty else {
            throw MediaError.malformed("\(kind) file is empty")
        }
        guard data.count <= maxBytes else { throw MediaParser.tooLarge(kind, maxBytes) }
        return data
    }

    private static func path(of fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private static func contains(_ path: String, root: URL) -> Bool {
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard let real = self.path(of: fd), real != "/" else { return false }
        // Bytes, not Characters: "/" followed by a combining mark is a single Character.
        return Array(path.utf8).starts(with: Array((real + "/").utf8))
    }
}

/// Yap's saved Privacy Lock, read from disk each time. Mirrors `JournalCLI.isPrivacyLocked` in
/// yap-helper, and is stricter about damage: only a settings file that does not exist means "not locked".
public enum PrivacyLockState {
    public static func isLocked(configURL: URL, environment: [String: String]) -> Bool {
        if let raw = environment["YAP_PRIVACY_LOCK"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            ["1", "true", "yes", "on"].contains(raw)
        {
            return true
        }
        let data: Data
        do {
            data = try Data(contentsOf: configURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return false
        } catch {
            return true
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        return ["privacyLockEnabled", "ambientEncryptWithSecureEnclave"].contains { key in
            guard let value = object[key] else { return false }
            return (value as? Bool) != false
        }
    }
}
