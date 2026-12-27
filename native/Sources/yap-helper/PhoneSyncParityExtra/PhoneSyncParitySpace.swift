import Foundation

// `POST /v1/compute/reconstruct-space`: runs pure-Metal differentiable 3DGS training on a paired
// iPhone's `.yapscan` bundle and returns a photo-sharp binary `.ply` splat cloud.
// Works strictly on what the iPhone sent (no Mac vault/archive touched, nothing written to disk).
// Runs on Metal GPU only (never ANE), and stops cooperatively if a dictation starts on this Mac or
// Privacy Lock goes on.

extension PhoneSyncParityHandler {
    static let maxSpaceScanBytes = 25 * 1024 * 1024

    func reconstructSpace(_ body: Data) async throws -> PhoneSyncHTTPResponse {
        // Accepts raw `.yapscan` binary (`YSCN...`, application/octet-stream) to avoid 33% base64 overhead
        // and stay well under the 40 MB E2EE envelope for both request and `.ply` response.
        guard body.count >= 12,
              body.count <= Self.maxSpaceScanBytes,
              body.prefix(4).elementsEqual("YSCN".utf8) else {
            throw PhoneSyncParityFailure.invalid
        }
        let ply = try await inComputeSlot(.spaceReconstruct) {
            try await self.whileAllowed(.reconstructSpace) { try await self.host.reconstructSpace(body) }
        }
        guard ply.count >= 16,
              ply.count <= SpaceSplatTrainer.maxOutputPLYBytes,
              ply.prefix(3).elementsEqual("ply".utf8) else {
            throw PhoneSyncParityFailure.unavailable
        }
        return PhoneSyncHTTPResponse(
            status: 200,
            body: ply,
            contentType: "application/octet-stream"
        )
    }
}

private final class SpaceReconstructCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        let v = cancelled
        lock.unlock()
        return v
    }

    func isAllowed(isPrivacyLocked: () -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        if isPrivacyLocked() {
            cancelled = true
            return false
        }
        return true
    }

    /// Synchronizes cancellation + persisted Privacy Lock re-read with `MTLCommandBuffer.commit()`.
    /// Once `cancel()` or a Privacy Lock transition observes the lock, no further GPU command is submitted.
    func commitIfAllowed(isPrivacyLocked: () -> Bool, _ submit: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        if isPrivacyLocked() {
            cancelled = true
            return false
        }
        submit()
        return true
    }
}

extension PhoneSyncParityLive {
    /// - Parameter isPrivacyLocked: checked under a synchronized gate right before the trainer begins and
    ///   again coupled directly to every `MTLCommandBuffer.commit()` alongside task cancellation so no GPU
    ///   command can be submitted after Privacy Lock engages or `whileAllowed` cancels the task.
    static func reconstructSpace(_ yapscan: Data, isPrivacyLocked: @escaping @Sendable () -> Bool) async throws -> Data {
        try Task.checkCancellation()
        let cancelFlag = SpaceReconstructCancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        guard cancelFlag.isAllowed(isPrivacyLocked: isPrivacyLocked) else {
                            throw SpaceSplatTrainer.Failure.cancelled
                        }
                        let output = try SpaceSplatTrainer.train(
                            yapscan: yapscan,
                            surroundings: .init(
                                mayTrain: { cancelFlag.isAllowed(isPrivacyLocked: isPrivacyLocked) },
                                commitCommand: { submit in
                                    cancelFlag.commitIfAllowed(isPrivacyLocked: isPrivacyLocked, submit)
                                }
                            ),
                            shouldStop: { cancelFlag.isCancelled }
                        )
                        continuation.resume(returning: output.plyData)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }
}
