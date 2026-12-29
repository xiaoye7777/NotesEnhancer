import AppKit

private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ProbePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let button = FirstClickButton()
    var onClick: (() -> Void)?

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 158, height: 34),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hasShadow = true
        backgroundColor = .clear
        button.title = "测试原生粗体  ⌘B"
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(clicked)
        contentView = button
    }

    @objc private func clicked() { onClick?() }

    func show(at rect: CGRect, caret: Bool) -> Bool {
        ignoresMouseEvents = caret
        button.isEnabled = !caret
        button.title = caret ? "光标定位测试" : "测试原生粗体  ⌘B"
        guard let primary = NSScreen.screens.first else { return false }
        // AX uses a top-left origin on the primary display; AppKit uses bottom-left.
        let target = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY,
                            width: max(1, rect.width), height: rect.height)
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(target) })
        else { return false }
        let area = screen.visibleFrame.insetBy(dx: 4, dy: 4)
        let above = target.maxY + 5
        let y = above + frame.height <= area.maxY ? above : target.minY - frame.height - 5
        let x = min(max(target.midX - frame.width / 2, area.minX), area.maxX - frame.width)
        setFrameOrigin(CGPoint(x: x, y: max(area.minY, min(y, area.maxY - frame.height))))
        if !isVisible { orderFrontRegardless() }
        return true
    }
}
