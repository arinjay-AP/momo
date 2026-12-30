import CoreGraphics
import Foundation

/// Turns "cmd+shift+t" into a key code and modifiers.
enum Keys {
    struct Press: Equatable {
        let name: String
        let code: CGKeyCode
        let flags: CGEventFlags
    }

    private static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36,
        "l": 37, "j": 38, "k": 40, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49,
        "delete": 51, "escape": 53, "home": 115, "pageup": 116, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
    private static let otherNames = [
        "enter": "return", "esc": "escape", "backspace": "delete", "command": "cmd", "control": "ctrl",
        "option": "alt", "opt": "alt", "page_up": "pageup", "page_down": "pagedown",
    ]

    static func parse(_ text: String) -> Press? {
        let parts = text.lowercased().split(separator: "+").map { part -> String in
            let clean = part.trimmingCharacters(in: .whitespaces)
            return otherNames[clean] ?? clean
        }
        guard let last = parts.last, let code = codes[last] else { return nil }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "cmd": flags.insert(.maskCommand)
            case "ctrl": flags.insert(.maskControl)
            case "alt": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            default: return nil
            }
        }
        // One fixed order, so the safety list matches however Claude wrote it.
        let name = [(CGEventFlags.maskCommand, "cmd"), (.maskControl, "ctrl"), (.maskAlternate, "alt"), (.maskShift, "shift")]
            .filter { flags.contains($0.0) }.map { $0.1 } + [last]
        return Press(name: name.joined(separator: "+"), code: code, flags: flags)
    }
}
