import AVFoundation
import Foundation

/// Incremental frame decoder backed by minimp3. It accepts arbitrary URLSession chunk sizes,
/// buffers incomplete frames, and emits native PCM without AudioConverter.
final class MP3StreamDecoder {
    var onPCM: ((AVAudioPCMBuffer) -> Void)?
    var onDiagnostic: ((String) -> Void)?

    private var decoder: UnsafeMutableRawPointer?
    private var pending = Data()
    private(set) var decodedBuffers: UInt64 = 0
    private var decodedFrames: UInt64 = 0
    private var firstInputReported = false

    init() {
        decoder = atc_mp3_decoder_create()
        if decoder == nil { onDiagnostic?("minimp3 decoder initialization failed") }
    }

    deinit { if let decoder { atc_mp3_decoder_destroy(decoder) } }

    func append(_ data: Data) {
        guard decoder != nil, !data.isEmpty else { return }
        pending.append(data)
        decodeAvailable()
    }

    private func decodeAvailable() {
        guard let decoder else { return }
        while pending.count >= 4 {
            var pcm = [Int16](repeating: 0, count: 2304)
            var consumed: Int32 = 0
            var channels: Int32 = 0
            var sampleRate: Int32 = 0
            var samplesPerChannel: Int32 = 0
            pending.withUnsafeBytes { bytes in
                pcm.withUnsafeMutableBufferPointer { output in
                    samplesPerChannel = atc_mp3_decode_frame(
                        decoder,
                        bytes.bindMemory(to: UInt8.self).baseAddress,
                        Int32(bytes.count),
                        output.baseAddress,
                        &consumed,
                        &channels,
                        &sampleRate
                    )
                }
            }
            guard consumed > 0 else {
                if pending.count > 8192 {
                    pending.removeFirst(pending.count - 4096)
                    onDiagnostic?("MP3 sync not found; discarded old bytes, retained 4096")
                    continue
                }
                return
            }
            pending.removeFirst(min(Int(consumed), pending.count))
            guard samplesPerChannel > 0, (1...2).contains(channels), sampleRate > 0 else { continue }
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: AVAudioChannelCount(channels), interleaved: false),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samplesPerChannel)),
                  let destinations = buffer.floatChannelData else { continue }
            buffer.frameLength = AVAudioFrameCount(samplesPerChannel)
            for channel in 0..<Int(channels) {
                for frame in 0..<Int(samplesPerChannel) {
                    let sample = pcm[frame * Int(channels) + channel]
                    destinations[channel][frame] = Float(sample) / 32768.0
                }
            }
            decodedBuffers += 1
            decodedFrames += UInt64(samplesPerChannel)
            if !firstInputReported {
                firstInputReported = true
                onDiagnostic?("minimp3 decoded first frame: \(samplesPerChannel) samples/ch, \(channels)ch, \(sampleRate)Hz, frameBytes=\(consumed)")
            }
            onPCM?(buffer)
        }
    }
}
