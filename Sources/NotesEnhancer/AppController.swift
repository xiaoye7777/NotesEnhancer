import AppKit
import SwiftUI
import ServiceManagement

private struct SlashTrigger {
    let snapshot: EditorSelection
    let query: InlineQuery
}

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let settings = SettingsStore()
    private let toolbar = FormatBar()
    private let palette = CommandPanel()
    private let keys = NotesKeys()
    private var statusItem: NSStatusItem!
    private let status = NSMenuItem()
    private let scheduler = RefreshScheduler()
    private let loginItem = NSMenuItem(title: "登录时启动", action: #selector(toggleLogin), keyEquivalent: "")
    private var toolbarTarget: EditorSelection?
    private var observedEditor: AXUIElement?
    private var typingPause = TypingPause()
    private var slashOrigin: EditorSelection?
    private var slashDeadline: TimeInterval = 0
    private var slashTrigger: SlashTrigger?
    private var enabled = true
    private var settingsWindow: NSWindow?
    private var helpWindow: NSWindow?
    private var keyRetry = Date.distantPast
    private var lastIssue = ""
    private var issueUntil = Date.distantPast
    private let diagnostics = CommandLine.arguments.contains("--diagnostics")
    private var reported = Set<String>()

    private func diagnostic(_ label: String) {
        if diagnostics, reported.insert(label).inserted { print(label); fflush(stdout) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: "NotesEnhancer")
        statusItem.button?.toolTip = "NotesEnhancer"
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(status)
        menu.addItem(.separator())
        for (title, action) in [("帮助与快捷键…", #selector(help)), ("设置…", #selector(preferences)),
                                ("暂停增强", #selector(toggle(_:))), ("辅助功能授权…", #selector(authorize)),
                                ("退出 NotesEnhancer", #selector(quit))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        loginItem.target = self
        menu.insertItem(loginItem, at: menu.numberOfItems - 1)
        statusItem.menu = menu
        toolbar.run = { [weak self] format in
            guard let self, let target = self.toolbarTarget else { return }
            _ = self.execute(.format(format), at: target)
        }
        palette.picked = { [weak self] in self?.choose($0) }
        keys.editorClicked = { [weak self] in
            self?.closePalette()
            self?.clearTypingContext()
            self?.hideBar()
        }
        scheduler.refresh = { [weak self] in self?.update() }
        keys.selectionChanged = { [weak self] in self?.scheduler.schedule(after: 0.04) }
        keys.keyDown = { [weak self] in self?.handleKey($0) ?? false }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(frontChanged), name: name, object: nil)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(suspendEditing), name: name, object: nil)
        }
        diagnostic("正式模式已启动")
        update()
        if !AXIsProcessTrusted() { authorize() }
    }

    @objc private func frontChanged() { update() }
    @objc private func suspendEditing() {
        scheduler.cancel()
        keys.stop()
        clearTypingContext()
        hideBar()
        closePalette()
    }

    func applicationWillTerminate(_ notification: Notification) { suspendEditing() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let service = SMAppService.mainApp
        loginItem.state = service.status == .enabled ? .on : .off
        loginItem.title = service.status == .requiresApproval ? "在系统设置中允许登录时启动…" : "登录时启动"
        update()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法设置登录时启动"
            alert.informativeText = "可在系统设置的「登录项与扩展」中添加或移除 NotesEnhancer。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    private func setStatus(_ text: String) {
        let title = Date() < issueUntil ? lastIssue : text
        guard status.title != title else { return }
        status.title = title
        statusItem.button?.toolTip = "NotesEnhancer · " + title
    }
    private func issue(_ text: String) {
        lastIssue = text
        issueUntil = Date().addingTimeInterval(15)
        status.title = text
        statusItem.button?.toolTip = "NotesEnhancer · " + text
        NSSound.beep()
    }

    private func clearTypingContext() {
        typingPause.reset()
        observedEditor = nil
    }

    private func hideBar() {
        toolbarTarget = nil
        if toolbar.isVisible { toolbar.orderOut(nil) }
    }
    private func closePalette() {
        slashOrigin = nil
        slashTrigger = nil
        if palette.isVisible { palette.clear() }
    }

    private func update() {
        let trusted = AXIsProcessTrusted()
        diagnostic(trusted ? "辅助功能已授权" : "等待辅助功能授权")
        guard enabled, let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.Notes" else {
            suspendEditing()
            setStatus(!enabled ? "增强已暂停" : (trusted ? "等待备忘录" : "需要辅助功能授权"))
            return
        }
        guard trusted else {
            suspendEditing()
            setStatus("需要辅助功能授权")
            scheduler.schedule(after: 2)
            return
        }
        // Input and pointer events do the fast work. A slow foreground check covers
        // changes made by Notes itself, missed events, and permission revocation.
        defer {
            let remaining = typingPause.remaining(at: ProcessInfo.processInfo.systemUptime)
            let idleDelay = keys.pid == nil ? 0.25 : 2.0
            let visibleDelay = slashOrigin != nil || toolbar.isVisible ? 0.5 : idleDelay
            scheduler.schedule(after: remaining ?? visibleDelay)
        }
        if keys.pid != front.processIdentifier, Date() >= keyRetry {
            if keys.start(pid: front.processIdentifier) { diagnostic("已连接 Notes 专属按键通道") }
            else { diagnostic("Notes 专属按键通道不可用"); keyRetry = Date().addingTimeInterval(2) }
        }
        setStatus(keys.pid == nil ? "键盘命令不可用，请检查辅助功能授权" : "备忘录增强已启用")
        if slashOrigin != nil {
            if settings.value.slash { _ = refreshSlash() } else { closePalette() }
            hideBar()
            return
        }
        guard settings.value.toolbar, let current = try? NotesAccess.current().get() else {
            clearTypingContext(); hideBar(); return
        }
        observedEditor = current.editor
        let caret = current.range.length == 0
        if caret {
            guard typingPause.showsCaret(in: current.editor, offset: current.range.location,
                                         now: ProcessInfo.processInfo.systemUptime) else { hideBar(); return }
        } else { typingPause.reset() }
        guard let rect = current.bounds(), toolbar.place(near: rect, above: true) else { hideBar(); return }
        toolbarTarget = current
        if !toolbar.isVisible { toolbar.orderFrontRegardless() }
        diagnostic(caret ? "输入停顿后已显示格式栏" : "已显示正式格式栏")
    }

    private func trackTyping(_ event: CGEvent, characters: String?) {
        typingPause.reset()
        hideBar()
        guard !event.flags.contains(.maskCommand), !event.flags.contains(.maskControl),
              let scalar = characters?.unicodeScalars.first,
              !(0xF700...0xF8FF).contains(scalar.value),
              !CharacterSet.controlCharacters.contains(scalar) || [8, 13, 127].contains(scalar.value)
        else { return }
        // Reuse the editor from the latest AX poll during fast typing. Mouse and
        // application switches invalidate the cache before a new session begins.
        guard let editor = observedEditor ?? (try? NotesAccess.current().get())?.editor else { return }
        observedEditor = editor
        typingPause.typed(in: editor, now: ProcessInfo.processInfo.systemUptime)
        scheduler.schedule(after: TypingPause.delay)
    }

    private func handleKey(_ event: CGEvent) -> Bool {
        guard enabled,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Notes" else { return false }
        if slashOrigin != nil { return handleSlashKey(event) }
        let config = settings.value
        let characters = NSEvent(cgEvent: event)?.characters
        if config.toolbar {
            trackTyping(event, characters: characters)
            if event.flags.contains(.maskShift) || event.flags.contains(.maskCommand) {
                scheduler.schedule(after: 0.04)
            }
        }
        if let bound = config.keys.first(where: { $0.value.matches(event) }),
           let command = config.commands.first(where: { $0.id == bound.key }),
           let target = try? NotesAccess.current().get() {
            // Consume the physical shortcut before delivering its native counterpart.
            DispatchQueue.main.async { [weak self] in _ = self?.execute(command.action, at: target) }
            return true
        }
        guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty,
              let character = characters,
              (config.slash && character == "/") || (config.markdown && character == " "),
              let editor = try? NotesAccess.current().get() else { return false }
        let end = editor.range.location
        if character == "/" {
            clearTypingContext()
            hideBar()
            slashOrigin = editor
            slashDeadline = ProcessInfo.processInfo.systemUptime + 0.35
            scheduler.schedule(after: 0.025)
            return false  // Let Notes insert the literal slash. Escape leaves it intact.
        }
        guard editor.range.length == 0 else { return false }
        let start = max(0, end - 5)
        guard let suffix = editor.text(in: CFRange(location: start, length: end - start)),
              let (marker, format) = Markdown.match(suffix, startsAtDocument: start == 0) else { return false }
        let range = CFRange(location: end - marker.utf16.count, length: marker.utf16.count)
        return apply(.format(format), replacing: marker, in: range, at: editor)
    }

    // Notes owns the input, including backspace, paste, and text from an input method.
    // Only inspect the bounded range from the original slash to the current insertion.
    @discardableResult private func refreshSlash() -> Bool {
        guard let origin = slashOrigin else { return false }
        guard enabled, settings.value.slash, let current = try? NotesAccess.current().get(),
              current.pid == origin.pid, CFEqual(current.editor, origin.editor) else {
            closePalette(); return false
        }
        let start = origin.range.location
        let length = current.range.location - start
        if length == 0, slashTrigger == nil, ProcessInfo.processInfo.systemUptime < slashDeadline {
            scheduler.schedule(after: 0.035)
            return false
        }
        guard current.range.length == 0,
              let query = InlineQuery(start: start, caret: current.range.location, read: current.text(in:)),
              let glyph = current.bounds(for: CFRange(location: start, length: 1))
                        ?? current.bounds(for: CFRange(location: start, length: 0)) else {
            closePalette(); return false
        }
        // If the query wraps, keep its final line visible too, with the left edge at "/".
        let bottom = max(glyph.maxY, current.bounds()?.maxY ?? glyph.maxY)
        let anchor = CGRect(x: glyph.minX, y: glyph.minY, width: glyph.width, height: bottom - glyph.minY)
        if slashTrigger?.query.token == query.token, palette.isVisible {
            guard palette.reposition(at: anchor) else { closePalette(); return false }
        } else if !palette.present(settings.value.commands, query: query.searchText, at: anchor) {
            closePalette(); return false
        }
        if slashTrigger?.query.token != query.token, length > 1 { diagnostic("已按正文输入筛选斜杠命令") }
        slashTrigger = SlashTrigger(snapshot: current, query: query)
        diagnostic("已显示新版斜杠菜单")
        return true
    }

    private func handleSlashKey(_ event: CGEvent) -> Bool {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        // Let navigation or modified Return operate normally in the document.
        if [123, 124, 115, 119, 116, 121, 48].contains(code) {
            closePalette()
            return false
        }
        let menuKey = [53, 125, 126, 36, 76].contains(code)
        if !menuKey { scheduler.schedule(after: 0.025); return false }
        guard event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]).isEmpty,
              refreshSlash() else { closePalette(); return false }
        switch code {
        case 53: closePalette()
        case 125: palette.moveSelection(1)
        case 126: palette.moveSelection(-1)
        default:
            guard let command = palette.selectedCommand else { closePalette(); return false }
            runSlashCommand(command)
        }
        return true
    }

    private func choose(_ command: Command) {
        guard refreshSlash(), command == palette.selectedCommand else { return }
        runSlashCommand(command)
    }

    private func runSlashCommand(_ command: Command) {
        guard let trigger = slashTrigger else { return }
        closePalette()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled else { return }
            _ = self.apply(command.action, replacing: trigger.query.token, in: trigger.query.range, at: trigger.snapshot)
        }
    }

    private func apply(_ action: CommandAction, replacing token: String, in range: CFRange,
                       at target: EditorSelection) -> Bool {
        guard target.matches(try? NotesAccess.current().get()), target.text(in: range) == token else { return false }
        var operation: NotesFormatting.Operation?
        if case .format(let format) = action {
            operation = NotesFormatting.resolve(format, pid: target.pid)
            guard operation != nil else { issue("当前 Notes 菜单未提供该格式"); return false }
        }
        guard let selected = target.select(range) else { return false }
        if case .insert(let text) = action {
            if selected.replacingSelection(with: text) { return true }
        } else if selected.replacingSelection(with: "") {
            let insertion = EditorSelection(pid: target.pid, editor: target.editor,
                                            range: CFRange(location: range.location, length: 0))
            finish(action, operation: operation, at: insertion, attempts: 6)
            return true
        }
        _ = selected.select(target.range)
        issue("Notes 未接受替换操作")
        return false
    }

    private func finish(_ action: CommandAction, operation: NotesFormatting.Operation?,
                        at insertion: EditorSelection, attempts: Int) {
        guard enabled, NSWorkspace.shared.frontmostApplication?.processIdentifier == insertion.pid else { return }
        if insertion.matches(try? NotesAccess.current().get()) {
            if let operation {
                if !NotesFormatting.perform(operation, pid: insertion.pid) { issue("Notes 未接受格式命令") }
            } else if case .help = action { help() }
        } else if attempts > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { [weak self] in
                self?.finish(action, operation: operation, at: insertion, attempts: attempts - 1)
            }
        } else { issue("编辑位置已改变，格式命令已取消") }
    }

    @discardableResult private func execute(_ action: CommandAction, at target: EditorSelection) -> Bool {
        guard enabled, target.matches(try? NotesAccess.current().get()) else { return false }
        switch action {
        case .format(let format):
            guard let op = NotesFormatting.resolve(format, pid: target.pid),
                  target.matches(try? NotesAccess.current().get()),
                  NotesFormatting.perform(op, pid: target.pid) else {
                issue("该格式在当前备忘录中不可用"); return false
            }
        case .insert(let text):
            guard target.replacingSelection(with: text) else { issue("Notes 未接受模板"); return false }
        case .help: help()
        }
        return true
    }

    private func present<V: View>(_ view: V, title: String) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.isRestorable = false
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow else { return }
        if closed === settingsWindow { settingsWindow = nil }
        if closed === helpWindow { helpWindow = nil }
    }

    @objc private func preferences() {
        if let window = settingsWindow, window.isVisible {
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        } else { settingsWindow = present(PreferencesView(store: settings), title: "NotesEnhancer 设置") }
    }
    @objc private func help() {
        if let window = helpWindow, window.isVisible {
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        } else { helpWindow = present(HelpView(store: settings), title: "NotesEnhancer 帮助") }
    }
    @objc private func toggle(_ sender: NSMenuItem) {
        enabled.toggle()
        sender.title = enabled ? "暂停增强" : "继续增强"
        update()
    }
    @objc private func authorize() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
