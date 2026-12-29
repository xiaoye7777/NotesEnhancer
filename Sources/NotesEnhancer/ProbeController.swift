import AppKit
import SwiftUI
import ApplicationServices

enum Check: String, CaseIterable, Identifiable {
    case focus = "Notes 正文焦点"
    case caret = "插入点屏幕坐标"
    case selection = "选区屏幕坐标"
    case panel = "点击浮窗后保留焦点及选区"
    case format = "原生粗体切换"
    var id: Self { self }
}

final class ProbeState: ObservableObject {
    @Published var status = "正在启动"
    @Published var passed: Set<Check> = []
    @Published var needsVisualCheck = false
    let diagnostics = CommandLine.arguments.contains("--diagnostics")

    private var emitted = Set<String>()

    func report(_ value: String) {
        guard status != value else { return }
        status = value
        log(value)
    }

    func pass(_ check: Check) {
        if passed.insert(check).inserted { log("通过 · " + check.rawValue) }
    }

    // All callers supply fixed status labels. No AX values or event payloads are printed.
    private func log(_ label: String) {
        if diagnostics, emitted.insert(label).inserted { print(label); fflush(stdout) }
    }
}

private struct Guide: View {
    @ObservedObject var state: ProbeState
    let authorize: () -> Void
    let manualPass: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("NotesEnhancer 技术验证").font(.title2.bold())
            Text("请在备忘录中新建一条临时笔记，在第二行输入几个普通字符。")
            Text("1. 单击正文，观察光标附近的位置标记。\n2. 选中几个字符，检查浮窗是否贴近选区。\n3. 点击浮窗切换粗体，再直接输入一个字符，确认输入仍在备忘录。")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(Check.allCases) { check in
                Label(check.rawValue, systemImage: state.passed.contains(check) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(state.passed.contains(check) ? Color.green : Color.primary)
            }
            Text(state.status).font(.callout).foregroundStyle(.secondary)
            if state.needsVisualCheck {
                Button("我已在备忘录看见所选文字的粗体状态切换", action: manualPass)
            }
            Button("请求辅助功能权限", action: authorize)
            Text("结果仅在本次运行中保留。测试按钮会切换所选文字的粗体，可在备忘录中撤销。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width: 410, alignment: .leading)
    }
}

final class ProbeController: NSObject, NSApplicationDelegate {
    private let state = ProbeState()
    private let panel = ProbePanel()
    private var item: NSStatusItem!
    private var timer: Timer?
    private var window: NSWindow?
    private var lastSelection: EditorSelection?
    private var checkingClick = false
    private var enabled = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: "NotesEnhancer")
        item.button?.toolTip = "NotesEnhancer"
        let menu = NSMenu()
        for (title, action) in [("验证步骤与结果…", #selector(openGuide)),
                                ("请求辅助功能权限…", #selector(authorize)),
                                ("暂停验证", #selector(toggle(_:))),
                                ("退出 NotesEnhancer", #selector(quitApp))] {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            row.target = self
        }
        item.menu = menu
        panel.onClick = { [weak self] in self?.testBold() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        frontChanged()
        if CommandLine.arguments.contains("--request-access") { authorize() }
    }

    @objc private func frontChanged() {
        timer?.invalidate()
        timer = nil
        guard enabled, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Notes" else {
            hide()
            if enabled { state.report(AccessFailure.inactive.rawValue) }
            return
        }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.sample() }
    }

    private func hide() {
        lastSelection = nil
        if panel.isVisible { panel.orderOut(nil) }
    }

    private func sample() {
        guard enabled else { return }
        guard AXIsProcessTrusted() else {
            hide()
            state.report("等待辅助功能授权")
            return
        }
        switch NotesAccess.current() {
        case .failure(let error):
            hide()
            state.report(error.rawValue)
        case .success(let current):
            state.pass(.focus)
            let caret = current.range.length == 0
            guard let bounds = current.bounds(), panel.show(at: bounds, caret: caret) else {
                hide()
                state.report(caret ? "插入点未返回可见坐标" : "选区未返回可见坐标")
                return
            }
            lastSelection = current
            state.pass(caret ? .caret : .selection)
            state.report(caret ? "已显示光标标记" : "可点击浮窗测试粗体及焦点")
        }
    }

    private func testBold() {
        guard !checkingClick, enabled, AXIsProcessTrusted(), let saved = lastSelection,
              saved.range.length > 0, saved.matches(try? NotesAccess.current().get()) else { return }
        let before = saved.boldTrait()
        guard NotesAccess.sendBold(to: saved) else { return }
        checkingClick = true
        state.needsVisualCheck = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
            guard let self else { return }
            self.checkingClick = false
            guard self.enabled, !self.panel.isKeyWindow, saved.matches(try? NotesAccess.current().get()) else {
                self.state.report("点击后焦点或选区发生变化，请重试")
                return
            }
            self.state.pass(.panel)
            if let before, let after = saved.boldTrait(), before != after {
                self.state.pass(.format)
            } else if !self.state.passed.contains(.format) {
                self.state.needsVisualCheck = true
                self.state.report("请目视确认粗体变化，在验证窗口登记结果")
            }
        }
    }

    @objc private func openGuide() {
        let view = Guide(state: state, authorize: { [weak self] in self?.authorize() },
                         manualPass: { [weak self] in
            self?.state.pass(.format)
            self?.state.needsVisualCheck = false
            self?.state.report("已登记使用者目视确认")
        })
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "NotesEnhancer · 验证"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func authorize() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        enabled.toggle()
        sender.title = enabled ? "暂停验证" : "继续验证"
        frontChanged()
        if !enabled { state.report("已暂停") }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }
}
