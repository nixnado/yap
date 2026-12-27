import Foundation

/// Why nothing was put on the watch, or no more of it.
public enum AloInstallFailure: Error, Equatable, Sendable {
    /// Privacy Lock is on, or nobody can tell whether it is.
    case locked
    /// Not a board there is an `alo os` for, or one that is not certain.
    case unknownWatch
    /// `obelix@pvt2`, for now.
    case notYet(AloWatchBoard)
    case wrongBoard
    /// The watch is in recovery: only PebbleOS brings it out of there.
    case inRecovery
    /// It has no second half to write to while it runs from the first.
    case oneSlot
    /// The watch turned it down.
    case refused
    case lowBattery
    case crowded
    case lost
    case badFile
    case notForThisWatch
    case cancelled

    init(_ error: Error) {
        switch error {
        case let error as AloInstallFailure: self = error
        case PebbleSession.Failure.crowded: self = .crowded
        case PebbleSession.Failure.refused: self = .refused
        case is PebbleSession.Failure: self = .lost
        case AloFirmwareBundle.Failure.wrongBoard: self = .wrongBoard
        case is AloFirmwareBundle.Failure: self = .badFile
        case PebbleAppBundle.Failure.notForThisWatch: self = .notForThisWatch
        case is PebbleAppBundle.Failure: self = .badFile
        case is CancellationError: self = .cancelled
        default: self = .lost
        }
    }
}

/// Puts an `alo os` on a watch, on the half of its flash that is not running. The half that runs stays as it is until
/// the new one is there as a whole, so breaking off at any point changes nothing on the watch.
@MainActor
public struct AloFirmwareInstaller {
    let session: PebbleSession
    var policy = AloInstallPolicy.standard
    var timing = PebbleTransfer.Timing()
    /// Privacy Lock as it is saved, read each time.
    let isLocked: () -> Bool

    /// Which board this is, and where to write. Throws unless every part of what the watch says fits together.
    ///
    /// - Parameter info: what the alo service says of the same watch, when it has one.
    nonisolated static func target(_ version: PebbleWatchVersion, info: AloWatchInfo?, policy: AloInstallPolicy) throws -> (board: AloWatchBoard, slot: Int) {
        guard let board = version.board else { throw AloInstallFailure.unknownWatch }
        guard !version.running.isRecovery else { throw AloInstallFailure.inRecovery }
        // Without a recovery firmware of its own board there is no way back.
        guard version.recovery.platform == version.running.platform, info == nil || info?.board == board else { throw AloInstallFailure.unknownWatch }
        guard policy.allows(board) else { throw AloInstallFailure.notYet(board) }
        guard let running = version.running.slot else { throw AloInstallFailure.oneSlot }
        return (board, 1 - running)
    }

    private func requireOpen() throws {
        if isLocked() { throw AloInstallFailure.locked }
        try Task.checkCancellation()
    }

    /// - Parameter progress: from 0 to 1. It begins further on when some of it is there from before.
    func install(_ bundle: AloFirmwareBundle, info: AloWatchInfo?, progress: @escaping (Double) -> Void) async throws {
        do {
            try requireOpen()
            // Asked of the watch anew, whatever was known of it: another one may have come in its place.
            let version = try await session.watchVersion()
            let (board, slot) = try Self.target(version, info: info, policy: policy)
            guard bundle.board == board, let image = bundle.images[slot] else { throw AloInstallFailure.wrongBoard }
            let there = try await resumePoint(for: image)
            let already = there.firmware + there.resources, total = Double(image.count)
            try requireOpen()
            let started = try await session.ask(
                PebbleRequest.firmwareStart(there: already, toCome: image.count - already), on: PebbleMessage.Endpoint.system, timeout: 30
            ) { $0.count >= 3 && $0[$0.startIndex + 1] == 0x0A }
            // 1 is "running". Anything else is a watch that does not want to, or is at it already.
            guard started[started.startIndex + 2] == 1 else { throw AloInstallFailure.refused }
            var sent = already
            progress(Double(sent) / total)
            do {
                let transfer = PebbleTransfer(session: session, timing: timing, mayGoOn: requireOpen) {
                    sent += $0
                    progress(Double(sent) / total)
                }
                let firmware = try await transfer.put(
                    image.firmware, PebblePutBytes.begin(.firmware, count: image.firmware.count - there.firmware, offset: there.firmware),
                    from: there.firmware)
                let resources = try await transfer.put(
                    image.resources, PebblePutBytes.begin(.systemResources, count: image.resources.count - there.resources, offset: there.resources),
                    from: there.resources)
                // Both are there and read back right. From here on it counts.
                try await transfer.install(firmware)
                try await transfer.install(resources)
                session.send(PebbleRequest.firmwareDone)
            } catch {
                // The watch goes back to its watchface, and keeps what it has for the next time.
                if session.isOpen { session.send(PebbleRequest.firmwareFailed) }
                throw error
            }
        } catch { throw AloInstallFailure(error) }
    }

    private func resumePoint(for image: AloFirmwareBundle.Image) async throws -> (firmware: Int, resources: Int) {
        let answer: Data
        do {
            answer = try await session.ask(PebbleRequest.firmwareStatus, on: PebbleMessage.Endpoint.system, timeout: 20) {
                $0.count >= 2 && $0[$0.startIndex + 1] == 0x0C
            }
        } catch PebbleSession.Failure.timeout { return (0, 0) }
        guard let there = PebbleFirmwareProgress(answer) else { return (0, 0) }
        return (there.firmware.resumePoint(in: image.firmware), there.resources.resumePoint(in: image.resources))
    }
}

/// Puts apps and watchfaces on a watch, and takes them off. No Pebble app has to be there.
@MainActor
public struct PebbleAppInstaller {
    let session: PebbleSession
    var timing = PebbleTransfer.Timing()
    let isLocked: () -> Bool

    private func requireOpen() throws {
        if isLocked() { throw AloInstallFailure.locked }
        try Task.checkCancellation()
    }

    /// Lists the app on the watch and starts it, whereupon the watch asks for its files.
    func install(_ bundle: PebbleAppBundle, progress: @escaping (Double) -> Void) async throws {
        do {
            try requireOpen()
            try await change { PebbleRequest.insert(app: bundle.header, token: $0) }
            try requireOpen()
            let id = bundle.header.id
            let asked = try await session.ask(PebbleRequest.start(app: id), on: PebbleMessage.Endpoint.appFetch, timeout: 15)
            guard let fetch = PebbleAppFetch(PebbleMessage(PebbleMessage.Endpoint.appFetch, asked)) else { throw AloInstallFailure.refused }
            guard fetch.id == id else {
                session.send(PebbleRequest.fetch(.unknownApp))
                throw AloInstallFailure.refused
            }
            try await send(bundle, as: fetch.number, progress: progress)
        } catch { throw AloInstallFailure(error) }
    }

    /// The files, for a watch that asked for them.
    func send(_ bundle: PebbleAppBundle, as number: UInt32, progress: @escaping (Double) -> Void) async throws {
        do {
            try requireOpen()
            session.send(PebbleRequest.fetch(.starting))
            var sent = 0
            let transfer = PebbleTransfer(session: session, timing: timing, mayGoOn: requireOpen) {
                sent += $0
                progress(Double(sent) / Double(bundle.count))
            }
            let parts: [(PebblePutBytes.Object, Data?)] = [(.app, bundle.program), (.appResources, bundle.resources), (.worker, bundle.worker)]
            for (object, data) in parts {
                guard let data else { continue }
                try await transfer.install(transfer.put(data, PebblePutBytes.begin(object, count: data.count, app: number)))
            }
        } catch { throw AloInstallFailure(error) }
    }

    /// One that is not on the watch any more is as good as removed.
    func remove(_ id: UUID) async throws {
        do {
            try requireOpen()
            try await change(isGoneFine: true) { PebbleRequest.remove(app: id, token: $0) }
        } catch { throw AloInstallFailure(error) }
    }

    private func change(isGoneFine: Bool = false, _ message: (UInt16) -> PebbleMessage) async throws {
        let token = UInt16.random(in: 1...UInt16.max)
        let answer = try await session.ask(message(token), on: PebbleMessage.Endpoint.blobDB, timeout: 15) { payload in
            var reader = AloByteReader(payload)
            return (try? reader.little(UInt16.self)) == token
        }
        // 1 is done, 6 is no such app.
        guard answer.count == 3, let result = answer.last, result == 1 || isGoneFine && result == 6 else { throw PebbleSession.Failure.refused }
    }
}
