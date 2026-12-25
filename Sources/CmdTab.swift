import AppKit
import Synchronization

/// Catches ⌘Tab before the Dock sees it. Runs on a thread of its own: if the main thread hangs, typing still works.
/// When the app quits, Apple's ⌘Tab is back at once. During secure input (password fields) nothing arrives here.
nonisolated enum CmdTab {
    enum Key: Sendable { case tab(back: Bool, repeated: Bool), left, right, cancel, close, release }
    private struct State { var open = false; var down: Set<Int64> = [] }   // down: swallowed keys, their release is swallowed too
    private static let state = Mutex(State())
    nonisolated(unsafe) private static var port: CFMachPort?

    static func start() -> Bool {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                 callback: { _, type, e, _ in CmdTab.swallow(type, e) ? nil : Unmanaged.passUnretained(e) }, userInfo: nil)
        guard port != nil else { return false }
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "cmd-tab"; thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    /// The bar is closed (click, error): let keys through again.
    static func close() { state.withLock { $0.open = false } }

    private static func swallow(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            close(); send(.cancel)
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        let code = e.getIntegerValueField(.keyboardEventKeycode), repeated = e.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let (drop, key) = state.withLock { decide(&$0, type, code, e.flags, repeated) }
        if let key { send(key) }
        return drop
    }

    private static func decide(_ s: inout State, _ type: CGEventType, _ code: Int64, _ flags: CGEventFlags, _ repeated: Bool) -> (Bool, Key?) {
        let cmd = flags.contains(.maskCommand)
        if type == .keyUp { return (s.down.remove(code) != nil, nil) }
        if s.open, !cmd { s.open = false; return (false, .release) }
        guard type == .keyDown else { return (false, nil) }
        let tab = code == 48 && cmd && flags.isDisjoint(with: [.maskControl, .maskAlternate])
        guard s.open || tab else { s.down.remove(code); return (false, nil) }
        s.down.insert(code)   // while open, swallow other keys too, otherwise ⌘Q quits the app behind the bar
        if tab { s.open = true; return (true, .tab(back: flags.contains(.maskShift), repeated: repeated)) }
        switch code {
        case 123: return (true, .left)
        case 124: return (true, .right)
        case 53: s.open = false; return (true, .cancel)
        case 13: return (true, repeated ? nil : .close)   // W
        default: return (true, nil)
        }
    }

    private static func send(_ k: Key) {
        DispatchQueue.main.async { MainActor.assumeIsolated { Switcher.shared.handle(k) } }
    }
}
