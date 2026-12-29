import AppKit
import ApplicationServices

enum AccessFailure: String, Error {
    case inactive = "等待备忘录成为前台应用"
    case focus = "等待备忘录正文获得焦点"
    case range = "正文未提供可用的选区范围"
}

struct EditorSelection {
    let pid: pid_t
    let editor: AXUIElement
    let range: CFRange

    func matches(_ other: EditorSelection?) -> Bool {
        guard let other else { return false }
        return pid == other.pid && CFEqual(editor, other.editor)
            && range.location == other.range.location && range.length == other.range.length
    }

    func bounds(for requested: CFRange? = nil) -> CGRect? {
        var r = requested ?? range
        guard let parameter = AXValueCreate(.cfRange, &r) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(editor,
            kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &raw) == .success,
            let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(raw as! AXValue, .cgRect, &rect),
              rect.height > 0, rect.width >= 0,
              [rect.minX, rect.maxX, rect.minY, rect.maxY].allSatisfy(\.isFinite)
        else { return nil }
        return rect
    }

    // Query one character only after a deliberate format-test click. Retain only the trait.
    func boldTrait() -> Bool? {
        guard range.length > 0 else { return nil }
        var character = CFRange(location: range.location, length: 1)
        guard let parameter = AXValueCreate(.cfRange, &character) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(editor,
            kAXAttributedStringForRangeParameterizedAttribute as CFString, parameter, &raw) == .success,
            let attributed = raw as? NSAttributedString, attributed.length > 0,
            let font = attributed.attribute(NSAttributedString.Key(kAXFontTextAttribute.takeUnretainedValue() as String),
                                            at: 0, effectiveRange: nil) as? [String: Any],
            let name = font[kAXFontNameKey.takeUnretainedValue() as String] as? String,
            let resolved = NSFont(name: name, size: 12) else { return nil }
        return NSFontManager.shared.traits(of: resolved).contains(.boldFontMask)
    }
}

enum NotesAccess {
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success
        else { return nil }
        return result
    }

    static func current() -> Result<EditorSelection, AccessFailure> {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.Notes" else { return .failure(.inactive) }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let raw = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .failure(.focus) }
        let editor = raw as! AXUIElement
        guard attribute(editor, kAXRoleAttribute) as? String == kAXTextAreaRole,
              (attribute(editor, kAXEnabledAttribute) as? Bool) != false
        else { return .failure(.focus) }
        guard let value = attribute(editor, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return .failure(.range) }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0 else { return .failure(.range) }
        return .success(EditorSelection(pid: front.processIdentifier, editor: editor, range: range))
    }

    static func sendBold(to selection: EditorSelection) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 11, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 11, keyDown: false),
              selection.matches(try? current().get()) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(selection.pid)
        up.postToPid(selection.pid)
        return true
    }
}
