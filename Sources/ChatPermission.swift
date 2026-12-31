import Foundation

/// Your yes for controlling this Mac from a Claude chat. It lasts an hour and is kept only in memory,
/// so no file can be changed to turn it on. Quitting Momo turns it off.
final class ChatPermission: @unchecked Sendable {
    private let ask: @MainActor (String) -> Bool
    private let lock = NSLock()
    private var allowedUntil = Date.distantPast
    private var refusedUntil = Date.distantPast

    init(ask: @escaping @MainActor (String) -> Bool) { self.ask = ask }

    var isOn: Bool { allowedUntil > Date() }

    func set(_ on: Bool) {
        allowedUntil = on ? Date().addingTimeInterval(3600) : .distantPast
        refusedUntil = .distantPast
    }

    /// Called away from the main thread. Shows one question at a time, and after a No stays quiet for 10 minutes.
    func isAllowed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isOn { return true }
        if refusedUntil > Date() { return false }
        let yes = DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                ask("A Claude chat wants to control this Mac through Momo.\n\nSay yes only if you just asked Claude to do something here. It lasts 1 hour. You can turn it off in Momo's menu.")
            }
        }
        if yes { set(true) } else { refusedUntil = Date().addingTimeInterval(600) }
        return yes
    }
}
