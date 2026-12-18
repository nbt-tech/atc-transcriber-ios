import AVFoundation
import Combine
import Foundation
import Speech
import UIKit

@MainActor
final class StreamController: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var status = "停止中"
    @Published private(set) var levelDB: Double = -120
    @Published private(set) var lines: [TranscriptLine] = []

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var reconnectTask: Task<Void, Never>?
    private var retry = 0
    private var received: Int64 = 0
    private var reconnects = 0
    private var monitorEnabled = true
    private var decoder: MP3StreamDecoder?
    private var player: AVAudioPlayerNode?
    private var partialLineIDs: [String: UUID] = [:]
    private var lastPeakLog = Date.distantPast
    private var lastNetworkLog = Date.distantPast
    private var firstDecodedLogged = false
    private var speech = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequests: [SFSpeechAudioBufferRecognitionRequest] = []
    private var recognitionTasks: [SFSpeechRecognitionTask] = []
    private var audioEngine: AVAudioEngine?

    func start(mount: String) {
        stop()
        let safeMount = mount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeMount.isEmpty, safeMount.rangeOfCharacter(from: CharacterSet(charactersIn: "/?#")) == nil else {
            status = "mount名が不正です"
            log("ERROR mount名が不正です")
            return
        }
        isRunning = true
        status = "接続中"
        retry = 0
        reconnects = 0
        received = 0
        log("接続準備: https://d.liveatc.net/\(safeMount)?nocache=\(Int(Date().timeIntervalSince1970))")
        requestSpeechPermission { [weak self] allowed in
            guard let self, self.isRunning else { return }
            guard allowed else {
                self.status = "音声認識の許可が必要です"
                self.isRunning = false
                self.log("ERROR Speech認識の許可がありません")
                return
            }
            self.connect(mount: safeMount)
        }
    }

    func stop() {
        reconnectTask?.cancel()
        reconnectTask = nil
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        finalizePartials()
        recognitionTasks.forEach { $0.cancel() }
        recognitionTasks.removeAll()
        recognitionRequests.forEach { $0.endAudio() }
        recognitionRequests.removeAll()
        audioEngine?.stop()
        audioEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false)
        player = nil
        decoder = nil
        if isRunning { log("停止: 受信 \(received) bytes / 再接続 \(reconnects) 回") }
        isRunning = false
        status = "停止中"
    }

    func clear() { lines.removeAll() }
    func setMonitoring(_ enabled: Bool) {
        monitorEnabled = enabled
        if !enabled { player?.stop() }
        log("モニター \(enabled ? "ON" : "OFF")")
    }
    func exportLog() -> String { lines.map { "\($0.time) \($0.text)" }.joined(separator: "\n") }

    private func connect(mount: String) {
        guard isRunning else { return }
        firstDecodedLogged = false
        decoder = MP3StreamDecoder()
        decoder?.onDiagnostic = { [weak self] message in
            Task { @MainActor in self?.log(message) }
        }
        decoder?.onPCM = { [weak self] buffer in
            Task { @MainActor in self?.consume(buffer) }
        }
        let urlText = "https://d.liveatc.net/\(mount)?nocache=\(Int(Date().timeIntervalSince1970))"
        guard let url = URL(string: urlText) else { fail("URLを作成できません"); return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.liveatc.net/", forHTTPHeaderField: "Referer")
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        status = "接続中"
        log("GET \(urlText)")
        task = session?.dataTask(with: request)
        task?.resume()
    }

    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard isRunning else { return }
        if !firstDecodedLogged {
            firstDecodedLogged = true
            log("最初のPCMバッファ生成: \(buffer.frameLength) frames / \(Int(buffer.format.sampleRate)) Hz / \(buffer.format.channelCount)ch")
        }
        if audioEngine == nil, !prepareAudio(format: buffer.format) { return }
        guard !recognitionRequests.isEmpty else { return }
        let channels = buffer.floatChannelData
        if let channels {
            var peak: Float = 0
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channels[channel][frame])) }
            }
            levelDB = peak > 0 ? 20 * log10(Double(peak)) : -120
            if Date().timeIntervalSince(lastPeakLog) >= 10 {
                lastPeakLog = Date()
                log(String(format: "音声ピーク %.1f dBFS / decoded buffers %llu", levelDB, decoder?.decodedBuffers ?? 0))
            }
            for channel in 0..<min(Int(buffer.format.channelCount), recognitionRequests.count) {
                guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
                      let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
                      let monoData = mono.floatChannelData?[0] else { continue }
                mono.frameLength = buffer.frameLength
                monoData.update(from: channels[channel], count: Int(buffer.frameLength))
                recognitionRequests[channel].append(mono)
            }
        }
        if monitorEnabled, let player {
            player.scheduleBuffer(buffer)
            if !player.isPlaying { player.play() }
        }
    }

    private func prepareAudio(format: AVAudioFormat) -> Bool {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try audioSession.setActive(true)
            guard let speech, speech.isAvailable else {
                fail("英語音声認識エンジンを利用できません")
                return false
            }
            let engine = AVAudioEngine()
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            try engine.start()
            audioEngine = engine
            player = node
            recognitionRequests = (0..<Int(format.channelCount)).map { _ in
                let request = SFSpeechAudioBufferRecognitionRequest()
                request.shouldReportPartialResults = true
                request.taskHint = .dictation
                return request
            }
            recognitionTasks = recognitionRequests.enumerated().map { index, request in
                speech.recognitionTask(with: request) { [weak self] result, error in
                    Task { @MainActor in
                        guard let self else { return }
                        let side = index == 0 ? "L" : "R"
                        if let result {
                            let text = PhoneticFormatter.format(result.bestTranscription.formattedString)
                            self.showRecognition(text, side: side, final: result.isFinal)
                        }
                        if let error {
                            let nsError = error as NSError
                            self.log("Speech[\(side)] error \(nsError.domain)/\(nsError.code): \(nsError.localizedDescription)")
                        }
                    }
                }
            }
            status = "受信中・文字起こし中"
            log("音声経路開始: \(Int(format.sampleRate)) Hz / \(format.channelCount)ch / L-R separate / monitor=\(monitorEnabled)")
            return true
        } catch {
            let nsError = error as NSError
            fail("音声開始 \(nsError.domain)/\(nsError.code): \(error.localizedDescription)")
            return false
        }
    }

    private func showRecognition(_ text: String, side: String, final: Bool) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let partialLineID = partialLineIDs[side], let index = lines.firstIndex(where: { $0.id == partialLineID }) {
            lines.remove(at: index)
            partialLineIDs[side] = nil
        }
        if final {
            log("[\(side)] \(text)", diagnostic: false)
        } else {
            log("[\(side)] … \(text)", diagnostic: false)
            partialLineIDs[side] = lines.last?.id
        }
    }

    private func finalizePartials() {
        for (side, id) in partialLineIDs {
            guard let index = lines.firstIndex(where: { $0.id == id }) else { continue }
            let text = lines[index].text.replacingOccurrences(of: "[\(side)] … ", with: "[\(side)] ")
            lines[index] = TranscriptLine(time: lines[index].time, text: text, isDiagnostic: false)
        }
        partialLineIDs.removeAll()
    }

    private func requestSpeechPermission(_ completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speechStatus in
            DispatchQueue.main.async { completion(speechStatus == .authorized) }
        }
    }

    private func scheduleReconnect(mount: String, reason: String) {
        guard isRunning else { return }
        retry += 1
        reconnects += 1
        let delay = min(pow(2.0, Double(retry - 1)), 15.0)
        status = "再接続中（\(Int(delay))秒）"
        log("接続終了: \(reason); bytes=\(received), reconnect=\(reconnects), 次回=\(Int(delay))s")
        finalizePartials()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        finalizePartials()
        recognitionTasks.forEach { $0.cancel() }
        recognitionTasks.removeAll()
        recognitionRequests.forEach { $0.endAudio() }
        recognitionRequests.removeAll()
        player?.stop()
        audioEngine?.stop()
        player = nil
        audioEngine = nil
        decoder = nil
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.isRunning else { return }
            self.connect(mount: mount)
        }
    }

    private func fail(_ message: String) {
        status = "エラー: \(message)"
        log("ERROR \(message)")
    }

    private func log(_ message: String, diagnostic: Bool = true) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        lines.append(TranscriptLine(time: formatter.string(from: Date()), text: message, isDiagnostic: diagnostic))
        if lines.count > 1500 { lines.removeFirst(lines.count - 1500) }
    }
}

extension StreamController: URLSessionDataDelegate {
    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        Task { @MainActor in
            if let response = response as? HTTPURLResponse {
                self.log("HTTP \(response.statusCode), Content-Type: \(response.value(forHTTPHeaderField: "Content-Type") ?? "(なし)"), icy-metaint: \(response.value(forHTTPHeaderField: "icy-metaint") ?? "(なし)")")
                if !(200...299).contains(response.statusCode) { self.fail("HTTP \(response.statusCode)") }
                else {
                    self.retry = 0
                    self.status = "受信中（PCMデコード待ち）"
                }
            }
            completionHandler(.allow)
        }
    }

    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        Task { @MainActor in
            self.received += Int64(data.count)
            if self.received == Int64(data.count) { self.log("音声データ受信開始: \(data.count) bytes; MP3 22050Hz stereo想定") }
            if Date().timeIntervalSince(self.lastNetworkLog) >= 5 {
                self.lastNetworkLog = Date()
                self.log("受信継続: total=\(self.received) bytes, decodedBuffers=\(self.decoder?.decodedBuffers ?? 0)")
            }
            self.decoder?.append(data)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        Task { @MainActor in
            guard self.isRunning else { return }
            let reason = error.map { "\(($0 as NSError).domain)/(\(($0 as NSError).code)): \($0.localizedDescription)" } ?? "ストリーム終了"
            let mount = task.originalRequest?.url?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? "rjtt_twr_tca"
            self.scheduleReconnect(mount: mount, reason: reason)
        }
    }
}
