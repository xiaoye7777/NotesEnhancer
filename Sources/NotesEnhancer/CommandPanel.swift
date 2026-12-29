import AppKit

private final class CommandRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: 7, yRadius: 7).fill()
    }
}

private final class CommandCell: NSTableCellView {
    private let name = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let level = NSTextField(labelWithString: "")
    private let icon = NSImageView()

    func configure(_ command: Command) {
        name.stringValue = command.menuTitle
        hint.stringValue = ""
        level.stringValue = ""
        let symbol: String
        switch command.action {
        case .format(let format):
            symbol = format.icon
            if [.title, .heading, .subheading].contains(format) {
                level.stringValue = "H" + format.menuTitle.suffix(1)
            }
            if command.id == format.id {
                hint.stringValue = Markdown.rules.first { $0.1 == format }?.0 ?? ""
            }
        case .insert: symbol = "doc.on.doc"
        case .help: symbol = "questionmark.circle"
        }
        icon.isHidden = !level.stringValue.isEmpty
        level.isHidden = !icon.isHidden
        if !icon.isHidden { icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        setAccessibilityLabel(command.menuTitle)
    }

    init() {
        super.init(frame: .zero)
        level.font = .systemFont(ofSize: 13, weight: .semibold)
        level.alignment = .center
        icon.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        icon.contentTintColor = .labelColor
        icon.setAccessibilityElement(false)
        name.font = .systemFont(ofSize: 14, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        hint.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        hint.textColor = .secondaryLabelColor
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)
        for item in [icon, level, name, hint] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            icon.widthAnchor.constraint(equalToConstant: 21),
            icon.heightAnchor.constraint(equalToConstant: 20),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            level.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
            level.widthAnchor.constraint(equalTo: icon.widthAnchor),
            level.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -8),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        textField = name
    }
    required init?(coder: NSCoder) { fatalError("Programmatic cell") }
}

private final class ResultTable: NSTableView {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseMoved],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        if index >= 0 && index != selectedRow {
            selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index >= 0 else { return }
        selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        sendAction(action, to: target)
    }
}

final class CommandPanel: EditorPanel, NSTableViewDataSource, NSTableViewDelegate {
    override var canBecomeKey: Bool { false }
    var picked: ((Command) -> Void)?
    private let footer = NSTextField(labelWithString: "↑↓  Navigate      ↩  Select      esc  Close")
    private let rule = NSBox()
    private let scroll = NSScrollView()
    private let table = ResultTable()
    private let empty = NSTextField(labelWithString: "No matching commands")
    private var results: [Command] = []
    private var slashBounds: CGRect?
    private let panelWidth: CGFloat = 286
    private let footerHeight: CGFloat = 27
    private let inset: CGFloat = 8
    private let rowHeight: CGFloat = 32
    // reloadData can discard the AppKit reuse queue. Keep a bounded pool of
    // detached views for the seven visible rows plus scroll overscan.
    private var cells: [CommandCell] = []
    private var rows: [CommandRow] = []

    init() {
        super.init(size: CGSize(width: 286, height: 280))
        acceptsMouseMovedEvents = true
        let container = contentView!
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        rule.boxType = .separator
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("command"))
        column.width = panelWidth - 2 * inset
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.rowHeight = rowHeight
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(choseRow)
        table.setAccessibilityLabel("可用命令")
        scroll.documentView = table
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        for item in [footer, rule, scroll, empty] as [NSView] { container.addSubview(item) }
    }

    // Use the slash glyph's AX rectangle even after the caret wraps onto another line.
    // Prefer shrinking the viewport below the line. Flip only if one row cannot fit.
    private func position() -> Bool {
        guard let rect = slashBounds, let primary = NSScreen.screens.first else { return false }
        let line = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY,
                          width: max(1, rect.width), height: rect.height)
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(line) }) else { return false }
        let area = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let gap: CGFloat = 8
        let below = line.minY - gap - area.minY
        let above = area.maxY - line.maxY - gap
        let chrome = footerHeight + 2 * inset
        let useBelow = below >= chrome + rowHeight
        let room = useBelow ? below : above
        guard room >= chrome + rowHeight else { return false }
        let rows = min(7, max(1, results.count), Int((room - chrome) / rowHeight))
        let height = chrome + CGFloat(rows) * rowHeight
        let x = max(area.minX, min(line.minX, area.maxX - panelWidth))
        let y = useBelow ? line.minY - gap - height : line.maxY + gap
        setFrame(CGRect(x: x, y: y, width: panelWidth, height: height), display: false)
        footer.frame = CGRect(x: 16, y: 6, width: panelWidth - 32, height: 15)
        rule.frame = CGRect(x: 12, y: footerHeight, width: panelWidth - 24, height: 1)
        scroll.frame = CGRect(x: inset, y: footerHeight + inset, width: panelWidth - 2 * inset, height: CGFloat(rows) * rowHeight)
        empty.frame = CGRect(x: inset, y: scroll.frame.midY - 9, width: scroll.frame.width, height: 18)
        return true
    }

    func reposition(at bounds: CGRect) -> Bool {
        if slashBounds == bounds { return true }
        slashBounds = bounds
        return position()
    }

    func present(_ entries: [Command], query: String, at bounds: CGRect) -> Bool {
        let matches = Command.search(entries, query: query)
        let changed = matches != results
        let moved = slashBounds != bounds
        slashBounds = bounds
        results = matches
        if changed || moved || !isVisible {
            guard position() else { return false }
        }
        if changed || !isVisible {
            table.reloadData()
            empty.isHidden = !results.isEmpty
            if !results.isEmpty { select(0) }
        }
        if !isVisible { orderFrontRegardless() }
        return true
    }

    func clear() {
        orderOut(nil)
        slashBounds = nil
        results = []
        table.reloadData()
    }

    private func select(_ row: Int) {
        guard results.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func moveSelection(_ delta: Int) {
        select(max(0, min(results.count - 1, table.selectedRow + delta)))
    }

    var selectedCommand: Command? {
        results.indices.contains(table.selectedRow) ? results[table.selectedRow] : nil
    }

    @objc private func choseRow() {
        if let chosen = selectedCommand { picked?(chosen) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let view = rows.first(where: { $0.superview == nil }) { return view }
        let view = CommandRow()
        if rows.count < 12 { rows.append(view) }
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell: CommandCell
        if let available = cells.first(where: { $0.superview == nil }) {
            cell = available
        } else {
            cell = CommandCell()
            if cells.count < 12 { cells.append(cell) }
        }
        cell.configure(results[row])
        return cell
    }
}
