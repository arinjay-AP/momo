import AVFoundation

/// Reads Momo's answers out loud with a voice that is already on this Mac.
/// Some newer voices only work through macOS's own `say` command, so it can use both.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    struct Choice: Equatable {
        let id: String
        let title: String
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var process: Process?
    private var done: (() -> Void)?
    private var sayVoices: [String] = []

    override init() {
        super.init()
        synthesizer.delegate = self
        sayVoices = Self.findSayVoices()
    }

    // MARK: Choosing a voice

    /// Best first: voices you downloaded, then the newer built-in ones, then a few basic ones.
    var choices: [Choice] {
        let normal = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) }
        let good = normal.filter { $0.quality != .default }
            .sorted { ($0.quality.rawValue, $0.language == "en-IN" ? 1 : 0, $1.name) > ($1.quality.rawValue, $1.language == "en-IN" ? 1 : 0, $0.name) }
        let basic = ["Samantha", "Karen", "Daniel", "Rishi"].compactMap { name in normal.first { $0.name == name && $0.quality == .default } }
        return good.map { Choice(id: $0.identifier, title: $0.name) }
            + sayVoices.map { Choice(id: "say:" + $0, title: "\($0.components(separatedBy: " (")[0]) (Indian English)") }
            + basic.map { Choice(id: $0.identifier, title: "\($0.name) (basic)") }
    }

    var current: Choice? {
        let all = choices
        let saved = UserDefaults.standard.string(forKey: "voice")
        return all.first { $0.id == saved } ?? all.first
    }

    func choose(_ id: String) { UserDefaults.standard.set(id, forKey: "voice") }

    /// Indian English voices that `say` has but the usual speech system doesn't offer.
    private static func findSayVoices() -> [String] {
        let known = Set(AVSpeechSynthesisVoice.speechVoices().map(\.name))
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", "?"]
        process.standardOutput = output
        guard (try? process.run()) != nil else { return [] }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.components(separatedBy: "\n").compactMap { line in
            guard let code = line.range(of: " en_IN ") else { return nil }
            let name = line[..<code.lowerBound].trimmingCharacters(in: .whitespaces)
            return known.contains(name) ? nil : name
        }.sorted(by: >)
    }

    // MARK: Talking

    func speak(_ text: String, done: @escaping () -> Void) {
        stop()
        guard let voice = current else { return done() }
        self.done = done
        if voice.id.hasPrefix("say:") {
            say(text, voice: String(voice.id.dropFirst(4)))
        } else {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(identifier: voice.id)
            synthesizer.speak(utterance)
        }
    }

    /// Stops without calling `done`.
    func stop() {
        done = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        process?.terminate()
        process = nil
    }

    private func say(_ text: String, voice: String) {
        let process = Process()
        let input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-f", "-"]
        process.standardInput = input
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self, self.process === ended else { return }
                self.process = nil
                self.finished()
            }
        }
        self.process = process
        do {
            try process.run()
            // [[ ]] would be read as voice commands and not as words.
            input.fileHandleForWriting.write(Data(text.replacingOccurrences(of: "[[", with: "").utf8))
            try? input.fileHandleForWriting.close()
        } catch {
            self.process = nil
            finished()
        }
    }

    private func finished() {
        let done = self.done
        self.done = nil
        done?()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.finished() }
    }
}
