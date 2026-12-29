import AppKit
import ApplicationServices

extension EditorSelection {
    func text(in range: CFRange) -> String? {
        guard range.location >= 0, range.length >= 0 else { return nil }
        if range.length == 0 { return "" }
        var query = range
        guard let parameter = AXValueCreate(.cfRange, &query) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(editor, kAXStringForRangeParameterizedAttribute as CFString,
            parameter, &value) == .success else { return nil }
        return value as? String
    }

    func select(_ target: CFRange) -> EditorSelection? {
        guard matches(try? NotesAccess.current().get()) else { return nil }
        var r = target
        guard let value = AXValueCreate(.cfRange, &r),
              AXUIElementSetAttributeValue(editor, kAXSelectedTextRangeAttribute as CFString, value) == .success
        else { return nil }
        let expected = EditorSelection(pid: pid, editor: editor, range: r)
        return expected.matches(try? NotesAccess.current().get()) ? expected : nil
    }

    func replacingSelection(with text: String) -> Bool {
        guard matches(try? NotesAccess.current().get()) else { return false }
        if AXUIElementSetAttributeValue(editor, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
            return true
        }
        // Notes versions that expose a selectable but non-writable AXSelectedText accept
        // targeted Unicode keyboard events. No clipboard or global paste operation is used.
        guard matches(try? NotesAccess.current().get()) else { return false }
        if text.isEmpty { return range.length == 0 || NativeInput.key(51, flags: [], pid: pid) }
        return NativeInput.insert(text, into: self)
    }
}

enum NativeInput {
    static let marker: Int64 = 0x4E456E68

    @discardableResult static func key(_ code: CGKeyCode, flags: CGEventFlags, pid: pid_t) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.postToPid(pid)
        }
        return true
    }

    static func insert(_ text: String, into selection: EditorSelection) -> Bool {
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        var buffer: [UniChar] = []
        func send() -> Bool {
            guard !buffer.isEmpty,
                  let current = try? NotesAccess.current().get(), current.pid == selection.pid,
                  CFEqual(current.editor, selection.editor),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer)
            for event in [down, up] {
                event.flags = []
                event.setIntegerValueField(.eventSourceUserData, value: marker)
                event.postToPid(selection.pid)
            }
            buffer.removeAll(keepingCapacity: true)
            return true
        }
        for scalar in text.unicodeScalars {
            let units = String(scalar).utf16
            if buffer.count + units.count > 20, !send() { return false }
            buffer.append(contentsOf: units)
        }
        return buffer.isEmpty || send()
    }
}

enum NotesFormatting {
    enum Operation { case key(CGKeyCode, CGEventFlags), menu(AXUIElement) }

    static func resolve(_ format: Format, pid: pid_t) -> Operation? {
        if let (code, flags) = format.nativeKey { return .key(code, flags) }
        let app = AXUIElementCreateApplication(pid)
        guard let raw = NotesAccess.attribute(app, kAXMenuBarAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let sections = children(raw as! AXUIElement)
        let formatMenuNames = ["Format", "格式", "格式設定", "Formatieren", "Formato", "書式"]
        guard let formatMenu = sections.first(where: { formatMenuNames.contains(title($0)) }) else { return nil }
        let names = ["Strikethrough", "Strike Through", "删除线", "刪除線", "Durchgestrichen", "Tachado", "取り消し線"]
        func find(in node: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth < 7 else { return nil }
            if names.contains(title(node)), (NotesAccess.attribute(node, kAXEnabledAttribute) as? Bool) != false { return node }
            for child in children(node) {
                if let found = find(in: child, depth: depth + 1) { return found }
            }
            return nil
        }
        return find(in: formatMenu, depth: 0).map(Operation.menu)
    }

    private static func children(_ node: AXUIElement) -> [AXUIElement] {
        NotesAccess.attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    private static func title(_ node: AXUIElement) -> String {
        NotesAccess.attribute(node, kAXTitleAttribute) as? String ?? ""
    }

    static func perform(_ op: Operation, pid: pid_t) -> Bool {
        guard let current = try? NotesAccess.current().get(), current.pid == pid else { return false }
        switch op {
        case let .key(code, flags): return NativeInput.key(code, flags: flags, pid: pid)
        case let .menu(item): return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        }
    }
}
