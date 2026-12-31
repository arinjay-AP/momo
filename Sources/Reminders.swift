import Foundation

/// Timers and reminders. They only go off while Momo is running. Ones missed during sleep go off on waking.
final class Reminders {
    struct Item: Codable, Equatable {
        let time: Date
        let message: String
    }

    /// Called on the main thread.
    var onDue: ((Item) -> Void)?
    private let path = Bridge.folder + "/reminders.json"
    private let lock = NSLock()
    private var items: [Item] = []
    private var timer: Timer?

    func start() {
        if let data = FileManager.default.contents(atPath: path) { items = (try? JSONDecoder().decode([Item].self, from: data)) ?? [] }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        let due = change { items in
            let due = items.filter { $0.time <= Date() }
            items.removeAll { $0.time <= Date() }
            return due
        } save: { !$0.isEmpty }
        due.forEach { onDue?($0) }
    }

    func add(_ message: String, seconds: Int?, at text: String?) -> String {
        guard let time = Self.time(seconds: seconds, at: text, now: Date()) else {
            return "Give either seconds from now, or a future time as YYYY-MM-DD HH:MM."
        }
        let message = String(message.prefix(200))
        let count = change { items in
            if items.count < 50 { items = (items + [Item(time: time, message: message)]).sorted { $0.time < $1.time } }
            return items.count
        } save: { _ in true }
        return count >= 50 ? "Too many reminders. Cancel some first." : "Set for \(Self.describe(time))."
    }

    func list() -> String {
        let all = change { $0 } save: { _ in false }
        if all.isEmpty { return "No timers or reminders are set." }
        return all.enumerated().map { "[\($0 + 1)] \(Self.describe($1.time)): \($1.message)" }.joined(separator: "\n")
    }

    func cancel(_ number: Int) -> String {
        let gone = change { items -> Item? in
            items.indices.contains(number - 1) ? items.remove(at: number - 1) : nil
        } save: { $0 != nil }
        return gone.map { "Cancelled: \($0.message)" } ?? "There is no reminder with that number."
    }

    private func change<Value>(_ work: (inout [Item]) -> Value, save: (Value) -> Bool) -> Value {
        lock.lock()
        defer { lock.unlock() }
        let value = work(&items)
        if save(value), let data = try? JSONEncoder().encode(items) {
            FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        return value
    }

    static func time(seconds: Int?, at text: String?, now: Date) -> Date? {
        if let seconds { return (1...31_536_000).contains(seconds) ? now.addingTimeInterval(Double(seconds)) : nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        guard let text, let time = format.date(from: text), time > now else { return nil }
        return time
    }

    static func describe(_ time: Date) -> String {
        let format = DateFormatter()
        format.dateFormat = Calendar.current.isDateInToday(time) ? "h:mm a" : "EEEE d MMMM, h:mm a"
        return format.string(from: time)
    }
}
