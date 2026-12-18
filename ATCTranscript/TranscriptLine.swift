import Foundation

struct TranscriptLine: Identifiable {
    let id = UUID()
    let time: String
    let text: String
    let isDiagnostic: Bool
}
