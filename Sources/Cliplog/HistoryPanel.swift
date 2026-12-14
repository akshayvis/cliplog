import AppKit
import Carbon.HIToolbox

@MainActor
final class HistoryPanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSSearchFieldDelegate {
    private let searchField = NSSearchField()
    private let editMenu: NSMenu = {
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return menu
    }()
    private let table = NSTableView()
    private let scrollView = NSScrollView()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let footer = NSTextField(labelWithString: "")
    private var entries: [ClipboardEntry] = []
    private var visibleEntries: [ClipboardEntry] = []
    private var query = ""
    private var emptyMessage = ""
    private var hint = ""

    var onPaste: ((ClipboardEntry) -> Void)?
    var onDelete: ((ClipboardEntry) -> Void)?
    var onClear: (() -> Void)?
    var onDismiss: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 384),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        title = "cliplog"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        delegate = self
        buildContent()
    }

    override var canBecomeKey: Bool { true }

    func present(entries: [ClipboardEntry], emptyMessage: String) {
        searchField.stringValue = ""
        query = ""
        setEntries(entries, emptyMessage: emptyMessage, resetSelection: true)
        setHint("")
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2))
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
    }

    func setEntries(_ entries: [ClipboardEntry], emptyMessage: String, resetSelection: Bool = false) {
        let entriesChanged = self.entries.map(\.id) != entries.map(\.id)
        self.entries = entries
        self.emptyMessage = emptyMessage
        if entriesChanged || resetSelection {
            filterEntries(resetSelection: resetSelection)
        }
        updateMessages()
    }

    func controlTextDidChange(_ notification: Notification) {
        searchChanged()
    }

    @objc private func searchChanged() {
        let updated = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard updated != query else { return }
        query = updated
        filterEntries(resetSelection: true)
        updateMessages()
    }

    private func filterEntries(resetSelection: Bool) {
        let index = max(0, table.selectedRow)
        let selectedID = selectedEntry?.id
        visibleEntries = query.isEmpty ? entries : entries.filter { $0.matchesSearch(query) }
        table.reloadData()
        guard !visibleEntries.isEmpty else { return }
        let row = resetSelection ? 0
            : visibleEntries.firstIndex { $0.id == selectedID } ?? min(index, visibleEntries.count - 1)
        select(row)
    }

    func setHint(_ text: String) {
        hint = text
        updateMessages()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isVisible else { return }
        onDismiss?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // The nonactivating panel routes its Edit menu without taking over the menu bar.
        if let editor = searchField.currentEditor(), firstResponder === editor,
           editMenu.performKeyEquivalent(with: event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = Int(event.keyCode)
            let isDelete = key == kVK_Delete || key == kVK_ForwardDelete
            let editor = searchField.currentEditor() as? NSTextView
            if isDelete, modifiers == .command || (modifiers.isEmpty && editor == nil) {
                if let entry = selectedEntry { onDelete?(entry) }
                return
            }
            guard modifiers.isEmpty, editor?.hasMarkedText() != true else {
                super.sendEvent(event)
                return
            }
            switch key {
            case kVK_UpArrow:
                select(max(0, table.selectedRow - 1))
                return
            case kVK_DownArrow:
                select(min(visibleEntries.count - 1, table.selectedRow + 1))
                return
            case kVK_Return, kVK_ANSI_KeypadEnter:
                pasteSelection()
                return
            case kVK_Escape:
                onDismiss?()
                return
            default:
                break
            }
        }
        super.sendEvent(event)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        visibleEntries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("HistoryRow")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? HistoryRow) ?? HistoryRow()
        cell.identifier = identifier
        cell.configure(entry: visibleEntries[row], target: self, deleteAction: #selector(deleteRow(_:)))
        return cell
    }

    private var selectedEntry: ClipboardEntry? {
        visibleEntries.indices.contains(table.selectedRow) ? visibleEntries[table.selectedRow] : nil
    }

    private func select(_ row: Int) {
        guard visibleEntries.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func updateMessages() {
        scrollView.isHidden = visibleEntries.isEmpty
        message.isHidden = !visibleEntries.isEmpty
        message.stringValue = entries.isEmpty ? emptyMessage : "No matching clips."
        footer.stringValue = hint.isEmpty ? "↑↓ Select     ↵ Paste     ⌘⌫ Delete     Esc Close" : hint
    }

    @objc private func pasteSelection() {
        if let entry = selectedEntry { onPaste?(entry) }
    }

    @objc private func clearHistory() {
        onClear?()
    }

    @objc private func deleteRow(_ sender: NSButton) {
        let row = table.row(for: sender)
        if visibleEntries.indices.contains(row) { onDelete?(visibleEntries[row]) }
    }

    private func buildContent() {
        guard let contentView else { return }
        let title = NSTextField(labelWithString: "cliplog")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let clear = NSButton(title: "Clear History…", target: self, action: #selector(clearHistory))
        clear.bezelStyle = .inline

        let header = NSStackView(views: [title, NSView(), clear])
        header.alignment = .centerY
        searchField.placeholderString = "Search clips"
        searchField.setAccessibilityLabel("Search clips")
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Text"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 34
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.style = .inset
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsEmptySelection = false
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(pasteSelection)
        table.setAccessibilityLabel("Recent clipboard items")

        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.maximumNumberOfLines = 3
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail

        let body = NSView()
        body.addSubview(scrollView)
        body.addSubview(message)
        for view in [header, searchField, body, footer, scrollView, message] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        contentView.addSubview(header)
        contentView.addSubview(searchField)
        contentView.addSubview(body)
        contentView.addSubview(footer)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 15),
            header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 17),
            header.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -17),
            searchField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 9),
            searchField.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            searchField.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            body.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            body.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 7),
            body.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -7),
            body.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            scrollView.topAnchor.constraint(equalTo: body.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            message.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 36),
            message.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -36),
            footer.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])
    }
}

@MainActor
private final class HistoryRow: NSTableCellView {
    private let preview = NSTextField(labelWithString: "")
    private let deleteButton = NSButton(
        image: NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete item") ?? NSImage(),
        target: nil,
        action: nil
    )

    init() {
        super.init(frame: .zero)
        textField = preview
        preview.font = .systemFont(ofSize: 13)
        preview.lineBreakMode = .byTruncatingTail
        preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        deleteButton.isBordered = false
        deleteButton.toolTip = "Delete item"
        deleteButton.setAccessibilityLabel("Delete item")
        addSubview(preview)
        addSubview(deleteButton)
        preview.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor),
            preview.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -6),
            deleteButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            deleteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 27),
            deleteButton.heightAnchor.constraint(equalToConstant: 27)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    func configure(entry: ClipboardEntry, target: AnyObject, deleteAction: Selector) {
        preview.stringValue = entry.preview
        deleteButton.target = target
        deleteButton.action = deleteAction
    }
}
