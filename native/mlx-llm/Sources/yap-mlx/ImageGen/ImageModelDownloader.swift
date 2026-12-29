import Foundation
import YapMLXCore

/// Downloads one image model into its folder with atomic `.part` renames and byte-level progress. Files
/// that are already complete are kept, and a complete HF Hub snapshot is used as it is.
struct ImageModelDownloader: Sendable {
    let paths: ImageModelPaths

    init(model: LocalImageModelID, cacheDir: URL? = nil) {
        self.paths = ImageModelPaths(model: model, root: cacheDir)
    }

    var status: ImageModelStatus { paths.status() }

    func deleteCache() throws {
        try paths.deleteCache()
    }

    /// Resolves the ready model directory without downloading, returning `nil` if not yet downloaded.
    func resolveExistingModelDir(overridePath: String? = nil) -> URL? {
        if let overridePath, !overridePath.isEmpty {
            let expanded = (overridePath as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            let candidate = ImageModelPaths(model: paths.model, root: url)
            if candidate.isCachedLocally() {
                return url
            }
            return nil
        }
        return paths.resolvedRoot(allowHuggingFaceFallback: true)
    }

    /// Ensures all files of the model exist on disk (or reuses an existing complete HF snapshot).
    func ensureDownloaded(
        progressHandler: (@Sendable (_ completedBytes: Int64, _ totalBytes: Int64) -> Void)? = nil
    ) async throws -> URL {
        let fm = FileManager.default
        let totalBytes = paths.model.expectedTotalBytes

        if let existing = paths.resolvedRoot(allowHuggingFaceFallback: true, fileManager: fm) {
            progressHandler?(totalBytes, totalBytes)
            return existing
        }

        try fm.createDirectory(at: paths.root, withIntermediateDirectories: true)

        let tracker = ImageByteProgress(total: totalBytes) { done, total in
            progressHandler?(done, total)
        }

        for spec in paths.model.requiredComponents {
            try Task.checkCancellation()
            let destination = paths.root.appendingPathComponent(spec.relativePath)

            if let attrs = try? fm.attributesOfItem(atPath: destination.path),
               let size = attrs[.size] as? NSNumber,
               size.int64Value == spec.expectedBytes
            {
                tracker.finish(file: spec.relativePath, bytes: spec.expectedBytes)
                continue
            }

            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

            var components = URLComponents(url: HubDownloader.endpoint, resolvingAgainstBaseURL: false)!
            components.path = "/\(paths.model.repoID)/resolve/\(paths.model.revision)/\(spec.relativePath)"
            guard let url = components.url else {
                throw ImageModelError.downloadFailed("Invalid download URL for \(spec.relativePath)")
            }

            try await AtomicFileDownload.fetch(url, to: destination) { written in
                tracker.update(file: spec.relativePath, bytes: min(written, spec.expectedBytes))
            }
            tracker.finish(file: spec.relativePath, bytes: spec.expectedBytes)
        }

        return paths.root
    }
}

private final class ImageByteProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var perFile: [String: Int64] = [:]
    private let total: Int64
    private let handler: @Sendable (Int64, Int64) -> Void

    init(total: Int64, handler: @escaping @Sendable (Int64, Int64) -> Void) {
        self.total = max(1, total)
        self.handler = handler
    }

    func update(file: String, bytes: Int64) {
        lock.lock()
        perFile[file] = bytes
        let done = min(total, perFile.values.reduce(0, +))
        lock.unlock()
        handler(done, total)
    }

    func finish(file: String, bytes: Int64) {
        update(file: file, bytes: bytes)
    }
}

private final class AtomicFileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var moveError: Error?

    private init(destination: URL, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    static func fetch(
        _ url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let delegate = AtomicFileDownload(destination: destination, onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 6 * 60 * 60
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        HubDownloader.authorize(&request)
        let task = session.downloadTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.lock.lock()
                delegate.continuation = continuation
                delegate.lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func complete(_ result: Result<Void, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            moveError = ImageModelError.downloadFailed("HTTP \(http.statusCode) downloading \(destination.lastPathComponent)")
            return
        }
        do {
            let fm = FileManager.default
            let partURL = destination.appendingPathExtension("part")
            try? fm.removeItem(at: partURL)
            try fm.moveItem(at: location, to: partURL)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: partURL, to: destination)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            complete(.failure(error))
        } else if let moveError {
            complete(.failure(moveError))
        } else {
            complete(.success(()))
        }
    }
}
