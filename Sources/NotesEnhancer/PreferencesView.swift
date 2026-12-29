import SwiftUI
import AppKit

private final class RecorderButton: NSButton {
    var recorded: ((KeyChord) -> Void)?
    var recording = false
    var display = "录制快捷键"
    override var acceptsFirstResponder: Bool { true }

    @objc func arm() {
        window?.makeFirstResponder(self)
        recording = true
        title = "按下组合键 · Esc 取消"
    }
    override func resignFirstResponder() -> Bool {
        recording = false
        title = display
        return super.resignFirstResponder()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, window?.isKeyWindow == true else { return super.performKeyEquivalent(with: event) }
        return consume(event)
    }
    override func keyDown(with event: NSEvent) {
        if !recording || !consume(event) { super.keyDown(with: event) }
    }
    private func consume(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { window?.makeFirstResponder(nil); return true }
        guard let chord = KeyChord(event: event) else {
            title = "请搭配 ⌘、⌃ 或 ⌥"
            return true
        }
        recorded?(chord)
        window?.makeFirstResponder(nil)
        return true
    }
}

private struct KeyRecorder: NSViewRepresentable {
    let value: KeyChord?
    let record: (KeyChord) -> Void
    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.bezelStyle = .rounded
        button.target = button
        button.action = #selector(RecorderButton.arm)
        return button
    }
    func updateNSView(_ button: RecorderButton, context: Context) {
        button.recorded = record
        button.display = value?.label ?? "录制快捷键"
        if !button.recording { button.title = button.display }
    }
}

struct PreferencesView: View {
    let store: SettingsStore
    @State private var draft: Preferences
    @State private var selected: String? = Format.bold.id
    @State private var message = ""
    init(store: SettingsStore) {
        self.store = store
        _draft = State(initialValue: store.value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                Toggle("格式工具栏", isOn: $draft.toolbar)
                Toggle("/ 命令菜单", isOn: $draft.slash)
                Toggle("Markdown", isOn: $draft.markdown)
            }.toggleStyle(.checkbox)
            Divider()
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    List(selection: $selected) {
                        Section("内置命令") {
                            ForEach(Command.builtin) { command in Text(command.name).tag(command.id) }
                        }
                        Section("我的命令") {
                            ForEach(draft.custom) { item in Text(item.name).tag(item.id) }
                        }
                    }.frame(width: 175)
                    HStack {
                        Button("添加模板") { add(.template) }
                        Button("添加命令") { add(.format) }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    if let id = selected, let command = draft.commands.first(where: { $0.id == id }) {
                        if let index = draft.custom.firstIndex(where: { $0.id == id }) {
                            TextField("命令名称", text: $draft.custom[index].name)
                            TextField("搜索关键词", text: $draft.custom[index].keywords)
                            if draft.custom[index].kind == .template {
                                Text("插入的模板文字").font(.headline)
                                TextEditor(text: $draft.custom[index].text)
                                    .font(.body)
                                    .frame(minHeight: 90, maxHeight: 148)
                                    .border(Color.secondary.opacity(0.3))
                            } else {
                                Picker("执行格式", selection: $draft.custom[index].format) {
                                    ForEach(Format.allCases) { Text($0.name).tag($0) }
                                }
                            }
                        } else { Text(command.name).font(.headline) }
                        Text("在备忘录正文中使用的快捷键").font(.callout)
                        HStack {
                            KeyRecorder(value: draft.keys[id]) { draft.keys[id] = $0 }
                                .frame(width: 180, height: 28)
                            Button("清除") { draft.keys.removeValue(forKey: id) }
                        }
                        if draft.custom.contains(where: { $0.id == id }) {
                            Button("移除这条命令", role: .destructive) {
                                selected = Format.bold.id
                                draft.keys.removeValue(forKey: id)
                                draft.custom.removeAll { $0.id == id }
                            }
                        }
                    }
                    Spacer()
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Text(message).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("保存设置") {
                    if let issue = draft.validationError() { message = issue; return }
                    do { try store.save(draft); message = "已保存" }
                    catch { message = "无法保存设置" }
                }.keyboardShortcut("s")
            }
        }.padding(18).frame(width: 595, height: 435)
    }

    private func add(_ kind: CustomCommand.Kind) {
        var entry = CustomCommand()
        entry.kind = kind
        entry.name = kind == .template ? "新模板" : "新快捷命令"
        draft.custom.append(entry)
        selected = entry.id
        message = ""
    }
}

struct HelpView: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("NotesEnhancer 使用指南").font(.title2.bold())
                Text("在备忘录正文中编辑时生效。菜单栏的铅笔图标提供设置、暂停和辅助功能授权入口。")
                GroupBox("选区与命令菜单") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("选中文字时，格式栏立即出现。打字停顿约 0.8 秒，格式栏也会在光标旁出现。继续输入时自动收起。光标处点击粗体等按钮可设置接下来输入的文字样式。")
                        Text("在备忘录正文输入 /he 等关键词，下方会显示匹配的英文命令，也支持中文搜索。用 ↑ ↓ 选择，回车或点击执行；按 Esc 保留整段输入。")
                        Text("输入 / 后搜索“帮助”可再次打开本指南。")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                GroupBox("Markdown 段首标记") {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        ForEach(Markdown.rules, id: \.0) { marker, action in
                            GridRow { Text(marker + " 空格").monospaced(); Text(action.name) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                Text("在设置中添加文本模板或给原生格式起一个快捷命令名称，可填写搜索关键词。选中任一命令即可录制快捷键，保存后生效。自定义快捷键优先处理。")
                Text("当前命令与自定义快捷键").font(.headline)
                ForEach(store.value.commands) { command in
                    HStack { Text(command.name); Spacer(); Text(store.value.keys[command.id]?.label ?? "—").foregroundStyle(.secondary) }
                }
                Text("仅保存你在设置中编写的配置。编辑增强只需辅助功能权限，全部处理在本机完成。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 465, height: 490)
    }
}
