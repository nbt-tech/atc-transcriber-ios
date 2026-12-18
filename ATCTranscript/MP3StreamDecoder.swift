import AudioToolbox
import AVFoundation
import Foundation

/// Incremental MP3 packetizer/decoder. AudioFileStream handles arbitrary network
/// chunk boundaries; AudioConverter turns complete MP3 packets into non-interleaved float PCM.
final class MP3StreamDecoder {
    var onPCM: ((AVAudioPCMBuffer) -> Void)?
    var onDiagnostic: ((String) -> Void)?

    private var stream: AudioFileStreamID?
    private var converter: AudioConverterRef?
    private var inputFormat = AudioStreamBasicDescription()
    private var outputFormat: AVAudioFormat?
    private let lock = NSLock()
    private var packets: [Data] = []
    private var inputScratch = Data()
    private let packetDescriptionStorage = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1024)
    private(set) var decodedBuffers: UInt64 = 0
    private var receivedPacketCount: UInt64 = 0
    private var firstPacketReported = false
    private var noPCMReported = false
    private var parsedBytes: UInt64 = 0
    private var firstParseReported = false
    private var inputCallbackCount: UInt64 = 0

    init() {
        let client = Unmanaged.passUnretained(self).toOpaque()
        let status = AudioFileStreamOpen(client, { client, stream, property, _ in
            Unmanaged<MP3StreamDecoder>.fromOpaque(client).takeUnretainedValue().propertyChanged(stream: stream, property: property)
        }, { client, byteCount, packetCount, input, descriptions in
            Unmanaged<MP3StreamDecoder>.fromOpaque(client).takeUnretainedValue().receivedPackets(count: packetCount, byteCount: byteCount, input: input, descriptions: descriptions)
        }, kAudioFileMP3Type, &stream)
        if status != noErr { onDiagnostic?("AudioFileStreamOpen error: \(status)") }
    }

    deinit {
        if let converter { AudioConverterDispose(converter) }
        if let stream { AudioFileStreamClose(stream) }
        packetDescriptionStorage.deallocate()
    }

    func append(_ data: Data) {
        guard let stream, !data.isEmpty else { return }
        let status = data.withUnsafeBytes { bytes in
            AudioFileStreamParseBytes(stream, UInt32(data.count), bytes.baseAddress!, [])
        }
        parsedBytes += UInt64(data.count)
        if !firstParseReported {
            firstParseReported = true
            onDiagnostic?("AudioFileStream parser active: first chunk=\(data.count) bytes, status=\(status), total=\(parsedBytes)")
        }
        if status != noErr { onDiagnostic?("AudioFileStreamParseBytes error: \(status)") }
        decodeAvailable()
    }

    private func propertyChanged(stream: AudioFileStreamID, property: AudioFileStreamPropertyID) {
        guard property == kAudioFileStreamProperty_ReadyToProducePackets else { return }
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let result = AudioFileStreamGetProperty(stream, kAudioFileStreamProperty_DataFormat, &size, &inputFormat)
        guard result == noErr else { onDiagnostic?("MP3 format property error: \(result)"); return }
        guard inputFormat.mFormatID == kAudioFormatMPEGLayer3 else {
            onDiagnostic?("Unsupported audio format: \(inputFormat.mFormatID)")
            return
        }
        var pcm = AudioStreamBasicDescription(
            mSampleRate: inputFormat.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size),
            mChannelsPerFrame: inputFormat.mChannelsPerFrame,
            mBitsPerChannel: 32,
            mReserved: 0)
        var created: AudioConverterRef?
        let converterStatus = AudioConverterNew(&inputFormat, &pcm, &created)
        guard converterStatus == noErr, let created else {
            onDiagnostic?("AudioConverterNew error: \(converterStatus)")
            return
        }
        converter = created
        outputFormat = AVAudioFormat(streamDescription: &pcm)
        onDiagnostic?("MP3 format: \(Int(inputFormat.mSampleRate)) Hz, \(inputFormat.mChannelsPerFrame)ch; PCM decoder ready")
    }

    private func receivedPackets(count: UInt32, byteCount: UInt32, input: UnsafeRawPointer, descriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?) {
        guard count > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if let descriptions {
            for index in 0..<Int(count) {
                let desc = descriptions[index]
                let start = Int(desc.mStartOffset)
                let length = Int(desc.mDataByteSize)
                guard start >= 0, length > 0, start + length <= Int(byteCount) else { continue }
                packets.append(Data(bytes: input.advanced(by: start), count: length))
            }
        } else {
            // CBR MP3 streams may omit packet descriptions. AudioFileStream still
            // reports the packet count, so split the callback payload into frames.
            let fixedPacketSize = Int(inputFormat.mBytesPerPacket)
            let inferredPacketSize = count > 0 ? Int(byteCount) / Int(count) : 0
            let packetSize = fixedPacketSize > 0 ? fixedPacketSize : inferredPacketSize
            if packetSize > 0, packetSize * Int(count) <= Int(byteCount) {
                for index in 0..<Int(count) {
                    let offset = index * packetSize
                    packets.append(Data(bytes: input.advanced(by: offset), count: packetSize))
                }
            } else if count == 1 {
                packets.append(Data(bytes: input, count: Int(byteCount)))
            }
        }
        receivedPacketCount += UInt64(packets.count)
        if !firstPacketReported {
            firstPacketReported = true
            let firstSize = packets.first?.count ?? 0
            onDiagnostic?("MP3 packets received: callback=\(count), queued=\(packets.count), total=\(receivedPacketCount), bytes=\(byteCount), firstPacket=\(firstSize) bytes, descriptions=\(descriptions != nil)")
        }
    }

    private func decodeAvailable() {
        guard let converter, let outputFormat else { return }
        while true {
            lock.lock()
            let hasPackets = !packets.isEmpty
            lock.unlock()
            guard hasPackets, let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096) else { return }
            var frames: UInt32 = 4096
            let status = AudioConverterFillComplexBuffer(converter, { _, packetCount, outputData, packetDescriptions, userData in
                guard let userData else { packetCount.pointee = 0; return noErr }
                let decoder = Unmanaged<MP3StreamDecoder>.fromOpaque(userData).takeUnretainedValue()
                decoder.lock.lock()
                defer { decoder.lock.unlock() }
                guard !decoder.packets.isEmpty else { packetCount.pointee = 0; return noErr }
                let requested = max(1, Int(packetCount.pointee))
                let supplied = min(requested, min(decoder.packets.count, 1024))
                decoder.inputScratch.removeAll(keepingCapacity: true)
                for index in 0..<supplied {
                    let packet = decoder.packets.removeFirst()
                    let offset = decoder.inputScratch.count
                    decoder.packetDescriptionStorage[index].mStartOffset = Int64(offset)
                    decoder.packetDescriptionStorage[index].mVariableFramesInPacket = 0
                    decoder.packetDescriptionStorage[index].mDataByteSize = UInt32(packet.count)
                    decoder.inputScratch.append(packet)
                }
                packetCount.pointee = UInt32(supplied)
                outputData.pointee.mNumberBuffers = 1
                outputData.pointee.mBuffers.mNumberChannels = decoder.inputFormat.mChannelsPerFrame
                outputData.pointee.mBuffers.mDataByteSize = UInt32(decoder.inputScratch.count)
                outputData.pointee.mBuffers.mData = decoder.inputScratch.withUnsafeBytes { UnsafeMutableRawPointer(mutating: $0.baseAddress) }
                decoder.inputCallbackCount += 1
                if decoder.inputCallbackCount == 1 {
                    decoder.onDiagnostic?("AudioConverter input callback: supplied=\(supplied), bytes=\(decoder.inputScratch.count), hasPacketDescriptions=\(packetDescriptions != nil)")
                }
                if let packetDescriptions {
                    packetDescriptions.pointee = decoder.packetDescriptionStorage
                }
                return noErr
            }, Unmanaged.passUnretained(self).toOpaque(), &frames, buffer.mutableAudioBufferList, nil)
            guard status == noErr, frames > 0 else {
                if status != noErr {
                    onDiagnostic?("AudioConverterFillComplexBuffer error: \(status), inputCalls=\(inputCallbackCount), queuedPackets=\(queuedPacketCount), decodedBuffers=\(decodedBuffers)")
                } else if !noPCMReported {
                    noPCMReported = true
                    onDiagnostic?("AudioConverter produced 0 PCM frames; inputCalls=\(inputCallbackCount), queuedPackets=\(queuedPacketCount)")
                }
                return
            }
            buffer.frameLength = AVAudioFrameCount(frames)
            decodedBuffers += 1
            onPCM?(buffer)
        }
    }

    private var queuedPacketCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return packets.count
    }
}
