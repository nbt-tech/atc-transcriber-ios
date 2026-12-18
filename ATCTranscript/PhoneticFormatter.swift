import Foundation

enum PhoneticFormatter {
    private static let words: [String: String] = [
        "alpha":"A", "alfa":"A", "bravo":"B", "charlie":"C", "delta":"D", "echo":"E",
        "foxtrot":"F", "golf":"G", "hotel":"H", "india":"I", "juliet":"J", "juliett":"J",
        "kilo":"K", "lima":"L", "mike":"M", "november":"N", "oscar":"O", "papa":"P",
        "quebec":"Q", "romeo":"R", "sierra":"S", "tango":"T", "uniform":"U", "victor":"V",
        "whiskey":"W", "xray":"X", "x-ray":"X", "yankee":"Y", "zulu":"Z",
        "zero":"0", "one":"1", "two":"2", "tree":"3", "three":"3", "four":"4", "fife":"5",
        "five":"5", "six":"6", "seven":"7", "eight":"8", "niner":"9", "nine":"9", "decimal":"."
    ]

    static func format(_ input: String) -> String {
        // Protect common airline names from NATO token conversion.
        let protected = input.replacingOccurrences(of: "(?i)air india", with: "AirIndia", options: .regularExpression)
        let tokens = protected.split(whereSeparator: \.isWhitespace).map(String.init)
        var out: [String] = []
        var codeRun = ""
        func flush() { if !codeRun.isEmpty { out.append(codeRun); codeRun = "" } }
        for token in tokens {
            let clean = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if let value = words[clean], token.rangeOfCharacter(from: .punctuationCharacters) == nil {
                codeRun += value
            } else {
                flush()
                out.append(token)
            }
        }
        flush()
        return out.joined(separator: " ").replacingOccurrences(of: "AirIndia", with: "Air India")
    }
}
