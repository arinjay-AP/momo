import Foundation

/// Things you asked Momo to remember, in a plain text file you can edit.
enum Memory {
    static let path = Bridge.folder + "/memory.txt"
    private static let limit = 100

    static func facts(in file: String) -> [String] {
        file.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// Passwords, codes, card and ID numbers don't belong in a text file.
    static func isSecret(_ fact: String) -> Bool {
        let words = Set(AppMatcher.words(in: fact))
        if !words.isDisjoint(with: ["password", "passcode", "pin", "otp", "cvv", "aadhaar", "aadhar", "passport", "pan"]) { return true }
        return fact.filter(\.isNumber).count >= 11
    }

    /// Only your own words can change the memory, never something on a web page.
    static func mayRemember(_ request: String) -> Bool {
        let words = Set(AppMatcher.words(in: request))
        return words.contains("remember") || words.contains("mind") || (words.contains("forget") && !words.isDisjoint(with: ["don", "dont"]))
    }

    static func mayForget(_ request: String) -> Bool {
        !Set(AppMatcher.words(in: request)).isDisjoint(with: ["forget", "remove", "delete", "memory"])
    }

    static func load() -> [String] { facts(in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "") }

    static func add(_ fact: String) -> String {
        let line = fact.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, line.count <= 300, !line.hasPrefix("#") else { return "That can't be saved." }
        guard !isSecret(line) else { return "Not saved. Momo doesn't keep passwords, codes, card numbers or ID numbers." }
        var all = load()
        guard !all.contains(line) else { return "Already saved." }
        guard all.count < limit else { return "The memory is full. Remove something first." }
        all.append(line)
        return save(all) ? "Saved." : "It couldn't be saved."
    }

    static func remove(_ text: String) -> String {
        let wanted = Set(AppMatcher.words(in: text))
        let all = load()
        let matches = all.filter { !wanted.isEmpty && wanted.isSubset(of: Set(AppMatcher.words(in: $0))) }
        guard matches.count == 1 else {
            return matches.isEmpty ? "Nothing saved matches that." : "Several match, so nothing was removed: " + matches.joined(separator: "; ")
        }
        return save(all.filter { $0 != matches[0] }) ? "Removed: \(matches[0])" : "It couldn't be changed."
    }

    static func createIfMissing() { if !FileManager.default.fileExists(atPath: path) { _ = save([]) } }

    private static func save(_ facts: [String]) -> Bool {
        let text = "# What Momo remembers about you. One per line. Delete a line to make it forget.\n" + facts.map { $0 + "\n" }.joined()
        return FileManager.default.createFile(atPath: path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
    }
}
