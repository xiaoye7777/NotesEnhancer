import AppKit

@main
enum CommandChecks {
    static func main() throws {
        let refresh = RefreshScheduler()
        var updates = 0
        refresh.refresh = { updates += 1 }
        for _ in 0..<10000 { refresh.schedule(after: 2) }
        refresh.schedule(after: 0.01)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        precondition(updates == 1)
        refresh.schedule(after: 0.01)
        refresh.cancel()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        precondition(updates == 1)
        print("通过 · 刷新请求合并、提前触发和取消")
        for (marker, format) in Markdown.rules {
            precondition(Markdown.match(marker, startsAtDocument: true)?.1 == format)
            precondition(Markdown.match("文\n" + marker, startsAtDocument: false)?.1 == format)
            precondition(Markdown.match(marker, startsAtDocument: false) == nil)
            precondition(Markdown.match("文" + marker, startsAtDocument: true) == nil)
        }
        precondition(Markdown.match("👩‍💻\r\n##", startsAtDocument: false)?.1 == .heading)
        precondition(Command.search(Command.builtin, query: "HELP").first?.action == .help)
        precondition(Command.search(Command.builtin, query: "下划").first?.action == .format(.underline))
        let prefix = "前文 📝 "
        let suffix = " 后文"
        for text in ["/", "/h", "/he", "/h", "/帮助", "/🧑‍💻"] {
            let document = (prefix + text + suffix) as NSString
            let start = prefix.utf16.count
            let query = InlineQuery(start: start, caret: start + text.utf16.count) {
                document.substring(with: NSRange(location: $0.location, length: $0.length))
            }!
            let edit = NSRange(location: query.range.location, length: query.range.length)
            precondition(document.replacingCharacters(in: edit, with: "") == prefix + suffix)
            precondition(query.searchText == String(text.dropFirst()))
        }
        for text in ["", "he", "/he\n", "/he\rnext"] {
            precondition(InlineQuery(start: 0, caret: text.utf16.count, read: { _ in text }) == nil)
        }
        let headings = Command.search(Command.builtin, query: "he").prefix(3)
        precondition(headings.map(\.menuTitle) == ["Heading 1", "Heading 2", "Heading 3"])
        precondition(Command.search(Command.builtin, query: "heading 2").first?.action == .format(.heading))
        print("通过 · 正文内联筛选、退格、换行取消、UTF-16 替换边界、英文标题排序")
        var config = Preferences()
        var item = CustomCommand()
        item.name = "会议摘要"
        item.keywords = "meeting 日程"
        item.text = "会议\n• 议题 📝"
        config.custom.append(item)
        precondition(Command.search(config.commands, query: "摘要 meeting").first?.action == .insert(item.text))
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: 0, windowNumber: 0, context: nil, characters: "B", charactersIgnoringModifiers: "B",
            isARepeat: false, keyCode: 11)!
        let chord = KeyChord(event: shortcut)!
        precondition(chord.matches(shortcut.cgEvent!))
        config.keys[item.id] = chord
        precondition(config.validationError() == nil)
        let saved = try JSONEncoder().encode(config)
        let restored = try JSONDecoder().decode(Preferences.self, from: saved)
        precondition(restored == config)
        config.keys["bold"] = chord
        precondition(config.validationError() != nil)
        print("通过 · 全部 Markdown 规则、段落边界、中英文搜索、模板、快捷键匹配与冲突、配置往返")
    }
}
