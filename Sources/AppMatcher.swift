import Foundation

/// Picks the installed app that was meant. If two apps fit equally well it picks neither.
enum AppMatcher {
    enum Result: Equatable {
        case found(String)
        case several([String])
        case none
    }

    private static let nicknames = [
        "vs code": "visual studio code", "chrome": "google chrome", "settings": "system settings",
        "word": "microsoft word", "excel": "microsoft excel", "powerpoint": "microsoft powerpoint",
    ]

    static func match(_ name: String, in installed: [String]) -> Result {
        let askedWords = words(in: name)
        let asked = askedWords.joined(separator: " ")
        guard !asked.isEmpty else { return .none }
        for wanted in [asked, nicknames[asked]].compactMap({ $0 }) {
            // "face time" and "FaceTime" are the same app, so spaces are ignored.
            if let exact = installed.first(where: { squash($0) == squash(wanted) }) { return .found(exact) }
        }
        let close = installed.filter { Set(askedWords).isSubset(of: Set(words(in: $0))) }.sorted()
        if close.count == 1 { return .found(close[0]) }
        return close.isEmpty ? .none : .several(close)
    }

    static func words(in text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func squash(_ name: String) -> String { words(in: name).joined() }
}
