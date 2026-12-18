import AVFoundation
import Combine
import Foundation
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
    private var lastPeakLog = Date.distantPast
    private var lastPlaybackLog = Date.distantPast
    private var lastNetworkLog = Date.distantPast
    private var firstDecodedLogged = false
    private var connectedAt: Date?
    private var scheduledAudioBuffers: UInt64 = 0
    private var playerRestarts: UInt64 = 0
    private var audioEngine: AVAudioEngine?
    private var whisper = ATCWhisperTranscriber()
    private var vad: [ATCVADSegmenter] = []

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
        whisper.onDiagnostic = { [weak self] message in self?.log(message) }
        whisper.onResult = { [weak self] side, text in self?.log("[\(side)] \(text)", diagnostic: false) }
        whisper.load()
        connect(mount: safeMount)
    }

    func stop() {
        reconnectTask?.cancel()
        reconnectTask = nil
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        flushVAD()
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
            if vad.count != Int(buffer.format.channelCount) {
                vad = Array(repeating: ATCVADSegmenter(), count: Int(buffer.format.channelCount))
            }
            for channel in 0..<Int(buffer.format.channelCount) {
                let samples = Array(UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)))
                for segment in vad[channel].append(samples) {
                    whisper.enqueue(segment, side: channel == 0 ? "L" : "R")
                }
            }
        }
        if monitorEnabled, let player {
            let wasPlaying = player.isPlaying
            player.scheduleBuffer(buffer)
            scheduledAudioBuffers += 1
            if !wasPlaying {
                playerRestarts += 1
                player.play()
            }
            if Date().timeIntervalSince(lastPlaybackLog) >= 10 {
                lastPlaybackLog = Date()
                let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
                    .map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ",")
                log("再生診断: queued=\(scheduledAudioBuffers), restart=\(playerRestarts), wasPlaying=\(wasPlaying), output=[\(outputs)]")
            }
        }
    }

    private func prepareAudio(format: AVAudioFormat) -> Bool {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .default)
            try audioSession.setActive(true)
            let engine = AVAudioEngine()
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            try engine.start()
            audioEngine = engine
            player = node
            vad = Array(repeating: ATCVADSegmenter(), count: Int(format.channelCount))
            status = "受信中・文字起こし中"
            log("音声経路開始: \(Int(format.sampleRate)) Hz / \(format.channelCount)ch / L-R separate / monitor=\(monitorEnabled)")
            log("出力経路: \(audioSession.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ",")); output=\(Int(engine.outputNode.outputFormat(forBus: 0).sampleRate))Hz")
            return true
        } catch {
            let nsError = error as NSError
            fail("音声開始 \(nsError.domain)/\(nsError.code): \(error.localizedDescription)")
            return false
        }
    }

    private func flushVAD() {
        for channel in vad.indices {
            if let phrase = vad[channel].flush() {
                whisper.enqueue(phrase, side: channel == 0 ? "L" : "R")
            }
        }
        vad.removeAll()
    }

    private func scheduleReconnect(mount: String, reason: String) {
        guard isRunning else { return }
        retry += 1
        reconnects += 1
        let delay = min(pow(2.0, Double(retry - 1)), 15.0)
        status = "再接続中（\(Int(delay))秒）"
        log("接続終了: \(reason); bytes=\(received), reconnect=\(reconnects), 次回=\(Int(delay))s")
        flushVAD()
        task = nil
        session?.invalidateAndCancel()
        session = nil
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
                    if let connectedAt = self.connectedAt, Date().timeIntervalSince(connectedAt) >= 300 {
                        self.retry = 0
                    }
                    self.connectedAt = Date()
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
            if let connectedAt = self.connectedAt, Date().timeIntervalSince(connectedAt) >= 300 {
                self.retry = 0
            }
            self.connectedAt = nil
            let reason = error.map { "\(($0 as NSError).domain)/(\(($0 as NSError).code)): \($0.localizedDescription)" } ?? "ストリーム終了"
            let mount = task.originalRequest?.url?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? "rjtt_twr_tca"
            self.scheduleReconnect(mount: mount, reason: reason)
        }
    }
}
