import Foundation

/// The rules Claude cannot talk its way around. They run here, after Claude has decided.
enum Safety {
    /// Momo never reads or touches these apps.
    private static let privateApps: Set<String> = [
        "passwords", "keychain access", "1password", "bitwarden", "keepassxc", "dashlane", "lastpass",
        "proton pass", "securityagent", "loginwindow",
    ]
    /// Security settings and permission windows are yours alone. Momo can open System Settings
    /// for you, but it never reads, clicks, types or presses keys there, even if you say yes.
    private static let settingsApps: Set<String> = [
        "system settings", "system preferences", "usernotificationcenter", "universalaccessauthwarn",
        "coreservicesuiagent", "directory utility", "profiles", "wireless diagnostics",
    ]
    /// Typing here would run code, so Momo never types in them.
    private static let terminals: Set<String> = ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "script editor"]

    private static let riskyWords: Set<String> = [
        "send", "delete", "remove", "erase", "trash", "discard", "pay", "buy", "purchase", "order", "checkout",
        "transfer", "subscribe", "unsubscribe", "post", "publish", "share", "submit", "confirm", "install",
        "uninstall", "reset", "logout", "signout", "unlock", "allow", "authorize", "approve", "accept", "agree",
        "block", "call", "reply", "forward",
        // These change who can see something, or can't easily be undone.
        "public", "visibility", "archive", "merge", "deploy", "release", "deactivate", "disable", "revoke", "leave",
        "invite", "grant", "donate", "withdraw", "deposit", "upgrade", "downgrade",
    ]
    private static let riskyPhrases = ["i have read", "i understand", "make this repository", "sign out", "log out", "place order", "empty trash", "turn off", "shut down", "restart", "don't save"]

    private static let safeKeys: Set<String> = [
        "escape", "tab", "shift+tab", "up", "down", "left", "right", "space", "pageup", "pagedown", "home", "end",
        "delete", "cmd+a", "cmd+b", "cmd+c", "cmd+f", "cmd+g", "cmd+i", "cmd+l", "cmd+n", "cmd+o", "cmd+q", "cmd+w", "cmd+m", "cmd+h", "cmd+shift+n", "cmd+r", "cmd+s", "cmd+t",
        "cmd+u", "cmd+v", "cmd+x", "cmd+z", "cmd+shift+z", "cmd+up", "cmd+down", "cmd+left", "cmd+right",
        "cmd+=", "cmd+-", "cmd+0", "ctrl+tab", "ctrl+shift+tab", "cmd+shift+t", "cmd+[", "cmd+]",
    ]

    static func isPrivate(app: String) -> Bool { privateApps.contains(app.lowercased()) }
    static func isSettings(app: String) -> Bool { settingsApps.contains(app.lowercased()) }
    static func isTerminal(app: String) -> Bool { terminals.contains(app.lowercased()) }

    static func clickNeedsYes(name: String, app: String) -> Bool {
        let lower = name.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return name.isEmpty
            || !riskyWords.isDisjoint(with: AppMatcher.words(in: lower))
            || riskyPhrases.contains { lower.contains($0) }
    }

    /// Return can send a message or a form here, so it only goes ahead if you asked for that.
    private static let senders: Set<String> = [
        "whatsapp", "messages", "slack", "discord", "telegram", "mail", "microsoft outlook", "microsoft teams",
        "messenger", "instagram", "signal", "zoom.us", "facetime",
        "google chrome", "safari", "firefox", "arc", "brave browser", "microsoft edge", "opera", "chatgpt atlas", "comet",
    ]
    private static let goWords: Set<String> = [
        "send", "sent", "message", "text", "reply", "tell", "submit", "enter", "return", "search", "find", "google", "look", "play",
    ]

    /// `request` is what you said. `field` is the name of the box that has the cursor.
    static func keyNeedsYes(_ key: String, app: String, role: String, field: String, request: String) -> Bool {
        if key == "return" { return newLineNeedsYes(app: app, role: role, field: field, request: request) }
        return !safeKeys.contains(key)
    }

    static func newLineNeedsYes(app: String, role: String, field: String, request: String) -> Bool {
        guard senders.contains(app.lowercased()), role != "AXSearchField" else { return false }
        let name = field.lowercased()
        if name.contains("address") && name.contains("search") || name.hasPrefix("search") { return false }
        return goWords.isDisjoint(with: AppMatcher.words(in: request))
    }

    /// A very long address could be carrying your data out to a website.
    static func urlNeedsYes(_ url: URL) -> Bool { url.absoluteString.count > 300 }

    static func allowedURL(_ text: String) -> URL? {
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil, url.user == nil else { return nil }
        return url
    }
}
