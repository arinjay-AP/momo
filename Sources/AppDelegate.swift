import AppKit
import ApplicationServices
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let overlay = Overlay()
    private let speech = SpeechListener()
    private let speaker = Speaker()
    private let hotKey = HotKey()
    private let claude = ClaudeSession()
    private let tools = Tools()
    private lazy var log = ActivityLog()
    private var menuBarItem: NSStatusItem?
    private var stateItem: NSMenuItem?
    private var wakeItem: NSMenuItem?
    private var replyItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var chatItem: NSMenuItem?
    private let chat = ChatPermission { AppDelegate.question($0) }
    private let voiceMenu = NSMenu()
    private var locked = false
    private var speaking = false
    private var byVoice = false
    private var request = ""
    private var held: [Reminders.Item] = []
    private var icon = ""
    private var iconTimer: Timer?
    private var dictationApp: pid_t?
    /// How many times in a row it has listened without hearing "Momo".
    private var followUps = 0
    private var questions = 0
    private var lastAnswer = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        addMenu()
        tools.ask = { Self.question($0) }
        tools.request = { [weak self] in self?.claude.busy == true ? self?.request ?? "" : "" }
        let bridged = startBridge()
        Shortcuts.createIfMissing()
        connectSpeech()
        connectReminders()
        startIcon()
        claude.onProgress = { [weak self] in self?.overlay.show($0) }
        claude.onDone = { [weak self] in self?.answered($0) }
        hotKey.onPress = { [weak self] in self?.holding() }
        hotKey.onRelease = { [weak self] in self?.speech.stop() }

        // Never listen while the screen is locked.
        for (name, isLocked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.locked = isLocked
                    self?.updateWake()
                    if !isLocked { self?.sayHeld() }
                }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.speech.restart() }
        }
        if bridged {
            startShortcut()
        } else {
            overlay.show("Momo couldn't open its bridge. Quit and open it again.", for: 8)
        }
        openAtLoginOnce()
        claude.warmUp()
    }

    func applicationWillTerminate(_ notification: Notification) { claude.reset() }

    // MARK: Listening

    private func connectSpeech() {
        speech.onWake = { [weak self] in
            self?.followUps = 0
            self?.questions = 0
            NSSound(named: "Tink")?.play()
            self?.overlay.show("Listening...")
        }
        speech.onWords = { [weak self] in self?.overlay.show($0) }
        speech.onError = { [weak self] in self?.overlay.show($0, for: 6) }
        speech.onSilence = { [weak self] in self?.overlay.hide() }
        speech.onDictated = { [weak self] text in
            // Your words belong in the app you started in, nowhere else.
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == self?.dictationApp else {
                self?.speech.endDictation()
                self?.overlay.show("Dictation stopped because you switched apps", for: 5)
                return
            }
            self?.tools.call("type_text", ["text": text]) { reply in
                DispatchQueue.main.async {
                    self?.log.step("type_text", reply)
                    if !reply.ok {
                        self?.speech.endDictation()
                        self?.overlay.show(reply.text, for: 5)
                    }
                }
            }
        }
        speech.onDictationEnd = { [weak self] in
            self?.log.end("Dictation finished")
            self?.overlay.show("Dictation finished", for: 2)
        }
        speech.onFinish = { [weak self] in
            self?.byVoice = true
            self?.command($0)
        }
    }

    private func startDictation() {
        hush()
        dictationApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard speech.dictate() else { return overlay.show("Dictation couldn't start", for: 4) }
        log.begin("Dictation")
        NSSound(named: "Tink")?.play()
        overlay.show("Dictating. Say \"stop dictation\" to finish.")
    }

    // MARK: Reminders

    private func connectReminders() {
        tools.reminders.onDue = { [weak self] item in
            MainActor.assumeIsolated {
                NSSound(named: "Glass")?.play()
                self?.held.append(item)
                self?.sayHeld()
            }
        }
        tools.reminders.start()
    }

    /// Reminders wait while the screen is locked or Momo is busy with you.
    private func sayHeld() {
        guard !held.isEmpty, !locked else { return }
        guard !claude.busy, !speaking, !speech.isListening else {
            overlay.show("Reminder: " + (held.last?.message ?? ""), for: 8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.sayHeld() }
            return
        }
        let text = held.map { item in
            let late = Date().timeIntervalSince(item.time) > 120 ? ", from " + Reminders.describe(item.time) : ""
            return "Reminder\(late): \(item.message)"
        }.joined(separator: ". ")
        held = []
        byVoice = false
        overlay.show(text, for: 30)
        if repliesOn { say(text) }
    }

    /// The shortcut needs Accessibility permission, so keep checking until you allow it.
    private func startShortcut(asked: Bool = false) {
        if hotKey.start() {
            if SpeechListener.isAllowed { ready() } else { askPermission() }
            return
        }
        if !asked {
            Tools.askForPermission()
            overlay.show("Turn on Momo in System Settings > Privacy & Security > Accessibility")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.startShortcut(asked: true) }
    }

    /// Holding the shortcut while Claude is working or talking stops it, then listens.
    private func holding() {
        if speech.isDictating { return speech.endDictation() }
        hush()
        if claude.busy { claude.stop() }
        guard SpeechListener.isAllowed else { return askPermission() }
        followUps = 0
        questions = 0
        overlay.show("Listening...")
        speech.start()
    }

    private func command(_ words: String) {
        guard !words.isEmpty else { return overlay.show("I didn't hear anything", for: 2.5) }
        if WakeWord.isStop(words) { return stopClaude() }
        if Dictation.isStart(words) { return startDictation() }
        hush()
        if claude.busy {
            claude.stop()
            log.end("Stopped for a new request")
        }
        overlay.show(words)
        log.begin(words)
        request = words
        if let action = Shortcuts.instruction(for: words, in: Shortcuts.load()) {
            request += " " + action
            claude.ask("Run my saved shortcut \"\(words)\": \(action)", continuing: false)
        } else {
            claude.ask(words, continuing: followUps + questions > 0)
        }
    }

    // MARK: Answering

    private func answered(_ text: String) {
        log.end(text)
        lastAnswer = text
        overlay.show(text, for: max(8, Double(text.count) / 12))
        guard repliesOn, !locked else { return listenForMore() }
        say(text)
    }

    private func say(_ text: String) {
        // Stop listening while talking, or Momo would hear itself.
        speaking = true
        updateWake()
        speaker.speak(text) { [weak self] in
            MainActor.assumeIsolated {
                self?.speaking = false
                self?.listenForMore()
            }
        }
    }

    /// Listens for a few seconds without needing "Momo". At most three times in a row, so a
    /// TV or other people can't keep it going.
    private func listenForMore() {
        updateWake()
        // A question from Momo, as in a quiz, expects an answer, so it may go on for longer.
        let asked = lastAnswer.hasSuffix("?")
        guard byVoice, wakeOn, !locked, followUps < 3 || asked && questions < 20 else { return }
        byVoice = false
        if asked { questions += 1 } else { followUps += 1 }
        if speech.listenAgain(), !asked { overlay.show("Anything else?") }
    }

    private func hush() {
        speaker.stop()
        guard speaking else { return }
        speaking = false
        updateWake()
    }

    private static func question(_ text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Momo is asking first"
        alert.informativeText = text
        alert.addButton(withTitle: "No")
        alert.addButton(withTitle: "Yes")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.level = .modalPanel
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func ready() {
        updateWake()
        overlay.show(wakeOn ? "Momo is ready. Say \"Hey Momo\", then what you want." : "Momo is ready. Hold \\ and backspace, then speak.", for: 4)
    }

    private func askPermission() {
        SpeechListener.askPermission { [weak self] allowed in
            if allowed {
                self?.ready()
            } else {
                self?.overlay.show("Allow Microphone and Speech Recognition in System Settings > Privacy & Security", for: 8)
            }
        }
    }

    // MARK: Bridge

    private func startBridge() -> Bool {
        let tools = self.tools
        let chat = self.chat
        return Bridge.serve(allowClaudeApp: { chat.isAllowed() }) { [weak self] tool, args, done in
            switch tool {
            case "say":
                DispatchQueue.main.async {
                    self?.byVoice = false
                    self?.command(args["text"] as? String ?? "")
                }
                done(Tools.Reply(ok: true, text: "Sent to Claude."))
            case "status":
                DispatchQueue.main.async { done(Tools.Reply(ok: true, text: self?.status ?? "")) }
            case "notes":
                DispatchQueue.main.async { done(Tools.Reply(ok: true, text: self?.speech.recentNotes() ?? "")) }
            case "hear":
                Task { done(await Recognizer.transcribe(args["path"] as? String ?? "")) }
            case "test_shortcut":
                HotKey.pressForTest { DispatchQueue.main.async { done(Tools.Reply(ok: true, text: self?.status ?? "")) } }
            default:
                tools.call(tool, args) { reply in
                    DispatchQueue.main.async { self?.log.step(tool, reply) }
                    done(reply)
                }
            }
        }
    }

    private var status: String {
        speech.status + ", icon: \(icon), talking: \(speaking), Claude busy: \(claude.busy), opens at login: \(SMAppService.mainApp.status == .enabled), voice: \(speaker.current?.title ?? "none")"
    }

    // MARK: Icon

    private func startIcon() {
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.updateIcon() } }
        RunLoop.main.add(timer, forMode: .common)
        iconTimer = timer
    }

    private var activity: (icon: String, text: String) {
        if speech.isDictating { return ("character.cursor.ibeam", "Dictating") }
        if speech.isListening { return ("mic.fill", "Listening to you") }
        if speaking { return ("speaker.wave.2.fill", "Talking") }
        if claude.busy { return ("hourglass", "Working") }
        if speech.isWaiting { return ("waveform", "Waiting for \"Hey Momo\"") }
        return ("mic.slash", "Not listening")
    }

    private func updateIcon() {
        let now = activity
        guard now.icon != icon else { return }
        icon = now.icon
        menuBarItem?.button?.image = NSImage(systemSymbolName: now.icon, accessibilityDescription: "Momo: " + now.text)
        menuBarItem?.button?.toolTip = "Momo: " + now.text
        stateItem?.title = "Momo is: " + now.text
    }

    // MARK: Menu

    private var wakeOn: Bool { UserDefaults.standard.object(forKey: "wake") as? Bool ?? true }
    private var repliesOn: Bool { UserDefaults.standard.object(forKey: "replies") as? Bool ?? true }

    private func addMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Momo")
        let menu = NSMenu()
        menu.delegate = self
        stateItem = menu.addItem(withTitle: "Momo is starting", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Say \"Hey Momo\", or hold \\ and backspace", action: nil, keyEquivalent: "")
        add("Stop Claude", #selector(stopClaude), to: menu)
        menu.addItem(.separator())
        add("Activity...", #selector(showActivity), to: menu)
        add("Edit Shortcuts...", #selector(editShortcuts), to: menu)
        add("Edit Memory...", #selector(editMemory), to: menu)
        menu.addItem(.separator())
        wakeItem = add("Listen for \"Hey Momo\"", #selector(toggleWake), to: menu)
        replyItem = add("Speak Replies", #selector(toggleReplies), to: menu)
        let voices = menu.addItem(withTitle: "Voice", action: nil, keyEquivalent: "")
        voices.submenu = voiceMenu
        chatItem = add("Allow Claude Chats for 1 Hour", #selector(toggleChat), to: menu)
        loginItem = add("Open at Login", #selector(toggleLogin), to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Momo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        menuBarItem = item
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        wakeItem?.state = wakeOn ? .on : .off
        replyItem?.state = repliesOn ? .on : .off
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        chatItem?.state = chat.isOn ? .on : .off
        voiceMenu.removeAllItems()
        for choice in speaker.choices {
            let item = add(choice.title, #selector(chooseVoice), to: voiceMenu)
            item.representedObject = choice.id
            item.state = choice == speaker.current ? .on : .off
        }
        voiceMenu.addItem(.separator())
        add("Get Better Voices...", #selector(getVoices), to: voiceMenu)
    }

    @objc private func chooseVoice(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        speaker.choose(id)
        say("Hi, this is how I sound now.")
    }

    @objc private func getVoices() {
        overlay.show("Open Accessibility > Read & Speak > System Voice > Manage Voices, then English", for: 12)
        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    private func updateWake() { speech.setWake(wakeOn && !locked && !speaking) }

    @objc private func stopClaude() {
        hush()
        if claude.busy { claude.stop() }
        log.end("Stopped")
        overlay.show("Stopped", for: 2)
    }

    @objc private func showActivity() { log.show() }

    @objc private func editShortcuts() {
        Shortcuts.createIfMissing()
        edit(Shortcuts.path)
    }

    @objc private func editMemory() {
        Memory.createIfMissing()
        edit(Memory.path)
    }

    private func edit(_ path: String) {
        NSWorkspace.shared.open([URL(fileURLWithPath: path)],
                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func toggleWake() {
        UserDefaults.standard.set(!wakeOn, forKey: "wake")
        updateWake()
        overlay.show(wakeOn ? "Waiting for \"Hey Momo\"" : "The microphone is off until you hold \\ and backspace", for: 3)
    }

    @objc private func toggleChat() { chat.set(!chat.isOn) }

    @objc private func toggleReplies() {
        UserDefaults.standard.set(!repliesOn, forKey: "replies")
        if !repliesOn { hush() }
    }

    @objc private func toggleLogin() { setLogin(SMAppService.mainApp.status != .enabled) }

    /// Turned on the first time only. After that it stays the way you leave it.
    private func openAtLoginOnce() {
        guard !UserDefaults.standard.bool(forKey: "loginSet") else { return }
        UserDefaults.standard.set(true, forKey: "loginSet")
        setLogin(true)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            overlay.show("Couldn't change Open at Login: \(error.localizedDescription)", for: 6)
        }
    }
}
