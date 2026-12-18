import Foundation
import WhisperKit

@MainActor
final class ATCWhisperTranscriber {
    private struct Job {
        let side: String
        let samples: [Float]
        let duration: Double
    }

    private(set) var status = "Whisperモデル準備中"
    var onDiagnostic: ((String) -> Void)?
    var onResult: ((String, String) -> Void)?
    private var whisper: WhisperKit?
    private var loading = false
    private var running = false
    private var queue: [Job] = []

    func load() {
        guard !loading, whisper == nil else { return }
        loading = true
        status = "Whisper large-v3読み込み中（初回はモデルをダウンロード）"
        onDiagnostic?(status)
        Task {
            do {
                let pipe = try await WhisperKit(WhisperKitConfig(model: "large-v3-v20240930_626MB"))
                self.whisper = pipe
                self.loading = false
                self.status = "Whisper large-v3準備完了"
                self.onDiagnostic?(self.status)
                await self.drain()
            } catch {
                self.loading = false
                self.status = "Whisperモデル読み込みエラー"
                let nsError = error as NSError
                self.onDiagnostic?("Whisper load error \(nsError.domain)/\(nsError.code): \(error.localizedDescription)")
            }
        }
    }

    func enqueue(_ samples: [Float], side: String) {
        guard !samples.isEmpty else { return }
        let converted = ATCVADSegmenter.resampleTo16k(samples)
        guard !converted.isEmpty else { return }
        if queue.count >= 12 {
            let dropped = queue.removeFirst()
            onDiagnostic?("Whisper queue full; dropped [\(dropped.side)] \(String(format: "%.1f", dropped.duration))s segment")
        }
        let duration = Double(samples.count) / 22_050
        queue.append(Job(side: side, samples: converted, duration: duration))
        onDiagnostic?("Whisper queued [\(side)] \(String(format: "%.1f", duration))s / queue=\(queue.count)")
        load()
        Task { await drain() }
    }

    private func drain() async {
        guard !running, let whisper else { return }
        running = true
        while !queue.isEmpty {
            let job = queue.removeFirst()
            let began = Date()
            do {
                let options = DecodingOptions(task: .transcribe, language: "en", temperature: 0, withoutTimestamps: true)
                let results = try await whisper.transcribe(audioArray: job.samples, decodeOptions: options)
                let raw = results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let text = PhoneticFormatter.format(raw)
                onDiagnostic?(String(format: "Whisper [%@] %.1fs audio → %.1fs inference", job.side, job.duration, Date().timeIntervalSince(began)))
                if !text.isEmpty { onResult?(job.side, text) }
                else { onDiagnostic?("Whisper [\(job.side)] empty result (speech \(String(format: "%.1f", job.duration))s)") }
            } catch {
                let nsError = error as NSError
                onDiagnostic?("Whisper [\(job.side)] error \(nsError.domain)/\(nsError.code): \(error.localizedDescription)")
            }
        }
        running = false
    }
}
