import ARKit
import CoreImage
import Foundation
import YapSpaces

/// Looks at what a pin was put on, and after a scan for where that is now. One look at a time, away from the main
/// thread. Everything it sees stays on this iPhone, and nothing says what a thing is.
@MainActor
final class YapSpaceObjectAnchorService {
    /// Whether anybody still waits for what is being looked at.
    private final class Turn: @unchecked Sendable {
        private let lock = NSLock()
        private var ended = false
        var isOver: Bool { lock.withLock { ended } }
        func end() { lock.withLock { ended = true } }
    }

    private let queue = DispatchQueue(label: "com.yap.spaces.objects", qos: .utility)
    private var turn = Turn()

    /// Privacy Lock went on. What is under way gives up before its next picture, and nothing of it is kept.
    func stop() {
        turn.end()
        turn = Turn()
    }

    /// - Parameters:
    ///   - look: gets eyes that shut under Privacy Lock, as it is saved.
    ///   - done: on the main thread, unless the lock went on meanwhile.
    fileprivate func run<T: Sendable>(
        _ gate: YapSpaceGate, _ look: @escaping @Sendable (YapSpaceObjectSight) -> T?, done: @escaping @MainActor (T) -> Void
    ) {
        let turn = turn
        queue.async {
            let isOver: @Sendable () -> Bool = { turn.isOver || gate.isLocked }
            guard !isOver(), let found = look(YapSpaceObjectSight(isOver: isOver)) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { if !isOver() { done(found) } } }
        }
    }

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// The picture the camera has now, copied: ARKit has only a few of them and wants them back.
    static func keyframe(_ frame: ARFrame) -> YapSpaceKeyframe? {
        guard case .normal = frame.camera.trackingState else { return nil }
        let size = frame.camera.imageResolution, scale = min(1, 960 / max(size.width, size.height, 1))
        let image = CIImage(cvPixelBuffer: frame.capturedImage).transformed(by: .init(scaleX: scale, y: scale))
        guard let picture = context.createCGImage(image, from: image.extent) else { return nil }
        return YapSpaceKeyframe(picture: picture, cameraToWorld: frame.camera.transform, intrinsics: frame.camera.intrinsics, source: size)
    }
}

extension YapSpacesModel {
    /// Has one's own pin stick to what it was put on. Nothing is said when there is no such thing.
    ///
    /// - Parameters:
    ///   - keyframe: what the camera sees, if it is on.
    ///   - orInScan: whether the scan of the room may be asked too.
    func stick(_ id: UUID, in keyframe: YapSpaceKeyframe? = nil, orInScan: Bool = true) {
        guard !isLocked, !gate.isLocked, let opened, let pin = pins.first(where: { $0.id == id }), pin.author == engine.me,
              let space = dimension(opened)?.space, let planes = room(space)?.space.planes else { return }
        // In mid-air there is nothing under it, and a picture alone cannot tell.
        let keyframe = pin.surface == .floating ? nil : keyframe
        let bundle = orInScan ? scanBundle(for: space) : nil
        guard keyframe != nil || bundle != nil else { return }
        let point = pin.foot, position = pin.place.position
        objectAnchors.run(gate, { [engine] sight -> YapSpaceObjectAnchor? in
            guard let anchor = keyframe.flatMap({ sight.anchor(at: point, in: $0) })
                ?? bundle.flatMap({ try? engine.data(of: $0) }).flatMap({ sight.anchor(at: point, inScan: $0, of: planes) }),
                  let others = try? engine.stickingPins(in: space) else { return nil }
            return sight.joined(anchor, at: point, with: others.filter { $0.id != id })
        }, done: { [weak self] anchor in
            guard let self, !self.isLocked, !self.gate.isLocked else { return }
            // Nobody asked for this, so nobody is told when it could not be written down.
            if (try? self.engine.stick(id, to: anchor, at: position, in: opened)) == true { self.reload() }
        })
    }

    /// After a scan: this person's pins go where the things are that they stick to.
    ///
    /// - Parameter planes: of that scan. By the time everything was looked at there may be a newer one.
    func follow(_ bundle: Data, of planes: [YapSpacePlane], in space: String) {
        guard !isLocked, !gate.isLocked, let anchors = try? engine.stickingPins(in: space).compactMap(\.objectAnchor), !anchors.isEmpty else { return }
        followed = nil
        objectAnchors.run(gate, { $0.candidates(inScan: bundle, for: anchors) }, done: { [weak self] candidates in
            guard let self, !self.isLocked, !self.gate.isLocked, self.room(space)?.space.planes == planes,
                  let moved = try? self.engine.follow(candidates, in: space), !moved.isEmpty else { return }
            self.reload()
            self.followed = (space, moved.count)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                if self?.followed?.space == space { self?.followed = nil }
            }
        })
    }
}
