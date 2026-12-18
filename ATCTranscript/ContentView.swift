import SwiftUI
import UIKit

struct Feed: Identifiable, Hashable {
    let id: String
    let title: String
    static let presets = [
        Feed(id: "rjtt_twr_tca", title: "羽田 Del / Twr / TCA / Gnd (全部乗せ)"),
        Feed(id: "rjtt_twr", title: "羽田 Tower"),
        Feed(id: "rjtt_gnd", title: "羽田 Ground / Delivery"),
        Feed(id: "rjtt_app", title: "羽田 Approach / Departure"),
        Feed(id: "rjaa_twr", title: "成田 Tower"),
        Feed(id: "rjaa_gnd", title: "成田 Ground"),
        Feed(id: "rjaa_app", title: "成田 Approach")
    ]
}

struct ContentView: View {
    @StateObject private var receiver = StreamController()
    @State private var feed = Feed.presets[0]
    @State private var customMount = ""
    @State private var monitor = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("フィード", selection: $feed) {
                    ForEach(Feed.presets) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                TextField("カスタム LiveATC mount（任意）", text: $customMount)
                    .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never)
                HStack {
                    Button(receiver.isRunning ? "停止" : "開始") {
                        receiver.isRunning ? receiver.stop() : receiver.start(mount: customMount.isEmpty ? feed.id : customMount)
                    }
                    .buttonStyle(.borderedProminent)
                    Toggle("モニター", isOn: $monitor).labelsHidden()
                    Text("モニター").font(.caption)
                    Spacer()
                    Button("ログコピー") { UIPasteboard.general.string = receiver.exportLog() }
                    Button("ログ消去") { receiver.clear() }
                }
                HStack {
                    Text(receiver.status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f dB", receiver.levelDB)).font(.caption.monospacedDigit())
                }
                ScrollViewReader { proxy in
                    List(receiver.lines) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(line.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(line.text).font(.system(.body, design: .rounded)).foregroundStyle(line.isDiagnostic ? .secondary : .primary)
                        }.id(line.id)
                    }
                    .listStyle(.plain)
                    .onChange(of: receiver.lines.count) { _, _ in
                        if let last = receiver.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            .padding(.horizontal)
            .navigationTitle("ATC Transcript")
        }
        .onChange(of: monitor) { _, value in receiver.setMonitoring(value) }
    }
}
