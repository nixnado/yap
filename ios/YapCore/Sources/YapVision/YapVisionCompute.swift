import CoreML
import Vision

// The Neural Engine is for speech. A dictation, Ambient Listening or a meeting has its words read there, and
// whatever else is put on it makes them wait. So every request the camera makes of Vision is pinned to the
// GPU or the CPU before it is performed.

public enum YapVisionCompute {
    public enum Preference: Sendable {
        /// The GPU, or the CPU where there is none for it.
        case gpu
        /// The CPU alone, for what is quick there and is done many times.
        case cpu
    }

    /// Pins each stage of `request` that can be pinned. A stage that only the Neural Engine can do is left as it
    /// is, and `false` says so: whoever cannot have that does not perform the request.
    @discardableResult
    public static func keepOffNeuralEngine(_ request: VNRequest, preferring preference: Preference = .gpu) -> Bool {
        guard let stages = try? request.supportedComputeStageDevices else { return false }
        var isPinned = true
        for (stage, devices) in stages {
            guard let device = choice(among: devices, preferring: preference) else {
                isPinned = false
                continue
            }
            request.setComputeDevice(device, for: stage)
        }
        return isPinned
    }

    /// The same for the requests that came with iOS 18. `nil` when it cannot be kept off the Neural Engine.
    @available(iOS 18.0, macOS 15.0, *)
    public static func keptOffNeuralEngine<Request: VisionRequest>(_ request: Request, preferring preference: Preference = .gpu) -> Request? {
        var request = request
        for (stage, devices) in request.supportedComputeStageDevices {
            guard let device = choice(among: devices, preferring: preference) else { return nil }
            request.setComputeDevice(device, for: stage)
        }
        return request
    }

    static func choice(among devices: [MLComputeDevice], preferring preference: Preference) -> MLComputeDevice? {
        let cpu = devices.first { if case .cpu = $0 { true } else { false } }
        let gpu = devices.first { if case .gpu = $0 { true } else { false } }
        #if targetEnvironment(simulator)
        // The Simulator lists a GPU that these requests fail on.
        return cpu ?? gpu
        #else
        return preference == .gpu ? gpu ?? cpu : cpu ?? gpu
        #endif
    }
}
