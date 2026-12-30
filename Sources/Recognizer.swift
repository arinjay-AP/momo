import AVFoundation
import Speech

/// Apple's on-device speech system for macOS 26 and later. It runs without breaks, so no words get lost.
final class Recognizer: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Some words and when they were said, in seconds since listening began.
    struct Piece {
        let start: Double
        let end: Double
        let text: String
        let isFinal: Bool
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// Both are called on the main thread.
    var onPiece: ((Piece) -> Void)?
    var onProblem: ((String) -> Void)?

    private let lock = NSLock()
    private var run = 0
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var target: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var frames = 0.0
    private var work: Task<Void, Never>?

    var isRunning: Bool { locked { work != nil } }
    /// Seconds of sound heard so far.
    var seconds: Double { locked { target.map { frames / $0.sampleRate } ?? 0 } }

    func start() {
        stop()
        let current = locked { run }
        let task = Task { [weak self] in
            do {
                try await self?.listen(current)
            } catch {
                let text = error.localizedDescription
                DispatchQueue.main.async {
                    guard let self, self.locked({ self.run }) == current else { return }
                    self.stop()
                    self.onProblem?(text)
                }
            }
        }
        locked { work = task }
    }

    func stop() {
        let (oldInput, oldAnalyzer, oldWork) = locked {
            let old = (input, analyzer, work)
            run += 1
            input = nil
            analyzer = nil
            target = nil
            converter = nil
            frames = 0
            work = nil
            return old
        }
        oldInput?.finish()
        oldWork?.cancel()
        if let oldAnalyzer { Task { await oldAnalyzer.cancelAndFinishNow() } }
    }

    /// Asks for a final answer on everything said so far.
    func settle() {
        if let analyzer = locked({ analyzer }) { Task { try? await analyzer.finalize(through: nil) } }
    }

    private func listen(_ current: Int) async throws {
        let transcriber = try await Self.transcriber([.volatileResults, .fastResults])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Problem(errorDescription: "No usable sound format")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        try await analyzer.prepareToAnalyze(in: format)
        let (sound, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let wanted = locked {
            guard run == current else { return false }
            input = feed
            target = format
            self.analyzer = analyzer
            return true
        }
        guard wanted else { return await analyzer.cancelAndFinishNow() }
        try await analyzer.start(inputSequence: sound)
        for try await result in transcriber.results {
            let piece = Piece(start: result.range.start.seconds, end: result.range.end.seconds,
                              text: String(result.text.characters), isFinal: result.isFinal)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.locked({ self.run }) == current else { return }
                self.onPiece?(piece)
            }
        }
    }

    private static func transcriber(_ options: Set<SpeechTranscriber.ReportingOption>) async throws -> SpeechTranscriber {
        let installed = await SpeechTranscriber.installedLocales
        for name in ["en-IN", "en-US", "en-GB"] {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: name)),
               installed.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
                // Tells macOS this language is in use, so it stays ready after sleep.
                _ = try? await AssetInventory.reserve(locale: locale)
                return SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: options, attributeOptions: [])
            }
        }
        throw Problem(errorDescription: "Offline English speech isn't on this Mac. Turn on Dictation in System Settings > Keyboard.")
    }

    // MARK: Sound from the microphone

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let description = sample.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let count = AVAudioFrameCount(sample.numSamples)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else { return }
        locked {
            guard let input, let target else { return }
            if converter?.inputFormat != format { converter = AVAudioConverter(from: format, to: target) }
            let size = AVAudioFrameCount(Double(count) * target.sampleRate / format.sampleRate) + 64
            guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: size) else { return }
            var given = false
            var problem: NSError?
            converter.convert(to: converted, error: &problem) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            guard problem == nil, converted.frameLength > 0 else { return }
            frames += Double(converted.frameLength)
            input.yield(AnalyzerInput(buffer: converted))
        }
    }

    private func locked<Value>(_ work: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    /// Reads a sound file, for testing.
    static func transcribe(_ path: String) async -> Tools.Reply {
        do {
            let transcriber = try await transcriber([])
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
            var text = ""
            for try await result in transcriber.results { text += String(result.text.characters) }
            return Tools.Reply(ok: true, text: text)
        } catch {
            return Tools.Reply(ok: false, text: error.localizedDescription)
        }
    }
}
