import AppKit
import ApplicationServices

/// Everything Claude can do through Momo. If it is not here, Claude cannot do it with Momo.
/// Runs on one background queue, so actions never overlap.
final class Tools {
    struct Reply {
        let ok: Bool
        let text: String
    }

    static let definitions: [[String: Any]] = [
        tool("open_app", "Open an installed Mac app and bring it to the front. Returns its screen.",
             ["name": ["type": "string"]], ["name"]),
        tool("open_url", "Open a web page in the default browser. For a web search, open the site's search address directly.",
             ["url": ["type": "string"]], ["url"]),
        tool("read_screen", "List the buttons, fields and text in the front window, each with a number.", [:], []),
        tool("click", "Click an item by its number from the latest screen list. Returns the new screen.",
             ["item": ["type": "integer"]], ["item"]),
        tool("type_text", "Type text at the cursor, or into an item if its number is given.",
             ["text": ["type": "string"], "item": ["type": "integer"]], ["text"]),
        tool("press_key", "Press a key or shortcut such as return, escape, cmd+n. Returns the new screen.",
             ["key": ["type": "string"]], ["key"]),
        tool("scroll", "Scroll the front window. Returns the new screen.",
             ["direction": ["type": "string", "enum": ["up", "down"]],
              "amount": ["type": "string", "enum": ["little", "normal", "lot"]]], ["direction"]),
        tool("read_page", "Read all the text in the front window, including parts scrolled out of view. For explaining, summarising or quizzing.", [:], []),
        tool("mac_control", "Change volume, music or brightness. play_pause is a toggle. value is 0 to 100 for volume.",
             ["action": ["type": "string", "enum": MacControls.actions], "value": ["type": "integer"]], ["action"]),
        tool("set_reminder", "Set a timer or reminder that Momo says out loud. Give seconds from now, or at as YYYY-MM-DD HH:MM.",
             ["message": ["type": "string"], "seconds": ["type": "integer"], "at": ["type": "string"]], ["message"]),
        tool("list_reminders", "List the timers and reminders that are set, with numbers.", [:], []),
        tool("cancel_reminder", "Cancel one by its number from list_reminders.", ["number": ["type": "integer"]], ["number"]),
        tool("find_files", "Find files by part of their name, a kind, or both. Newest first.",
             ["name": ["type": "string"], "kind": ["type": "string", "enum": ["pdf", "image", "video", "audio", "document", "spreadsheet", "presentation", "folder"]]], []),
        tool("open_file", "Open a file by its number from the latest find_files, or only show it in Finder.",
             ["number": ["type": "integer"], "in_finder": ["type": "boolean"]], ["number"]),
        tool("remember", "Save one short fact, only when the user asks you to remember it.", ["fact": ["type": "string"]], ["fact"]),
        tool("forget", "Remove a saved fact, using words from it, only when the user asks.", ["fact": ["type": "string"]], ["fact"]),
    ]

    private let queue = DispatchQueue(label: "momo.tools")
    private let reader = ScreenReader()
    private let files = Files()
    let reminders = Reminders()
    /// Shows a Yes/No question. Called on the main thread.
    var ask: (@MainActor (String) -> Bool)?
    /// What you said, while a voice command is running. Empty otherwise.
    var request: (@MainActor () -> String)?

    func call(_ name: String, _ args: [String: Any], done: @escaping (Reply) -> Void) {
        queue.async { done(self.run(name, args)) }
    }

    private func run(_ name: String, _ args: [String: Any]) -> Reply {
        if name == "open_app" { return openApp(args["name"] as? String ?? "") }
        if name == "open_url" { return openURL(args["url"] as? String ?? "") }
        if let reply = runWithoutScreen(name, args) { return reply }

        guard AXIsProcessTrusted() else {
            Self.askForPermission()
            return no("Momo needs Accessibility permission: System Settings > Privacy & Security > Accessibility.")
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return no("No app is in front.") }
        let appName = app.localizedName ?? ""
        guard !Safety.isPrivate(app: appName) else { return no("Momo never touches \(appName).") }
        guard !Safety.isSettings(app: appName) else {
            return no("Momo never changes settings or permissions. The user has to do this themselves. Stop here.")
        }

        switch name {
        case "read_screen": return yes(reader.read(app))
        case "read_page": return yes(reader.readText(app))
        case "click": return click(args["item"] as? Int, app: app, appName: appName)
        case "type_text": return type(args["text"] as? String ?? "", into: args["item"] as? Int, app: app, appName: appName)
        case "press_key": return press(args["key"] as? String ?? "", app: app, appName: appName)
        case "scroll": return scroll(args["direction"] as? String ?? "", args["amount"] as? String ?? "normal", app: app)
        default: return no("Unknown tool \(name)")
        }
    }

    private func runWithoutScreen(_ name: String, _ args: [String: Any]) -> Reply? {
        switch name {
        case "mac_control": return MacControls.run(args["action"] as? String ?? "", value: args["value"] as? Int)
        case "set_reminder":
            let answer = reminders.add(args["message"] as? String ?? "Time's up", seconds: args["seconds"] as? Int, at: args["at"] as? String)
            return Reply(ok: answer.hasPrefix("Set"), text: answer)
        case "list_reminders": return yes(reminders.list())
        case "cancel_reminder": return yes(reminders.cancel(args["number"] as? Int ?? 0))
        case "find_files": return files.find(name: args["name"] as? String ?? "", kind: args["kind"] as? String)
        case "open_file": return files.open(args["number"] as? Int ?? 0, inFinder: args["in_finder"] as? Bool ?? false)
        case "remember":
            guard Memory.mayRemember(spoken) else { return no("Only save something when the user asks you to remember it.") }
            return yes(Memory.add(args["fact"] as? String ?? ""))
        case "forget":
            guard Memory.mayForget(spoken) else { return no("Only remove something when the user asks you to.") }
            return yes(Memory.remove(args["fact"] as? String ?? ""))
        default: return nil
        }
    }

    // MARK: Opening

    private func openApp(_ name: String) -> Reply {
        let apps = Self.installedApps()
        switch AppMatcher.match(name, in: Array(apps.keys)) {
        case .none: return no("No installed app is called \"\(name)\".")
        case .several(let names): return no("Several apps match: \(names.joined(separator: ", ")).")
        case .found(let match):
            guard !Safety.isPrivate(app: match) else { return no("Momo never touches \(match).") }
            guard let url = apps[match] else { return no("Not found.") }
            if let reply = openFromDock(match, url) { return reply }
            return launch(match) { finished in
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { app, error in
                    finished(app, error)
                }
            }
        }
    }

    /// Clicks the app's Dock icon with the mouse. Nil means it isn't there or it didn't work.
    private func openFromDock(_ name: String, _ url: URL) -> Reply? {
        guard AXIsProcessTrusted() else { return nil }
        let label = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        guard let icon = ScreenReader.dockIcon(label) ?? ScreenReader.dockIcon(name) else { return nil }
        let id = Bundle(url: url)?.bundleIdentifier
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != id {
            clickMouse(at: CGPoint(x: icon.midX, y: icon.midY))
        }
        for _ in 0..<40 {
            if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == id {
                Thread.sleep(forTimeInterval: 0.4)
                return yes(Safety.isSettings(app: name) ? "Opened \(name)." : "Opened \(name).\n" + reader.read(front))
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    private func openURL(_ text: String) -> Reply {
        guard let url = Safety.allowedURL(text) else { return no("Only normal web addresses can be opened.") }
        if Safety.urlNeedsYes(url), !confirmed("Open this long web address?\n\(url.absoluteString.prefix(400))", back: nil) {
            return no("The user said no.")
        }
        return launch(url.host ?? "the page") { finished in
            NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { app, error in
                finished(app, error)
            }
        }
    }

    private func launch(_ name: String, _ start: (@escaping (NSRunningApplication?, Error?) -> Void) -> Void) -> Reply {
        let waiting = DispatchSemaphore(value: 0)
        var opened: NSRunningApplication?
        var problem: String?
        start { app, error in
            opened = app
            problem = error?.localizedDescription
            waiting.signal()
        }
        guard waiting.wait(timeout: .now() + 8) == .success else { return no("\(name) is taking too long to open.") }
        if let problem { return no("Couldn't open \(name): \(problem)") }
        for _ in 0..<20 where opened?.isActive == false { Thread.sleep(forTimeInterval: 0.1) }
        Thread.sleep(forTimeInterval: 0.4)
        guard AXIsProcessTrusted(), let opened, !Safety.isSettings(app: name) else { return yes("Opened \(name).") }
        return yes("Opened \(name).\n" + reader.read(opened))
    }

    static func installedApps() -> [String: URL] {
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       "/System/Cryptexes/App/System/Applications", NSHomeDirectory() + "/Applications"]
        var apps = ["Finder": URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []
            for item in items where item.pathExtension == "app" {
                let name = item.deletingPathExtension().lastPathComponent
                if apps[name] == nil { apps[name] = item }
            }
        }
        return apps
    }

    // MARK: Clicking, typing and scrolling

    private func click(_ number: Int?, app: NSRunningApplication, appName: String) -> Reply {
        guard let item = item(number, in: app) else { return no("That item is gone. Read the screen again.") }
        guard !Safety.isTerminal(app: appName) else { return no("Momo doesn't control \(appName).") }
        if Safety.clickNeedsYes(name: item.name, app: appName) {
            let what = item.name.isEmpty ? "an unnamed \(item.role.dropFirst(2).lowercased())" : "\"\(item.name.prefix(80))\""
            guard confirmed("Click \(what) in \(appName)?", back: app) else { return no("The user said no. Stop here.") }
        }
        guard press(item) else { return no("It couldn't be clicked.") }
        return screen(app, item.name.isEmpty ? "Clicked." : "Clicked \"\(item.name.prefix(60))\".")
    }

    /// Uses the real mouse first. If the item is covered or can't be reached, it presses it directly.
    private func press(_ item: ScreenReader.Item) -> Bool {
        if let frame = ScreenReader.frame(of: item.element) {
            let point = CGPoint(x: frame.midX, y: frame.midY)
            if ScreenReader.isReachable(point, pid: reader.pid) {
                clickMouse(at: point)
                return true
            }
        }
        return AXUIElementPerformAction(item.element, "AXPress" as CFString) == .success
    }

    /// Glides the pointer over, so you can see what is about to be clicked.
    private func clickMouse(at point: CGPoint) {
        let start = CGEvent(source: nil)?.location ?? point
        for step in 1...12 {
            let part = CGFloat(step) / 12
            let ease = part * part * (3 - 2 * part)
            let now = CGPoint(x: start.x + (point.x - start.x) * ease, y: start.y + (point.y - start.y) * ease)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: now, mouseButton: .left)?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.012)
        }
        for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.04)
        }
    }

    private func type(_ text: String, into number: Int?, app: NSRunningApplication, appName: String) -> Reply {
        guard !text.isEmpty else { return no("No text given.") }
        guard !Safety.isTerminal(app: appName) else { return no("Momo never types in \(appName).") }
        if let number {
            guard let item = item(number, in: app) else { return no("That item is gone. Read the screen again.") }
            guard ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(item.role) else {
                return no("That item isn't a text field.")
            }
            AXUIElementSetAttributeValue(item.element, "AXFocused" as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 0.15)
            if !["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(ScreenReader.focusedRole(pid: app.processIdentifier)) {
                _ = press(item)
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        let role = ScreenReader.focusedRole(pid: app.processIdentifier)
        guard role != "AXSecureTextField" else { return no("Momo never types in password fields.") }
        if text.contains(where: \.isNewline), Safety.newLineNeedsYes(
            app: appName, role: role, field: ScreenReader.focusedName(pid: app.processIdentifier), request: spoken) {
            guard confirmed("Type this in \(appName)? The line breaks could send it.\n\n\(text.prefix(300))", back: app) else {
                return no("The user said no. Stop here.")
            }
        }
        var units = Array(text.replacingOccurrences(of: "\n", with: "\r").utf16)[...]
        while !units.isEmpty {
            guard stillInFront(app) else { return no("You switched apps, so typing stopped.") }
            var size = min(16, units.count)
            // Never cut an emoji in half.
            if size < units.count, UTF16.isLeadSurrogate(units[units.startIndex + size - 1]) { size -= 1 }
            let chunk = Array(units.prefix(size))
            units = units.dropFirst(size)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event?.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return yes("Typed \(text.count) characters.")
    }

    private func press(_ text: String, app: NSRunningApplication, appName: String) -> Reply {
        guard let key = Keys.parse(text) else { return no("Unknown key \"\(text)\".") }
        guard !Safety.isTerminal(app: appName) else { return no("Momo never presses keys in \(appName).") }
        let role = ScreenReader.focusedRole(pid: app.processIdentifier)
        if Safety.keyNeedsYes(key.name, app: appName, role: role, field: ScreenReader.focusedName(pid: app.processIdentifier), request: spoken) {
            guard confirmed("Press \(key.name) in \(appName)?", back: app) else { return no("The user said no. Stop here.") }
        }
        guard stillInFront(app) else { return no("You switched apps, so it stopped.") }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key.code, keyDown: down)
            event?.flags = key.flags
            event?.post(tap: .cghidEventTap)
        }
        return screen(app, "Pressed \(key.name).")
    }

    private func scroll(_ direction: String, _ amount: String, app: NSRunningApplication) -> Reply {
        guard ["up", "down"].contains(direction) else { return no("Direction must be up or down.") }
        let steps = ["little": 5, "lot": 45][amount] ?? 15
        for _ in 0..<steps {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: direction == "up" ? 40 : -40, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.01)
        }
        return screen(app, "Scrolled.")
    }

    // MARK: Helpers

    private func item(_ number: Int?, in app: NSRunningApplication) -> ScreenReader.Item? {
        guard let number, reader.pid == app.processIdentifier, reader.items.indices.contains(number - 1) else { return nil }
        let item = reader.items[number - 1]
        return ScreenReader.currentName(item.element) == nil ? nil : item
    }

    private func stillInFront(_ app: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    private func screen(_ app: NSRunningApplication, _ done: String) -> Reply {
        Thread.sleep(forTimeInterval: 0.35)
        let front = NSWorkspace.shared.frontmostApplication ?? app
        let frontName = front.localizedName ?? ""
        if Safety.isPrivate(app: frontName) || Safety.isSettings(app: frontName) { return yes(done) }
        return yes(done + "\n" + reader.read(front))
    }

    private var spoken: String { DispatchQueue.main.sync { MainActor.assumeIsolated { request?() ?? "" } } }

    private func confirmed(_ question: String, back app: NSRunningApplication?) -> Bool {
        let answer = DispatchQueue.main.sync { MainActor.assumeIsolated { ask?(question) ?? false } }
        if let app {
            app.activate()
            for _ in 0..<15 where !stillInFront(app) { Thread.sleep(forTimeInterval: 0.1) }
        }
        return answer
    }

    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func yes(_ text: String) -> Reply { Reply(ok: true, text: text) }
    private func no(_ text: String) -> Reply { Reply(ok: false, text: text) }

    private static func tool(_ name: String, _ about: String, _ properties: [String: Any], _ required: [String]) -> [String: Any] {
        ["name": name, "description": about,
         "inputSchema": ["type": "object", "properties": properties, "required": required] as [String: Any]]
    }
}
