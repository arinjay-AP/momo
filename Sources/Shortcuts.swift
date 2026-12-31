import Foundation

/// Your own phrases, kept in a plain text file. Each line is: phrase = what to do
enum Shortcuts {
    static let path = Bridge.folder + "/shortcuts.txt"

    static let starter = """
    # Your Momo shortcuts. One per line:   phrase = what to do
    # Say "Hey Momo, study mode" to run the one below. Save this file after changing it.
    # Lines that start with # are ignored.

    study mode = Open Notes, then open Spotify

    """

    /// What to do for these words, or nil if they aren't one of your phrases.
    static func instruction(for spoken: String, in file: String) -> String? {
        var said = AppMatcher.words(in: spoken)
        if said.last == "please" { said.removeLast() }
        let shorter = ["start", "run", "begin", "do"].contains(said.first ?? "") ? Array(said.dropFirst()) : said
        for line in file.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let phrase = AppMatcher.words(in: String(line[..<equals]))
            let action = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if !phrase.isEmpty, !action.isEmpty, phrase == said || phrase == shorter { return action }
        }
        return nil
    }

    static func load() -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    static func createIfMissing() {
        guard !FileManager.default.fileExists(atPath: path) else { return }
        try? starter.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
