import Foundation

/// Spots "Momo" at the start of what you say. Speech recognition spells it in different ways.
enum WakeWord {
    static let spellings = ["momo", "mumo", "mumu", "momu", "momoh", "mo mo", "moe moe", "mow mow", "hemo", "hemomo", "hamo", "hamomo", "h mo", "h momo", "mom o"]
    /// "Momo" often gets heard as one of these. They are ordinary words, so they only count before a command word or after "hey".
    private static let maybe: Set<String> = ["memo", "moma", "mummy", "mom", "mum", "hu"]
    private static let commandWords: Set<String> = [
        "open", "close", "stop", "start", "cancel", "play", "pause", "next", "previous", "skip", "volume", "mute", "unmute", "brightness",
        "set", "remind", "remember", "forget", "find", "search", "google", "show", "type", "write", "press", "click", "scroll", "read",
        "explain", "summarise", "summarize", "quiz", "dictate", "dictation", "send", "make", "take", "turn", "what", "what's", "how", "who",
        "when", "where", "why", "can", "could", "please", "tell", "go", "quit", "launch", "switch", "lock", "new",
    ]

    /// The words after "Momo", or nil if you didn't start with it.
    static func command(in text: String, extra: [String] = []) -> String? {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !clean($0).isEmpty }
        var greeted = false
        if let first = words.first, words.count > 1, ["hey", "ok", "okay"].contains(clean(first)) {
            words.removeFirst()
            greeted = true
        }
        if let first = words.first, maybe.contains(clean(first)), greeted || words.count > 1 && commandWords.contains(clean(words[1])) {
            return words.dropFirst().joined(separator: " ")
        }
        for spelling in spellings + extra {
            let wanted = spelling.lowercased().split(separator: " ").map(String.init)
            if !wanted.isEmpty, words.count >= wanted.count, words.prefix(wanted.count).map(clean) == wanted {
                return words.dropFirst(wanted.count).joined(separator: " ")
            }
        }
        return nil
    }

    /// Finds the name at the start of a sentence while a video or other people keep talking.
    /// `isWhole` means another sentence has begun, so the command is complete.
    static func commandInNoise(_ text: String, extra: [String] = []) -> (words: String, isWhole: Bool)? {
        let marked = text.replacingOccurrences(of: #"([.?!…])\s*"#, with: "$1\n", options: .regularExpression)
        let sentences = marked.components(separatedBy: "\n").filter { !$0.allSatisfy { !$0.isLetter && !$0.isNumber } }
        for index in sentences.indices.dropFirst().reversed() {
            guard let words = command(in: sentences[index], extra: extra) else { continue }
            if !words.isEmpty { return (words, index + 1 < sentences.count) }
            // "Momo." and then the command as its own sentence.
            return index + 1 < sentences.count ? (sentences[index + 1], index + 2 < sentences.count) : ("", false)
        }
        return nil
    }

    static func isStop(_ text: String) -> Bool {
        ["stop", "stop it", "cancel", "never mind", "nevermind"]
            .contains(text.split(whereSeparator: \.isWhitespace).map { clean(String($0)) }.joined(separator: " "))
    }

    private static func clean(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
}
