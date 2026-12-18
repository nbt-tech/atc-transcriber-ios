import Foundation

/// Per-channel energy VAD. Keeps a short pre-roll and closes a phrase after 650 ms silence.
struct ATCVADSegmenter {
    private let thresholdDB: Float = -48
    private let preRollLimit = 4_410
    private let silenceLimit = 14_333
    private let minimumSpeechSamples = 7_718
    private let maximumSegmentSamples = 220_500
    private var preRoll: [Float] = []
    private var current: [Float] = []
    private var trailingSilence = 0
    private var active = false

    mutating func append(_ samples: [Float]) -> [[Float]] {
        guard !samples.isEmpty else { return [] }
        let rms = sqrt(samples.reduce(Float.zero) { $0 + $1 * $1 } / Float(samples.count))
        let voiced = rms > pow(10, thresholdDB / 20)
        if !active {
            preRoll.append(contentsOf: samples)
            if preRoll.count > preRollLimit { preRoll.removeFirst(preRoll.count - preRollLimit) }
            guard voiced else { return [] }
            active = true
            current = preRoll
            preRoll.removeAll(keepingCapacity: true)
            trailingSilence = 0
        } else {
            current.append(contentsOf: samples)
            trailingSilence = voiced ? 0 : trailingSilence + samples.count
        }

        if current.count >= maximumSegmentSamples {
            let part = Array(current.prefix(maximumSegmentSamples))
            current = Array(current.suffix(preRollLimit))
            trailingSilence = 0
            return part.count >= minimumSpeechSamples ? [part] : []
        }
        if trailingSilence >= silenceLimit {
            let phrase = Array(current.prefix(max(0, current.count - trailingSilence)))
            current.removeAll(keepingCapacity: true)
            preRoll.removeAll(keepingCapacity: true)
            trailingSilence = 0
            active = false
            return phrase.count >= minimumSpeechSamples ? [phrase] : []
        }
        return []
    }

    mutating func flush() -> [Float]? {
        defer {
            preRoll.removeAll(keepingCapacity: true)
            current.removeAll(keepingCapacity: true)
            trailingSilence = 0
            active = false
        }
        guard active else { return nil }
        let phrase = Array(current.prefix(max(0, current.count - trailingSilence)))
        return phrase.count >= minimumSpeechSamples ? phrase : nil
    }

    static func resampleTo16k(_ input: [Float]) -> [Float] {
        let targetCount = Int(Double(input.count) * 16_000 / 22_050)
        guard targetCount > 1 else { return [] }
        var output = [Float](repeating: 0, count: targetCount)
        let ratio = 22_050.0 / 16_000.0
        for index in output.indices {
            let position = Double(index) * ratio
            let left = min(Int(position), input.count - 1)
            let right = min(left + 1, input.count - 1)
            let fraction = Float(position - Double(left))
            output[index] = input[left] + (input[right] - input[left]) * fraction
        }
        return output
    }
}
