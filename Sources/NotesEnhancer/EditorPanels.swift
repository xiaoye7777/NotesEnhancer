import AppKit

class EditorPanel: NSPanel {
    override var canBecomeMain: Bool { false }

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        contentView = PanelSurface(frame: CGRect(origin: .zero, size: size))
    }

    func place(near rect: CGRect, above: Bool) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let anchor = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY,
                            width: max(1, rect.width), height: rect.height)
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(anchor) }) else { return false }
        let area = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let upper = anchor.maxY + 5
        let lower = anchor.minY - frame.height - 5
        let useUpper = above ? upper + frame.height <= area.maxY : lower < area.minY
        let x = (above ? anchor.midX - frame.width / 2 : anchor.minX)
        let origin = CGPoint(x: max(area.minX, min(x, area.maxX - frame.width)),
                             y: max(area.minY, min(useUpper ? upper : lower, area.maxY - frame.height)))
        if frame.origin != origin { setFrameOrigin(origin) }
        return true
    }
}

final class PanelSurface: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        NSColor.textBackgroundColor.setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.stroke()
    }
}

private final class ToolbarButton: NSButton {
    private var hoverArea: NSTrackingArea?
    private var hovering = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
        hovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    // Retain native button tracking and accessibility. Draw explicitly because the
    // standard inline cell dims template icons whenever its panel is not key.
    override func draw(_ dirtyRect: NSRect) {
        let pressed = isHighlighted && isEnabled
        if isEnabled && (hovering || pressed) {
            NSColor.controlAccentColor.withAlphaComponent(pressed ? 0.34 : 0.18).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        let ink = isEnabled ? NSColor.labelColor : .disabledControlTextColor
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(.init(paletteColors: [ink]))
        if let icon = image?.withSymbolConfiguration(config) {
            let size = icon.size
            let rect = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                              width: size.width, height: size.height)
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            let text = NSAttributedString(string: title, attributes: [.foregroundColor: ink,
                .font: NSFont.systemFont(ofSize: 13, weight: .bold)])
            let size = text.size()
            text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
        }
    }
}

final class FormatBar: EditorPanel {
    override var canBecomeKey: Bool { false }
    var run: ((Format) -> Void)?
    private let actions: [Format] = [.title, .heading, .bold, .italic, .underline, .strike, .bullets, .numbered, .checklist]

    init() {
        let size = CGSize(width: 316, height: 38)
        super.init(size: size)
        var x = 5
        for (index, format) in actions.enumerated() {
            if format == .bold || format == .bullets {
                let separator = NSBox(frame: CGRect(x: x + 3, y: 10, width: 1, height: 18))
                separator.boxType = .separator
                contentView?.addSubview(separator)
                x += 9
            }
            let b = ToolbarButton(frame: CGRect(x: x, y: 3, width: 32, height: 32))
            x += 32
            b.isBordered = false
            switch format {
            case .title: b.title = "H1"
            case .heading: b.title = "H2"
            default:
                b.image = NSImage(systemSymbolName: format.icon, accessibilityDescription: format.name)
                b.title = String(format.name.prefix(1))
            }
            b.toolTip = format.name
            b.setAccessibilityLabel(format.name)
            b.target = self
            b.action = #selector(click(_:))
            b.tag = index
            contentView?.addSubview(b)
        }
    }
    @objc private func click(_ button: NSButton) { run?(actions[button.tag]) }
}
