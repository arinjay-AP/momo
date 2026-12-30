import AppKit
import ApplicationServices

/// Reads the names of buttons, fields and text in the front window. It takes no pictures.
final class ScreenReader {
    struct Item {
        let element: AXUIElement
        let role: String
        let name: String
        let frame: CGRect
    }

    private(set) var items: [Item] = []
    private(set) var pid: pid_t = 0

    private static let listed: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXSearchField", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXSlider", "AXMenuItem", "AXStaticText", "AXHeading",
        "AXDisclosureTriangle", "AXImage",
    ]
    private static let attributes = [
        "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue",
        "AXPosition", "AXSize", "AXChildren", "AXHelp",
    ] as CFArray

    func read(_ app: NSRunningApplication) -> String {
        items = []
        pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 1)
        // Chrome and Electron apps only describe their windows once asked.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if app.bundleIdentifier?.hasPrefix("com.google.Chrome") == true {
            AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        let appName = app.localizedName ?? "Unknown app"
        guard let window = Self.element(root, "AXFocusedWindow") ?? Self.element(root, "AXMainWindow") else {
            return "App: \(appName). No open window."
        }
        let title = Self.string(window, "AXTitle") ?? ""
        let bounds = Self.frame(of: window)
        var lines = ["App: \(appName). Window: \(title)"]
        var stack = [window]
        var seen = 0
        let deadline = Date().addingTimeInterval(1.5)
        var cut = false

        while let element = stack.popLast() {
            seen += 1
            if items.count >= 160 || seen > 4000 || Date() > deadline { cut = true; break }
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &raw) == .success,
                  let values = raw as? [AnyObject], values.count == 10 else { continue }
            let role = values[0] as? String ?? ""
            let area = Self.rect(values[6], values[7])
            if let area, let bounds, area.width > 0, area.height > 0, !area.intersects(bounds) { continue }
            if let children = values[8] as? [AXUIElement] { stack.append(contentsOf: children.reversed()) }
            guard Self.listed.contains(role), let area, area.width > 1, area.height > 1 else { continue }

            let secret = values[1] as? String == "AXSecureTextField"
            let value = secret ? nil : (values[4] as? String ?? (values[4] as? NSNumber)?.stringValue)
            let label = [values[2], values[3], values[5], values[9]].compactMap { $0 as? String }.first { !$0.isEmpty }
            let windowButton = ["AXCloseButton": "close window", "AXMinimizeButton": "minimize window",
                                "AXFullScreenButton": "full screen", "AXZoomButton": "zoom window"][values[1] as? String ?? ""]
            let name = windowButton ?? label ?? (role == "AXStaticText" || role == "AXHeading" ? value ?? "" : "")
            if name.isEmpty, ["AXImage", "AXStaticText", "AXHeading"].contains(role) { continue }
            items.append(Item(element: element, role: secret ? "AXSecureTextField" : role, name: name, frame: area))

            var line = "[\(items.count)] \(secret ? "password field" : role.dropFirst(2).lowercased()) \"\(Self.short(name, 120))\""
            if let value, !value.isEmpty, value != name { line += " value: \"\(Self.short(value, 300))\"" }
            lines.append(line)
        }
        if cut { lines.append("(More is on screen than listed. Scroll or be more specific.)") }
        return lines.joined(separator: "\n")
    }

    /// All the text in the front window, also the parts you have to scroll to.
    func readText(_ app: NSRunningApplication) -> String {
        _ = read(app)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = Self.element(root, "AXFocusedWindow") ?? Self.element(root, "AXMainWindow") else { return "No open window." }
        var parts: [String] = []
        var length = 0
        var stack = [window]
        let deadline = Date().addingTimeInterval(3)
        while let element = stack.popLast(), length < 14_000, Date() < deadline {
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &raw) == .success,
                  let values = raw as? [AnyObject], values.count == 10 else { continue }
            let role = values[0] as? String ?? ""
            if ["AXMenuBar", "AXToolbar", "AXTabGroup"].contains(role) || values[1] as? String == "AXSecureTextField" { continue }
            if ["AXStaticText", "AXTextArea"].contains(role), let text = values[4] as? String ?? values[2] as? String, text != parts.last {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    parts.append(String(clean.prefix(6000)))
                    length += min(clean.count, 6000) + 1
                }
            }
            if let children = values[8] as? [AXUIElement] { stack.append(contentsOf: children.reversed()) }
        }
        let title = Self.string(window, "AXTitle") ?? ""
        return parts.isEmpty ? "No readable text in this window." : "Window: \(title)\n" + parts.joined(separator: "\n")
    }

    /// The kind of field that has the cursor right now.
    static func focusedRole(pid: pid_t) -> String {
        let root = AXUIElementCreateApplication(pid)
        guard let focused = element(root, "AXFocusedUIElement") else { return "" }
        let subrole = string(focused, "AXSubrole") ?? ""
        if ["AXSecureTextField", "AXSearchField"].contains(subrole) { return subrole }
        return string(focused, "AXRole") ?? ""
    }

    /// The name of the box that has the cursor.
    static func focusedName(pid: pid_t) -> String {
        guard let focused = element(AXUIElementCreateApplication(pid), "AXFocusedUIElement") else { return "" }
        return ["AXTitle", "AXDescription", "AXPlaceholderValue"].compactMap { string(focused, $0) }.first { !$0.isEmpty } ?? ""
    }

    /// Where an app's icon is in the Dock, if it is there and visible.
    static func dockIcon(_ name: String) -> CGRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        for list in copy(root, "AXChildren") as? [AXUIElement] ?? [] {
            for icon in copy(list, "AXChildren") as? [AXUIElement] ?? []
            where string(icon, "AXSubrole") == "AXApplicationDockItem" && string(icon, "AXTitle") == name {
                guard let area = frame(of: icon), area.width > 8 else { return nil }
                return CGDisplayBounds(CGMainDisplayID()).insetBy(dx: 2, dy: 2).contains(CGPoint(x: area.midX, y: area.midY)) ? area : nil
            }
        }
        return nil
    }

    /// True if a click at this point would reach this app and not something on top of it.
    static func isReachable(_ point: CGPoint, pid: pid_t) -> Bool {
        var found: AXUIElement?
        var owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success,
              let found, AXUIElementGetPid(found, &owner) == .success else { return false }
        return owner == pid
    }

    static func currentName(_ element: AXUIElement) -> String? {
        for attribute in ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXHelp", "AXValue"] {
            if let text = string(element, attribute), !text.isEmpty { return text }
        }
        return string(element, "AXRole") == nil ? nil : ""
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        rect(copy(element, "AXPosition"), copy(element, "AXSize"))
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        copy(element, attribute) as? String
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func rect(_ position: AnyObject?, _ size: AnyObject?) -> CGRect? {
        guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    private static func short(_ text: String, _ limit: Int) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > limit ? line.prefix(limit) + "..." : line
    }
}
