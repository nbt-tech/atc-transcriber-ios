import SwiftUI
import UIKit

struct Feed: Identifiable, Hashable {
    let id: String
    let title: String
    let airport: String
    let detail: String

    static let presets = [
        Feed(id: "rjtt_twr_tca", title: "ALL CHANNELS", airport: "HANEDA · RJTT", detail: "DELIVERY / TOWER / TCA / GROUND"),
        Feed(id: "rjtt_twr", title: "TOWER", airport: "HANEDA · RJTT", detail: "118.1 MHz"),
        Feed(id: "rjtt_gnd", title: "GROUND + DELIVERY", airport: "HANEDA · RJTT", detail: "GROUND CONTROL"),
        Feed(id: "rjtt_app", title: "APPROACH / DEPARTURE", airport: "HANEDA · RJTT", detail: "TOKYO TERMINAL CONTROL"),
        Feed(id: "rjaa_twr", title: "TOWER", airport: "NARITA · RJAA", detail: "TOWER CONTROL"),
        Feed(id: "rjaa_gnd", title: "GROUND", airport: "NARITA · RJAA", detail: "GROUND CONTROL"),
        Feed(id: "rjaa_app", title: "APPROACH", airport: "NARITA · RJAA", detail: "TOKYO APPROACH")
    ]
}

private enum ConsoleStyle {
    static let background = Color(hex: 0x071116)
    static let panel = Color(hex: 0x101F25)
    static let panelRaised = Color(hex: 0x172A31)
    static let line = Color.white.opacity(0.09)
    static let muted = Color(hex: 0x8AA0A5)
    static let mint = Color(hex: 0x65F0C1)
    static let amber = Color(hex: 0xF5BB62)
}

struct ContentView: View {
    @StateObject private var receiver = StreamController()
    @State private var feed = Feed.presets[0]
    @State private var customMount = ""
    @State private var monitor = true

    private var mount: String { customMount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? feed.id : customMount }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ConsoleStyle.background.ignoresSafeArea()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            masthead
                            connectionPanel
                            feedPanel
                            audioPanel
                            transcriptPanel
                            footer
                        }
                        .frame(maxWidth: 620)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, geometry.size.width < 390 ? 16 : 22)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                        .frame(minHeight: geometry.size.height, alignment: .top)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: receiver.lines.count) { _, _ in
                        if let last = receiver.lines.last { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: monitor) { _, enabled in receiver.setMonitoring(enabled) }
    }

    private var masthead: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(ConsoleStyle.mint.opacity(0.12))
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 20, weight: .semibold)).foregroundStyle(ConsoleStyle.mint)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text("AIRBAND / LIVE TRANSCRIPT").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.6).foregroundStyle(ConsoleStyle.mint)
                Text("ATC Monitor").font(.system(size: 23, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            Spacer(minLength: 4)
            statusPill
        }
        .padding(.top, 4)
    }

    private var statusPill: some View {
        HStack(spacing: 7) {
            Circle().fill(receiver.isRunning ? ConsoleStyle.mint : ConsoleStyle.muted).frame(width: 7, height: 7)
            Text(receiver.isRunning ? "LIVE" : "STANDBY").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(0.7)
        }
        .foregroundStyle(receiver.isRunning ? ConsoleStyle.mint : ConsoleStyle.muted)
        .padding(.horizontal, 11).padding(.vertical, 8)
        .background((receiver.isRunning ? ConsoleStyle.mint : ConsoleStyle.muted).opacity(0.1), in: Capsule())
        .overlay(Capsule().stroke((receiver.isRunning ? ConsoleStyle.mint : ConsoleStyle.muted).opacity(0.22), lineWidth: 1))
    }

    private var connectionPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("RECEIVER STATUS").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.4).foregroundStyle(ConsoleStyle.muted)
                    Text(receiver.status).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(2)
                }
                Spacer()
                Image(systemName: receiver.isRunning ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 20, weight: .medium)).foregroundStyle(receiver.isRunning ? ConsoleStyle.mint : ConsoleStyle.muted)
            }
            Button {
                if receiver.isRunning { receiver.stop() } else { receiver.start(mount: mount) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: receiver.isRunning ? "stop.fill" : "play.fill").font(.system(size: 13, weight: .bold))
                    Text(receiver.isRunning ? "STOP RECEIVING" : "START LISTENING").font(.system(size: 13, weight: .heavy, design: .monospaced)).tracking(1.3)
                    Spacer()
                    Text(receiver.isRunning ? "END SESSION" : "CONNECT").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(0.8).opacity(0.72)
                }
                .foregroundStyle(receiver.isRunning ? Color.white : ConsoleStyle.background)
                .padding(.horizontal, 17).frame(height: 54)
                .background(receiver.isRunning ? Color(hex: 0xB94D4A) : ConsoleStyle.mint, in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain)
            .disabled(!receiver.isRunning && mount.isEmpty)
        }
        .padding(18)
        .background(LinearGradient(colors: [ConsoleStyle.panelRaised, ConsoleStyle.panel], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(ConsoleStyle.line, lineWidth: 1))
    }

    private var feedPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("FREQUENCY", trailing: String(format: "%02d / %02d", (Feed.presets.firstIndex(of: feed) ?? 0) + 1, Feed.presets.count))
            Menu {
                ForEach(Feed.presets) { item in
                    Button {
                        feed = item
                        customMount = ""
                        if receiver.isRunning { receiver.start(mount: item.id) }
                    } label: {
                        if feed == item { Label("\(item.airport) · \(item.title)", systemImage: "checkmark") }
                        else { Text("\(item.airport) · \(item.title)") }
                    }
                }
            } label: {
                HStack(spacing: 13) {
                    VStack(spacing: 2) {
                        Text("ICAO").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.8)
                        Text(customMount.isEmpty ? String(feed.id.prefix(4)).uppercased() : "USER").font(.system(size: customMount.isEmpty ? 13 : 11, weight: .black, design: .monospaced))
                    }
                    .foregroundStyle(ConsoleStyle.mint)
                    .frame(width: 52, height: 47)
                    .background(ConsoleStyle.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(customMount.isEmpty ? feed.title : "CUSTOM FEED").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                        Text(customMount.isEmpty ? feed.detail : customMount.uppercased()).font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(0.3).foregroundStyle(ConsoleStyle.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundStyle(ConsoleStyle.muted)
                }
                .padding(12)
                .background(ConsoleStyle.panelRaised, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(ConsoleStyle.line, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            HStack(spacing: 9) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .semibold)).foregroundStyle(ConsoleStyle.muted)
                TextField("Custom LiveATC mount", text: $customMount)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .tint(ConsoleStyle.mint)
                if !customMount.isEmpty {
                    Button { customMount = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ConsoleStyle.muted) }
                }
            }
            .padding(.horizontal, 13).frame(height: 43)
            .background(ConsoleStyle.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(ConsoleStyle.line, lineWidth: 1))
        }
        .padding(16)
        .background(ConsoleStyle.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(ConsoleStyle.line, lineWidth: 1))
    }

    private var audioPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeading("AUDIO MONITOR", trailing: String(format: "%.0f dBFS", receiver.levelDB))
                Spacer(minLength: 10)
                Toggle("Monitor", isOn: $monitor).labelsHidden().tint(ConsoleStyle.mint).scaleEffect(0.85, anchor: .trailing)
            }
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<36, id: \.self) { index in
                    let floor = Double((index * 17 + 11) % 9) / 55
                    let active = receiver.levelDB <= -80 ? 0 : min(1, max(0.06, (receiver.levelDB + 55) / 55))
                    Capsule().fill(Double(index) / 36 < active ? meterColor(index: index) : Color.white.opacity(0.08))
                        .frame(maxWidth: .infinity).frame(height: max(5, CGFloat(25 + floor * 20)))
                }
            }
            HStack {
                Label("LEFT", systemImage: "speaker.wave.1").labelStyle(.titleAndIcon)
                Spacer()
                Text(monitor ? "SPEAKER OUTPUT ENABLED" : "TRANSCRIPTION ONLY").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.5)
                Spacer()
                Label("RIGHT", systemImage: "speaker.wave.1").labelStyle(.titleAndIcon)
            }
            .font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(ConsoleStyle.muted)
        }
        .padding(16)
        .background(ConsoleStyle.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(ConsoleStyle.line, lineWidth: 1))
    }

    private var transcriptPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIVE CAPTIONS").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.4).foregroundStyle(ConsoleStyle.muted)
                    Text("Transmission log").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
                Spacer()
                Button { UIPasteboard.general.string = receiver.exportLog() } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .semibold)).foregroundStyle(ConsoleStyle.mint)
                        .frame(width: 38, height: 38).background(ConsoleStyle.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                }
                .accessibilityLabel("ログをコピー")
                Button { receiver.clear() } label: {
                    Image(systemName: "trash").font(.system(size: 13, weight: .semibold)).foregroundStyle(ConsoleStyle.muted)
                        .frame(width: 38, height: 38).background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
                }
                .accessibilityLabel("ログを消去")
            }
            .padding(16)
            Rectangle().fill(ConsoleStyle.line).frame(height: 1)
            if receiver.lines.isEmpty {
                VStack(spacing: 11) {
                    Image(systemName: "waveform.path").font(.system(size: 24, weight: .light)).foregroundStyle(ConsoleStyle.muted.opacity(0.7))
                    Text("Waiting for transmissions").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(ConsoleStyle.muted)
                    Text("文字起こしはここに時刻順で表示されます").font(.system(size: 10)).foregroundStyle(ConsoleStyle.muted.opacity(0.8))
                }
                .frame(maxWidth: .infinity).frame(minHeight: 155)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(receiver.lines) { line in
                        transcriptRow(line).id(line.id)
                    }
                }
                .padding(.horizontal, 15)
            }
        }
        .background(ConsoleStyle.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(ConsoleStyle.line, lineWidth: 1))
    }

    private func transcriptRow(_ line: TranscriptLine) -> some View {
        let isPartial = line.text.hasPrefix("…") || line.text.contains(" … ")
        return HStack(alignment: .top, spacing: 11) {
            Text(line.time).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(ConsoleStyle.muted).padding(.top, 3)
            RoundedRectangle(cornerRadius: 2).fill(line.isDiagnostic ? ConsoleStyle.amber : ConsoleStyle.mint.opacity(isPartial ? 0.45 : 0.9)).frame(width: 2)
            VStack(alignment: .leading, spacing: 5) {
                if line.isDiagnostic {
                    Text("SYSTEM DIAG").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.8).foregroundStyle(ConsoleStyle.amber)
                } else if isPartial {
                    Text("PARTIAL").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.8).foregroundStyle(ConsoleStyle.muted)
                }
                Text(line.text).font(.system(size: 13, weight: line.isDiagnostic ? .regular : .medium, design: .rounded))
                    .foregroundStyle(line.isDiagnostic ? ConsoleStyle.muted : .white.opacity(isPartial ? 0.68 : 0.96))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(ConsoleStyle.line).frame(height: 1) }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform").foregroundStyle(ConsoleStyle.mint)
            Text("ENGLISH ATC · PERSONAL RECEIVER").foregroundStyle(ConsoleStyle.muted)
            Spacer()
            Text("iOS 17+").foregroundStyle(ConsoleStyle.muted.opacity(0.65))
        }
        .font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.7)
        .padding(.horizontal, 3).padding(.top, 2)
    }

    private func sectionHeading(_ title: String, trailing: String) -> some View {
        HStack {
            Text(title).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.3).foregroundStyle(ConsoleStyle.muted)
            Spacer()
            Text(trailing).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(0.4).foregroundStyle(ConsoleStyle.mint)
        }
    }

    private func meterColor(index: Int) -> Color {
        index > 30 ? ConsoleStyle.amber : ConsoleStyle.mint
    }
}

private extension Color {
    init(hex: UInt) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}
