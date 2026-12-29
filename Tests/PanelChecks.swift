import AppKit

// Exercise AppKit controls using synthetic entries, without opening or inspecting a note.
@main
enum PanelChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let screen = NSScreen.screens.first else { fatalError("需要图形会话") }
        let point = CGRect(x: screen.frame.midX, y: screen.frame.height / 2, width: 0, height: 16)
        let bar = FormatBar()
        precondition(!bar.canBecomeKey && !bar.canBecomeMain && bar.place(near: point, above: true))
        let buttons = bar.contentView!.subviews.compactMap { $0 as? NSButton }
        var fired: [Format] = []
        bar.run = { fired.append($0) }
        for b in buttons { b.performClick(nil) }
        precondition(fired == [.title, .heading, .bold, .italic, .underline, .strike, .bullets, .numbered, .checklist])

        // Render the actual non-key panel in both appearances. Every button must
        // contain opaque, high-contrast ink inside its hit area.
        let surface = bar.contentView!
        for dark in [false, true] {
            bar.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            bar.display()
            let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            let preview = URL(fileURLWithPath: dark ? "build/toolbar-dark.png" : "build/toolbar-light.png")
            try! bitmap.representation(using: .png, properties: [:])!.write(to: preview)
            let scale = CGFloat(bitmap.pixelsWide) / surface.bounds.width
            func luminance(_ color: NSColor) -> CGFloat {
                func linear(_ value: CGFloat) -> CGFloat {
                    value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                    + 0.0722 * linear(color.blueComponent)
            }
            let background = luminance(bitmap.colorAt(x: Int(10 * scale), y: Int(4 * scale))!.usingColorSpace(.sRGB)!)
            precondition(dark ? background < 0.2 : background > 0.7)
            for button in buttons {
                var ink = 0
                for x in Int((button.frame.minX + 4) * scale)..<Int((button.frame.maxX - 4) * scale) {
                    for y in Int(8 * scale)..<Int(30 * scale) {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                              color.alphaComponent > 0.8 else { continue }
                        let glyph = luminance(color)
                        let contrast = (max(glyph, background) + 0.05) / (min(glyph, background) + 0.05)
                        if contrast >= 4.5 { ink += 1 }
                    }
                }
                precondition(ink > 5, "格式按钮缺少高对比度图标: \(button.toolTip ?? "") dark=\(dark) ink=\(ink)")
            }

        }
        print("通过 · 浅色和深色外观中全部九个按钮均有高对比度图标")

        let editorA = AXUIElementCreateApplication(getpid())
        let editorB = AXUIElementCreateSystemWide()
        var pause = TypingPause()
        precondition(!pause.showsCaret(in: editorA, offset: 2, now: 0))
        pause.typed(in: editorA, now: 1)
        pause.typed(in: editorA, now: 1.6)
        precondition(!pause.showsCaret(in: editorA, offset: 3, now: 2))
        precondition(pause.showsCaret(in: editorA, offset: 3, now: 2.5))
        precondition(!pause.showsCaret(in: editorA, offset: 4, now: 3))
        pause.typed(in: editorA, now: 3)
        precondition(!pause.showsCaret(in: editorB, offset: 0, now: 4))
        pause.typed(in: editorA, now: 4)
        pause.reset()
        precondition(!pause.showsCaret(in: editorA, offset: 4, now: 5))
        print("通过 · 打字停顿、连续输入延时、移动光标与切换编辑器")

        let panel = CommandPanel()
        var picked: Command?
        panel.picked = { picked = $0 }
        let entries = Command.builtin
        precondition(!panel.canBecomeKey && !panel.canBecomeMain)
        precondition(panel.present(entries, query: "", at: point))
        precondition(!panel.isKeyWindow && panel.frame.maxY <= screen.frame.maxY - point.maxY - 7)
        let listSurface = panel.contentView!
        let scroll = listSurface.subviews.compactMap { $0 as? NSScrollView }.first!
        let table = scroll.documentView as! NSTableView
        precondition(!scroll.hasVerticalScroller && !scroll.hasHorizontalScroller)
        precondition(!listSurface.subviews.contains { ($0 as? NSTextField)?.isEditable == true })
        for _ in 1..<entries.count { panel.moveSelection(1) }
        precondition(panel.selectedCommand?.action == .help && scroll.contentView.bounds.minY > 0)
        panel.moveSelection(-1)
        precondition(panel.selectedCommand?.id == Format.checklist.id)
        precondition(panel.present(entries, query: "he", at: point))
        precondition(panel.selectedCommand?.menuTitle == "Heading 1")
        panel.moveSelection(1)
        precondition(panel.present(entries, query: "he", at: point))
        precondition(panel.selectedCommand?.menuTitle == "Heading 2")
        let row = table.rect(ofRow: 1)
        let center = table.convert(CGPoint(x: row.midX, y: row.midY), to: nil)
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [], timestamp: 0,
                                       windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        table.mouseDown(with: click)
        precondition(picked?.menuTitle == "Heading 2")
        panel.moveSelection(-1)
        for dark in [false, true] {
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.display()
            listSurface.layoutSubtreeIfNeeded()
            let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! NSTableCellView
            let label = cell.textField!
            let image = listSurface.bitmapImageRepForCachingDisplay(in: listSurface.bounds)!
            listSurface.cacheDisplay(in: listSurface.bounds, to: image)
            let path = dark ? "build/slash-menu-dark.png" : "build/slash-menu-light.png"
            try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            precondition(abs(label.alignmentRect(forFrame: label.frame).midY - cell.bounds.midY) <= 1.5)
        }
        precondition(panel.present(entries, query: "帮助", at: point) && panel.selectedCommand?.action == .help)
        precondition(panel.present(entries, query: "no-match", at: point) && panel.selectedCommand == nil)
        let low = CGRect(x: point.minX, y: screen.frame.maxY - screen.visibleFrame.minY - 24, width: 6, height: 18)
        precondition(panel.present(entries, query: "", at: low))
        precondition(panel.frame.minY >= screen.frame.maxY - low.minY + 7)
        panel.clear()
        precondition(!panel.isVisible)
        print("通过 · 斜杠下方定位、屏幕底部避让、正文查询过滤、居中选中行、无滚动条导航与点击执行")
    }
}
