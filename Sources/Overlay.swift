import AppKit

/// The small dark bar near the bottom of the screen that shows your words.
@MainActor
final class Overlay {
    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private var showing = 0

    init() {
        let size = NSSize(width: 560, height: 84)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSView(frame: NSRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        background.layer?.cornerRadius = 16

        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.maximumNumberOfLines = 16
        label.preferredMaxLayoutWidth = size.width - 40
        label.isSelectable = false
        label.cell?.truncatesLastVisibleLine = true
        label.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -20),
            label.centerYAnchor.constraint(equalTo: background.centerYAnchor),
        ])
        panel.contentView = background
    }

    func hide() {
        showing += 1
        panel.orderOut(nil)
    }

    /// Shows the text. With `seconds` set, it hides again after that long.
    func show(_ text: String, for seconds: Double? = nil) {
        showing += 1
        label.stringValue = text
        panel.setContentSize(NSSize(width: 560, height: max(84, label.fittingSize.height + 36)))
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 60))
        }
        panel.orderFrontRegardless()
        guard let seconds else { return }
        let current = showing
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.showing == current else { return }
            self.panel.orderOut(nil)
        }
    }
}
