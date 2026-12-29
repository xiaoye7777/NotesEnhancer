import Foundation
import ApplicationServices

// All state is transient. Only the current editor, a deadline, and the displayed
// insertion offset are needed to avoid reopening a toolbar after cursor navigation.
struct TypingPause {
    static let delay: TimeInterval = 0.8
    private var editor: AXUIElement?
    private var deadline: TimeInterval = 0
    private var displayedOffset: Int?

    mutating func typed(in editor: AXUIElement, now: TimeInterval) {
        self.editor = editor
        deadline = now + Self.delay
        displayedOffset = nil
    }

    mutating func showsCaret(in current: AXUIElement, offset: Int, now: TimeInterval) -> Bool {
        guard let editor else { return false }
        guard CFEqual(editor, current), displayedOffset == nil || displayedOffset == offset else {
            reset()
            return false
        }
        guard now >= deadline else { return false }
        displayedOffset = offset
        return true
    }

    func remaining(at time: TimeInterval) -> TimeInterval? {
        guard editor != nil, displayedOffset == nil, deadline > time else { return nil }
        return deadline - time
    }

    mutating func reset() { self = TypingPause() }
}
