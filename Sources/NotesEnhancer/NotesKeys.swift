import AppKit

// A process-specific tap is installed only while Notes is frontmost.
final class NotesKeys {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var pid: pid_t?
    var keyDown: ((CGEvent) -> Bool)?
    var editorClicked: (() -> Void)?
    var selectionChanged: (() -> Void)?
    private var swallowed = Set<Int64>()

    func start(pid: pid_t) -> Bool {
        if self.pid == pid, port != nil { return true }
        stop()
        let events: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .leftMouseUp, .scrollWheel]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, ref in
                guard let ref else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<NotesKeys>.fromOpaque(ref).takeUnretainedValue()
                return owner.receive(type, event) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.port = port
        self.pid = pid
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            swallowed.removeAll()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != NativeInput.marker else { return false }
        if type == .leftMouseDown || type == .rightMouseDown { editorClicked?(); return false }
        if type == .leftMouseUp || type == .scrollWheel {
            selectionChanged?()
            return false
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp { return swallowed.remove(code) != nil }
        guard type == .keyDown else { return false }
        if swallowed.contains(code), event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
        swallowed.remove(code)
        if keyDown?(event) == true { swallowed.insert(code); return true }
        return false
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        pid = nil
        swallowed.removeAll()
    }
}
