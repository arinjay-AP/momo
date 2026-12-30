import Foundation

/// Understands the few phrases that control dictation. Everything else is typed as you said it.
enum Dictation {
    static func isStart(_ text: String) -> Bool {
        ["dictate", "dictation", "start dictation", "start dictating", "take dictation", "begin dictation", "start a dictation"]
            .contains(AppMatcher.words(in: text).joined(separator: " "))
    }

    /// The text to type, and whether you asked to stop.
    static func clean(_ spoken: String) -> (text: String, stop: Bool) {
        var text = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        var stop = false
        // Speech can start with stray dots, and "stop" sometimes gets split off from "dictation".
        text = text.replacingOccurrences(of: #"^[\s.,;:!?…-]+"#, with: "", options: .regularExpression)
        if [["dictation"], ["dictating"], ["the", "dictation"], ["stop"], ["stop", "it"], ["stop", "the"], ["stop", "typing"]].contains(AppMatcher.words(in: text)) { return ("", true) }
        if let end = text.range(of: #"(?i)\W*\b(stop|end|finish) (dictation|dictating)\W*$"#, options: .regularExpression) {
            text.removeSubrange(end)
            stop = true
        }
        text = text.replacingOccurrences(of: #"(?i)[,.]?\s*\bnew paragraph\b[,.]?\s*"#, with: "\n\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)[,.]?\s*\bnew line\b[,.]?\s*"#, with: "\n", options: .regularExpression)
        if !text.isEmpty, text.last?.isNewline == false { text += " " }
        return (text, stop)
    }
}
