import Accelerate
import AudioToolbox
import CoreGraphics
import Foundation
import ImageIO

/// Decodes request images and clips from memory. Nothing is written to disk.
public enum MediaDecoder {
    private static let imageTypes: Set<String> = [
        "public.jpeg", "public.png", "public.heic", "public.heif", "org.webmproject.webp",
        "com.compuserve.gif", "public.tiff", "com.microsoft.bmp", "public.avif",
    ]

    /// The upright first frame, scaled to at most `maxDecodedSide`.
    public static func image(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?, imageTypes.contains(type),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
            width > 0, height > 0
        else { throw MediaError.malformed("image could not be read") }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= MediaLimits.maxImagePixels else {
            throw MediaError.tooLarge("image has more than \(MediaLimits.maxImagePixels / 1_000_000) megapixels")
        }
        // A thumbnail applies the EXIF rotation, which the vision processors do not.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(MediaLimits.maxDecodedSide, max(width, height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaError.malformed("image could not be read")
        }
        return image
    }

    /// Mono samples at 16 kHz. Longer clips are refused, not cut: a silent cut would look like an answer
    /// about the whole clip.
    public static func audio(_ data: Data) throws -> [Float] {
        let unreadable = MediaError.malformed("audio could not be read")
        let box = AudioBytes(data)
        var file: AudioFileID?
        let opened = AudioFileOpenWithCallbacks(
            Unmanaged.passUnretained(box).toOpaque(),
            { client, position, count, buffer, actual in
                let bytes = Unmanaged<AudioBytes>.fromOpaque(client).takeUnretainedValue().data
                let start = min(max(0, Int(position)), bytes.count)
                let n = min(Int(count), bytes.count - start)
                bytes.withUnsafeBytes { raw in
                    if n > 0 { buffer.copyMemory(from: raw.baseAddress! + start, byteCount: n) }
                }
                actual.pointee = UInt32(n)
                return noErr
            },
            nil,
            { Int64(Unmanaged<AudioBytes>.fromOpaque($0).takeUnretainedValue().data.count) },
            nil, 0, &file)
        guard opened == noErr, let file else { throw unreadable }
        defer { AudioFileClose(file) }
        var wrapped: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(file, false, &wrapped) == noErr, let wrapped else { throw unreadable }
        defer { ExtAudioFileDispose(wrapped) }

        var native = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileGetProperty(wrapped, kExtAudioFileProperty_FileDataFormat, &size, &native) == noErr,
            (1...8).contains(native.mChannelsPerFrame), native.mSampleRate > 0
        else { throw unreadable }
        // Channels are averaged below: Core Audio's own reduction to mono keeps only the first one.
        let channels = Int(native.mChannelsPerFrame)
        var client = AudioStreamBasicDescription(
            mSampleRate: Double(Gemma4Mel.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileSetProperty(wrapped, kExtAudioFileProperty_ClientDataFormat, size, &client) == noErr else {
            throw unreadable
        }

        // Encoders pad the end by a few milliseconds, which should not refuse a 30 s clip.
        let limit = Int((MediaLimits.maxClipSeconds + 0.1) * client.mSampleRate)
        let chunk = 8192
        var samples: [Float] = []
        var scratch = [Float](repeating: 0, count: chunk * channels)
        while true {
            var frames = UInt32(chunk)
            let status = scratch.withUnsafeMutableBytes { raw in
                var list = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: UInt32(channels), mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                return ExtAudioFileRead(wrapped, &frames, &list)
            }
            guard status == noErr else { throw unreadable }
            if frames == 0 { break }
            for f in 0..<Int(frames) {
                var sum: Float = 0
                for c in 0..<channels { sum += scratch[f * channels + c] }
                samples.append(sum.isFinite ? sum / Float(channels) : 0)
            }
            guard samples.count <= limit else {
                throw MediaError.tooLarge("audio is longer than \(Int(MediaLimits.maxClipSeconds)) s; send it in pieces")
            }
        }
        guard samples.count >= Gemma4Mel.minimumSamples else { throw MediaError.malformed("audio is too short") }
        return Array(samples.prefix(Int(MediaLimits.maxClipSeconds * client.mSampleRate)))
    }

    private final class AudioBytes {
        let data: Data
        init(_ data: Data) { self.data = data }
    }
}

/// Log-mel features exactly as `Gemma4AudioFeatureExtractor` in Hugging Face transformers makes them with
/// its defaults, which are what Gemma 4 E2B and E4B use.
public struct Gemma4Mel {
    public static let sampleRate = 16_000
    public static let bins = 128
    static let frameLength = 320
    static let hop = 160
    static let fftLength = 512
    static let floor: Float = 1e-3
    /// Four mel frames, enough for one soft token.
    static let minimumSamples = frameLength / 2 + 1 + 3 * hop

    private let window: [Float]
    private let filters: [Float]
    private let transform: vDSP.FFT<DSPSplitComplex>

    public init() {
        window = (0..<Self.frameLength).map {
            Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(Self.frameLength)))
        }
        filters = Self.melFilters()
        transform = vDSP.FFT(log2n: vDSP_Length(9), radix: .radix2, ofType: DSPSplitComplex.self)!
    }

    /// Soft tokens the audio tower makes of `frames` mel frames: two stride-2 convolutions.
    public static func softTokens(frames: Int) -> Int { ((frames + 1) / 2 + 1) / 2 }

    /// Row-major `[frames, bins]`. Only frames made of real samples are kept, so no mask is needed.
    public func features(_ samples: [Float]) -> (values: [Float], frames: Int) {
        // Half a frame of silence centres the first frame on the first sample.
        let padded = [Float](repeating: 0, count: Self.frameLength / 2) + samples
        // The reference cuts frames one sample longer than it transforms.
        let span = Self.frameLength + 1
        guard padded.count >= span else { return ([], 0) }
        let frames = (padded.count - span) / Self.hop + 1
        let half = Self.fftLength / 2
        let spectrumBins = half + 1

        var magnitudes = [Float](repeating: 0, count: frames * spectrumBins)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        for f in 0..<frames {
            for i in 0..<half {
                let (even, odd) = (2 * i, 2 * i + 1)
                real[i] = even < Self.frameLength ? padded[f * Self.hop + even] * window[even] : 0
                imaginary[i] = odd < Self.frameLength ? padded[f * Self.hop + odd] * window[odd] : 0
            }
            real.withUnsafeMutableBufferPointer { re in
                imaginary.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    transform.forward(input: split, output: &split)
                }
            }
            // vDSP packs the real Nyquist bin into the first imaginary slot and doubles every value.
            let row = f * spectrumBins
            magnitudes[row] = abs(real[0]) / 2
            magnitudes[row + half] = abs(imaginary[0]) / 2
            for k in 1..<half { magnitudes[row + k] = hypotf(real[k], imaginary[k]) / 2 }
        }

        var mel = [Float](repeating: 0, count: frames * Self.bins)
        vDSP_mmul(
            magnitudes, 1, filters, 1, &mel, 1,
            vDSP_Length(frames), vDSP_Length(Self.bins), vDSP_Length(spectrumBins))
        return (mel.map { log($0 + Self.floor) }, frames)
    }

    /// `mel_filter_bank(norm=None, mel_scale="htk")`, `[fft bins, mel bins]`.
    static func melFilters() -> [Float] {
        let spectrumBins = fftLength / 2 + 1
        let nyquist = Double(sampleRate) / 2
        func mel(_ hz: Double) -> Double { 2595 * log10(1 + hz / 700) }
        func hz(_ mel: Double) -> Double { 700 * (pow(10, mel / 2595) - 1) }
        let edges = (0..<bins + 2).map { hz(mel(nyquist) * Double($0) / Double(bins + 1)) }
        var filters = [Float](repeating: 0, count: spectrumBins * bins)
        for k in 0..<spectrumBins {
            let frequency = nyquist * Double(k) / Double(spectrumBins - 1)
            for m in 0..<bins {
                let rising = (frequency - edges[m]) / (edges[m + 1] - edges[m])
                let falling = (edges[m + 2] - frequency) / (edges[m + 2] - edges[m + 1])
                filters[k * bins + m] = Float(max(0, min(rising, falling)))
            }
        }
        return filters
    }
}
