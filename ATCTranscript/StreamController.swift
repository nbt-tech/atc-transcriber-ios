import AVFoundation
import Combine
import Foundation
import Speech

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
    private var speech = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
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
                self.log("ERROR Speech認識またはマイク権限がありません")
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
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        audioEngine?.stop()
        audioEngine = nil
        if isRunning { log("停止: 受信 \(received) bytes / 再接続 \(reconnects) 回") }
        isRunning = false
        status = "停止中"
    }

    func clear() { lines.removeAll() }
    func setMonitoring(_ enabled: Bool) { monitorEnabled = enabled }

    private func connect(mount: String) {
        guard isRunning else { return }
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
        task = nil
        session?.invalidateAndCancel()
        session = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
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
                else { self.status = "受信中（MP3デコード接続待ち）" }
            }
            completionHandler(.allow)
        }
    }

    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        Task { @MainActor in
            self.received += Int64(data.count)
            if self.received == Int64(data.count) { self.log("音声データ受信開始: \(data.count) bytes; MP3 22050Hz stereo想定") }
            // MP3 frame parsing/decoding must feed PCM to monitor and Speech. Keep this explicit
            // until a validated decoder is integrated; never submit compressed bytes as speech audio.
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
