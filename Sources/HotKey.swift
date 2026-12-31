import CoreGraphics
import Foundation

/// Watches for \ and backspace held together. macOS has no built-in shortcut for two ordinary keys, so
/// key presses pass through here. Each one is compared with those two keys and never saved or sent.
final class HotKey {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    private var tap: CFMachPort?
    private var chord = Chord()

    /// Returns false while Accessibility permission is missing.
    func start() -> Bool {
        if tap != nil { return true }
        let events = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: events,
            callback: { proxy, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue().handle(proxy, type, event)
            }, userInfo: me) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        // Its own thread, so a busy Momo never slows down your typing.
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let same = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if chord.reset() { tell(onRelease) }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return same
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let plain = event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift])
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        switch type == .keyDown ? chord.down(key, plain: plain, isRepeat: isRepeat) : chord.up(key) {
        case .pass: return same
        case .swallow: return nil
        case .start:
            tell(onPress)
            return nil
        case .stop:
            tell(onRelease)
            return nil
        case .typeSlash:
            typeSlash(proxy)
            return nil
        case .typeSlashThenPass:
            typeSlash(proxy)
            return same
        }
    }

    private func typeSlash(_ proxy: CGEventTapProxy) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(Chord.slash), keyDown: down)
            event?.flags = []
            event?.tapPostEvent(proxy)
        }
    }

    /// Presses \ and backspace for real, to check the shortcut. Calls `during` while they are held.
    static func pressForTest(during: @escaping () -> Void) {
        func post(_ key: Int64, _ down: Bool) {
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.1)
        }
        post(Chord.slash, true)
        post(Chord.backspace, true)
        Thread.sleep(forTimeInterval: 0.6)
        during()
        Thread.sleep(forTimeInterval: 0.2)
        post(Chord.backspace, false)
        post(Chord.slash, false)
    }

    private func tell(_ action: (() -> Void)?) {
        DispatchQueue.main.async { action?() }
    }
}
