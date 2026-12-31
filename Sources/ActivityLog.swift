import AppKit

/// What Momo did and when. Kept in one file on this Mac, never sent anywhere.
/// It notes how many characters were typed, not the text itself.
@MainActor
final class ActivityLog {
    struct Entry: Codable {
        let time: Date
        let request: String
        var steps: [String] = []
        var result = ""
    }

    private let path = Bridge.folder + "/activity.json"
    private var entries: [Entry] = []
    private var open = false
    private var window: NSWindow?
    private var textView: NSTextView?

    init() {
        if let data = FileManager.default.contents(atPath: path) {
            entries = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        }
    }

    func begin(_ request: String) {
        entries.append(Entry(time: Date(), request: request))
        open = true
        save()
    }

    /// Steps outside a voice command come from a Claude chat.
    func step(_ tool: String, _ reply: Tools.Reply) {
        if !open {
            if entries.last?.request != "From a Claude chat" || Date().timeIntervalSince(entries.last?.time ?? .distantPast) > 300 {
                entries.append(Entry(time: Date(), request: "From a Claude chat"))
            }
        }
        let first = reply.text.components(separatedBy: "\n").first ?? ""
        let text = tool == "read_screen" && reply.ok ? "Read the screen" : String(first.prefix(160))
        entries[entries.count - 1].steps.append(reply.ok ? text : "Refused or failed: " + text)
        save()
    }

    func end(_ result: String) {
        guard open else { return }
        entries[entries.count - 1].result = result
        open = false
        save()
    }

    private func save() {
        entries = Array(entries.suffix(300))
        if let data = try? JSONEncoder().encode(entries) {
            FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        textView?.string = report()
    }

    private func report() -> String {
        if entries.isEmpty { return "Nothing yet." }
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        return entries.reversed().map { entry in
            var lines = [format.string(from: entry.time) + "   " + entry.request]
            lines += entry.steps.map { "     - " + $0 }
            if !entry.result.isEmpty { lines.append("     Momo: " + entry.result) }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    func show() {
        if window == nil { makeWindow() }
        textView?.string = report()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Momo Activity"
        window.isReleasedWhenClosed = false
        window.center()
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as? NSTextView
        text?.isEditable = false
        text?.font = .systemFont(ofSize: 13)
        text?.textContainerInset = NSSize(width: 12, height: 12)
        let clear = NSButton(title: "Clear All", target: self, action: #selector(clearAll))
        let stack = NSStackView(views: [scroll, clear])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 12)
        window.contentView = stack
        self.window = window
        textView = text
    }

    @objc private func clearAll() {
        entries = []
        open = false
        save()
    }
}
