import AVFoundation
import Speech

/// Decides which words are meant for Mo. It works in two ways: while you hold the shortcut, and by
/// waiting for its name. Words heard while waiting are dropped. Only what follows the name is passed on.
final class SpeechListener {
    var onWake: (() -> Void)?
    var onWords: ((String) -> Void)?
    var onFinish: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onSilence: (() -> Void)?
    var onDictated: ((String) -> Void)?
    var onDictationEnd: (() -> Void)?

    private enum Mode { case off, waiting, woken, holding, released, dictating }

    private let microphone = Microphone()
    private let recognizer = Recognizer()
    private var timer: Timer?
    private var mode = Mode.off
    private var wakeOn = false
    private var followingUp = false
    private var finals: [Recognizer.Piece] = []
    private var latest: Recognizer.Piece?
    /// Anything said before this moment is ignored.
    private var from = 0.0
    private var heard = ""
    private var opened = Date()
    private var began = Date()
    private var changed = Date()
    private var failures = 0
    private var settled = false
    /// True if the name was heard while something else kept talking.
    private var inNoise = false
    private var wholeSince: Date?
    private var lastSeconds = 0.0
    private var lastSound = Date()

    init() {
        recognizer.onPiece = { [weak self] in self?.received($0) }
        recognizer.onProblem = { [weak self] in self?.failed($0) }
        microphone.onProblem = { [weak self] in self?.failed("The microphone stopped") }
    }

    // MARK: Permission

    static var isAllowed: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func askPermission(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { done(isAllowed) }
            }
        }
    }

    // MARK: Ways to listen

    func setWake(_ on: Bool) {
        wakeOn = on
        if on {
            if mode == .off { waitForName() }
        } else if mode == .waiting || mode == .woken {
            rest()
        }
    }

    private func waitForName() {
        guard wakeOn, open() else { return rest() }
        begin(.waiting)
    }

    /// Listens for a follow-up without needing the name again. Saying nothing is fine.
    func listenAgain() -> Bool {
        guard mode == .off || mode == .waiting, open() else { return false }
        begin(.woken)
        followingUp = true
        return true
    }

    /// You are holding the shortcut.
    func start() {
        guard mode != .holding, mode != .released else { return }
        guard open() else { return rest() }
        begin(.holding)
    }

    /// You let go of the keys. Wait briefly for the last word, then finish.
    func stop() {
        guard mode == .holding else { return }
        mode = .released
        recognizer.settle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.mode == .released else { return }
            self.finish()
        }
    }

    // MARK: Dictation

    func dictate() -> Bool {
        guard mode == .off || mode == .waiting, open() else { return false }
        begin(.dictating)
        return true
    }

    func endDictation() {
        guard mode == .dictating else { return }
        if wakeOn { begin(.waiting) } else { rest() }
        onDictationEnd?()
    }

    private func dictated(_ piece: Recognizer.Piece) {
        changed = Date()
        if piece.isFinal {
            latest = nil
            return write(piece.text, upTo: piece.end)
        }
        // A new phrase has begun but the last one never got its final version, so use what was heard.
        if let old = latest, piece.start > old.start + 0.3 { write(old.text, upTo: piece.start) }
        guard mode == .dictating else { return }
        if piece.text != latest?.text { settled = false }
        latest = piece
        if AppMatcher.words(in: piece.text) == ["stop", "dictation"] { return endDictation() }
        onWords?(piece.text)
    }

    private func write(_ spoken: String, upTo end: Double) {
        from = max(from, end)
        let (text, stop) = Dictation.clean(spoken)
        if !text.isEmpty { onDictated?(text) }
        if stop { endDictation() }
    }

    // MARK: State

    var isDictating: Bool { mode == .dictating }
    var isWaiting: Bool { mode == .waiting }
    var isListening: Bool { ![.off, .waiting].contains(mode) }

    /// Starts fresh, for example after sleep.
    func restart() {
        guard mode == .waiting || mode == .off else { return }
        rest()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.mode == .off, self.wakeOn else { return }
            self.waitForName()
        }
    }

    // MARK: Hearing

    private func begin(_ new: Mode) {
        mode = new
        followingUp = false
        inNoise = false
        wholeSince = nil
        forget()
        began = Date()
        if timer == nil {
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func forget() {
        recognizer.settle()
        from = max(recognizer.seconds, latest?.end ?? 0)
        finals = []
        latest = nil
        heard = ""
        changed = Date()
    }

    private func tick() {
        let quiet = Date().timeIntervalSince(changed)
        // If no sound at all has come in for a while, the microphone has gone quiet, so start again.
        if recognizer.seconds != lastSeconds {
            lastSeconds = recognizer.seconds
            lastSound = Date()
        } else if mode == .waiting, Date().timeIntervalSince(lastSound) > 8 {
            lastSound = Date()
            remember("no sound, restarting")
            return restart()
        }
        switch mode {
        case .waiting:
            // Ordinary talk has ended, so forget it. What you say next can start with the name.
            if !heard.isEmpty, quiet > 1 { forget() }
            if heard.isEmpty, Date().timeIntervalSince(opened) > 900 {
                rest()
                waitForName()
            }
        case .woken:
            // Other talk won't stop for you, so go once your sentence is done.
            if inNoise, !heard.isEmpty, wholeSince.map({ Date().timeIntervalSince($0) > 0.5 }) ?? (Date().timeIntervalSince(began) > 9) {
                return finish()
            }
            if quiet > (heard.isEmpty ? 6 : 1.3) || Date().timeIntervalSince(began) > 45 { finish() }
        case .dictating:
            if latest != nil, quiet > 0.8, !settled {
                settled = true
                recognizer.settle()
            }
            // Still no final version, so use what was heard.
            if let old = latest, quiet > 2 {
                latest = nil
                write(old.text, upTo: old.end)
            }
            guard mode == .dictating else { return }
            if quiet > 7 || Date().timeIntervalSince(began) > 600 { endDictation() }
        default: break
        }
    }

    /// The final version of a short phrase sometimes loses words that the draft had right.
    static func better(final: String, draft: String?) -> String {
        guard let draft else { return final }
        let kept = AppMatcher.words(in: final).count
        let had = AppMatcher.words(in: draft).count
        return Double(kept) < Double(had) * 0.7 ? draft : final
    }

    private func received(_ new: Recognizer.Piece) {
        var piece = new
        if piece.isFinal, let latest, latest.start < piece.end {
            piece = Recognizer.Piece(start: piece.start, end: piece.end, text: Self.better(final: piece.text, draft: latest.text), isFinal: true)
        }
        remember("raw \(mode) \(piece.isFinal ? "final" : "draft") \(String(format: "%.1f-%.1f from %.1f", piece.start, piece.end, from)) \(piece.text)")
        guard mode != .off, piece.end > from + (mode == .dictating ? 0.05 : 0.2), piece.text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        failures = 0
        if mode == .dictating { return dictated(piece) }
        if piece.isFinal {
            finals.append(piece)
            latest = nil
        } else {
            latest = piece
        }
        let text = (finals + [latest].compactMap { $0 }).map(\.text).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        remember("\(mode) \(piece.isFinal ? "final" : "draft") \(String(format: "%.1f-%.1f", piece.start, piece.end)) \(text)")
        heardWords(text)
        // These need no more words, so act now. Otherwise a TV or other people talking would get added on.
        if mode == .woken, piece.isFinal, WakeWord.isStop(heard) || Dictation.isStart(heard) { finish() }
    }

    private func heardWords(_ text: String) {
        let command = WakeWord.command(in: text, extra: Self.extraSpellings)
        var words = text
        switch mode {
        case .waiting:
            let noisy = command == nil ? WakeWord.commandInNoise(text, extra: Self.extraSpellings) : nil
            guard let command = command ?? noisy?.words else {
                if text != heard { changed = Date() }
                heard = text
                // With a video on, there may be no silence for a long time. Keep only the latest words.
                if finals.count > 3 { finals.removeFirst(finals.count - 3) }
                return
            }
            inNoise = noisy != nil
            wholeSince = noisy?.isWhole == true ? Date() : nil
            mode = .woken
            began = Date()
            changed = began
            heard = ""
            words = command
            onWake?()
        case .woken where inNoise:
            let noisy = WakeWord.commandInNoise(text, extra: Self.extraSpellings)
            words = noisy?.words ?? heard
            if noisy?.isWhole != true { wholeSince = nil } else if wholeSince == nil { wholeSince = Date() }
        case .woken: words = command ?? text
        default: break
        }
        guard words != heard else { return }
        heard = words
        changed = Date()
        if !words.isEmpty { onWords?(words) }
    }

    private func finish() {
        let text = heard
        let silence = followingUp && text.isEmpty
        if wakeOn { begin(.waiting) } else { rest() }
        if silence { onSilence?() } else { onFinish?(text) }
    }

    private func failed(_ problem: String) {
        remember("failed: \(problem)")
        let wasHolding = mode == .holding || mode == .released
        if mode == .dictating { onDictationEnd?() }
        rest()
        failures += 1
        if wasHolding || failures == 3 { onError?("Speech stopped: \(problem)") }
        // If it keeps failing, try less often, but never give up.
        DispatchQueue.main.asyncAfter(deadline: .now() + (failures < 4 ? 1 : 10)) { [weak self] in
            guard let self, self.mode == .off, self.wakeOn else { return }
            self.waitForName()
        }
    }

    private func open() -> Bool {
        guard Self.isAllowed else { return false }
        if recognizer.isRunning { return true }
        from = 0
        latest = nil
        opened = Date()
        lastSound = Date()
        recognizer.start()
        guard microphone.open(recognizer) else {
            onError?("No microphone found")
            return false
        }
        return true
    }

    private func rest() {
        timer?.invalidate()
        timer = nil
        mode = .off
        followingUp = false
        microphone.close()
        recognizer.stop()
        finals = []
        latest = nil
        heard = ""
        from = 0
    }

    /// More spellings can be added without rebuilding:
    /// defaults write local.mickey.agent wakeWords -array "spelling one" "spelling two"
    private static var extraSpellings: [String] {
        UserDefaults.standard.stringArray(forKey: "wakeWords") ?? []
    }

    // MARK: Testing

    /// Only while testing, and only in memory: defaults write local.mickey.agent testing -bool YES
    private var recent: [String] = []
    private func remember(_ note: String) {
        guard UserDefaults.standard.bool(forKey: "testing") else { return recent = [] }
        let time = String(format: "%.1f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))
        recent = Array((recent + ["\(time) \(note)"]).suffix(80))
    }
    func recentNotes() -> String { recent.joined(separator: "\n") }

    var status: String { "\(mode), microphone: \(microphone.name), failures: \(failures)" }
}

/// The Mac's own microphone, even while you wear AirPods. Using the AirPods microphone all the
/// time would make music sound worse.
private final class Microphone {
    var onProblem: (() -> Void)?
    private(set) var name = "none"
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let control = DispatchQueue(label: "mickey.microphone")
    private let sound = DispatchQueue(label: "mickey.sound")
    private static let builtIn = Int32(bitPattern: 0x626C_746E) // "bltn"

    init() {
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
            self?.onProblem?()
        }
    }

    func open(_ listener: AVCaptureAudioDataOutputSampleBufferDelegate) -> Bool {
        if session.inputs.isEmpty, !connect(listener) { return false }
        let session = self.session
        control.async { if !session.isRunning { session.startRunning() } }
        return true
    }

    func close() {
        let session = self.session
        control.async { if session.isRunning { session.stopRunning() } }
    }

    private func connect(_ listener: AVCaptureAudioDataOutputSampleBufferDelegate) -> Bool {
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        guard let device = all.first(where: { $0.transportType == Self.builtIn }) ?? AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        output.setSampleBufferDelegate(listener, queue: sound)
        session.addOutput(output)
        name = device.localizedName
        return true
    }
}
