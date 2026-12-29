import AppKit

enum Format: String, CaseIterable, Codable, Identifiable {
    case title, heading, subheading, body, bold, italic, underline, strike, bullets, numbered, checklist
    var id: String { rawValue }

    var name: String {
        switch self {
        case .title: return "标题"
        case .heading: return "小标题"
        case .subheading: return "次级标题"
        case .body: return "正文"
        case .bold: return "加粗"
        case .italic: return "斜体"
        case .underline: return "下划线"
        case .strike: return "删除线"
        case .bullets: return "项目符号列表"
        case .numbered: return "编号列表"
        case .checklist: return "核对清单"
        }
    }

    var menuTitle: String {
        switch self {
        case .title: return "Heading 1"
        case .heading: return "Heading 2"
        case .subheading: return "Heading 3"
        case .body: return "Body"
        case .bold: return "Bold"
        case .italic: return "Italic"
        case .underline: return "Underline"
        case .strike: return "Strikethrough"
        case .bullets: return "Bulleted List"
        case .numbered: return "Numbered List"
        case .checklist: return "Checklist"
        }
    }

    var icon: String {
        switch self {
        case .title: return "textformat.size.larger"
        case .heading, .subheading: return "textformat.size"
        case .body: return "text.alignleft"
        case .bold: return "bold"
        case .italic: return "italic"
        case .underline: return "underline"
        case .strike: return "strikethrough"
        case .bullets: return "list.bullet"
        case .numbered: return "list.number"
        case .checklist: return "checklist"
        }
    }

    var nativeKey: (CGKeyCode, CGEventFlags)? {
        let shifted: CGEventFlags = [.maskCommand, .maskShift]
        switch self {
        case .title: return (17, shifted)
        case .heading: return (4, shifted)
        case .subheading: return (38, shifted)
        case .body: return (11, shifted)
        case .bold: return (11, .maskCommand)
        case .italic: return (34, .maskCommand)
        case .underline: return (32, .maskCommand)
        case .bullets: return (26, shifted)
        case .numbered: return (25, shifted)
        case .checklist: return (37, shifted)
        case .strike: return nil
        }
    }
}

// AX offsets are UTF-16 units. Keep an explicit origin so the edit cannot
// include text preceding the slash, even if the input method normalizes text.
struct InlineQuery {
    let token: String
    let range: CFRange
    var searchText: String { String(token.dropFirst()) }

    init?(start: Int, caret: Int, read: (CFRange) -> String?) {
        guard start >= 0, caret > start, caret - start <= 512 else { return nil }
        let span = CFRange(location: start, length: caret - start)
        guard let text = read(span), text.utf16.count == span.length,
              text.first == "/", !text.contains(where: \.isNewline) else { return nil }
        token = text
        range = span
    }
}

enum CommandAction: Equatable {
    case format(Format), insert(String), help
}

struct Command: Identifiable, Equatable {
    let id: String
    let name: String
    let keywords: String
    let action: CommandAction

    var menuTitle: String {
        switch action {
        case .format(let format) where id == format.id: return format.menuTitle
        case .help: return "Help & Shortcuts"
        default: return name
        }
    }

    static let builtin = Format.allCases.map {
        Command(id: $0.rawValue, name: $0.name, keywords: $0.rawValue, action: .format($0))
    } + [Command(id: "help", name: "帮助与快捷键", keywords: "help 使用说明 快捷键", action: .help)]

    static func search(_ commands: [Command], query: String) -> [Command] {
        let tokens = query.split(whereSeparator: \.isWhitespace)
        return commands.filter { command in
            tokens.allSatisfy { (command.menuTitle + " " + command.name + " " + command.keywords).localizedCaseInsensitiveContains(String($0)) }
        }
    }
}

struct CustomCommand: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case template, format }
    var id = UUID().uuidString
    var name = ""
    var keywords = ""
    var kind = Kind.template
    var text = ""
    var format = Format.bold
    var command: Command {
        Command(id: id, name: name, keywords: keywords, action: kind == .format ? .format(format) : .insert(text))
    }
}

struct KeyChord: Codable, Equatable {
    var code: UInt16
    var modifiers: UInt64
    var label: String
    static let flags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    func matches(_ event: CGEvent) -> Bool {
        code == event.getIntegerValueField(.keyboardEventKeycode)
            && modifiers == event.flags.intersection(Self.flags).rawValue
    }

    init?(event: NSEvent) {
        guard let cg = event.cgEvent, !cg.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty,
              let key = event.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return nil }
        code = event.keyCode
        let flags = cg.flags.intersection(Self.flags)
        modifiers = flags.rawValue
        label = [(CGEventFlags.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
            .filter { flags.contains($0.0) }.map(\.1).joined() + key
    }
}

struct Preferences: Codable, Equatable {
    var custom: [CustomCommand] = []
    var keys: [String: KeyChord] = [:]
    var markdown = true
    var slash = true
    var toolbar = true
    var commands: [Command] { Command.builtin + custom.map(\.command) }

    func validationError() -> String? {
        if custom.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return "请为每条自定义命令填写名称"
        }
        if custom.contains(where: { $0.kind == .template && $0.text.isEmpty }) { return "请填写模板正文" }
        let bindings = keys.values.map { "\($0.code)-\($0.modifiers)" }
        if Set(bindings).count != bindings.count { return "两条命令使用了同一快捷键，请重新录制" }
        return nil
    }
}

final class SettingsStore: ObservableObject {
    @Published private(set) var value: Preferences
    private let key = "CommandPreferences.v1"
    init() {
        value = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }
    func save(_ preferences: Preferences) throws {
        let data = try JSONEncoder().encode(preferences)
        UserDefaults.standard.set(data, forKey: key)
        value = preferences
    }
}

enum Markdown {
    static let rules: [(String, Format)] = [("###", .subheading), ("##", .heading), ("#", .title),
                                             ("-", .bullets), ("*", .bullets), ("1.", .numbered), ("[]", .checklist)]
    static func match(_ preceding: String, startsAtDocument: Bool) -> (String, Format)? {
        // A bounded suffix can start inside a paragraph. Only accept a proven boundary.
        let tail: Substring
        if let newline = preceding.lastIndex(where: \.isNewline) {
            tail = preceding[preceding.index(after: newline)...]
        } else if startsAtDocument {
            tail = preceding[...]
        } else { return nil }
        return rules.first { $0.0 == tail }
    }
}
