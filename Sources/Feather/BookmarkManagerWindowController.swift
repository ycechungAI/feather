import AppKit

/// Bookmarks ▸ Manage Bookmarks… (⌥⌘B): search, edit URLs/titles, bulk-move across folders,
/// and clean up duplicate bookmarks.
final class BookmarkManagerWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate,
                                             NSSearchFieldDelegate, NSMenuItemValidation {
    static let shared = BookmarkManagerWindowController()

    private let search = NSSearchField()
    private let folderFilter = NSPopUpButton(frame: .zero, pullsDown: false)
    private let table = BookmarkManagerTable()
    private let statusLabel = NSTextField(labelWithString: "")
    private let editButton = NSButton(title: "Edit…", target: nil, action: nil)
    private let moveButton = NSButton(title: "Move to…", target: nil, action: nil)
    private let deleteButton = NSButton(title: "Delete", target: nil, action: nil)
    private let duplicatesButton = NSButton(title: "Remove Duplicates", target: nil, action: nil)
    private let newFolderButton = NSButton(title: "New Folder…", target: nil, action: nil)

    private var rows: [Bookmarks.FlattenedEntry] = []
    private var folderOptions: [(path: IndexPath, name: String)] = []
    /// `nil` = All Bookmarks; otherwise matches `entry.folderPath`.
    private var selectedFolderFilter: String?

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: true)
        window.title = "Bookmark Manager"
        window.tabbingMode = .disallowed
        window.setFrameAutosaveName("FeatherBookmarkManager")
        window.minSize = NSSize(width: 540, height: 340)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: Bookmarks.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        reload()
        if window?.isVisible == false { window?.center() }
        showWindow(nil)
        window?.makeFirstResponder(search)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        search.placeholderString = "Search bookmarks by title, address, or folder"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(reload)

        folderFilter.target = self
        folderFilter.action = #selector(folderFilterChanged(_:))
        folderFilter.setContentHuggingPriority(.required, for: .horizontal)

        let topBar = NSStackView(views: [search, folderFilter])
        topBar.orientation = .horizontal
        topBar.spacing = 8

        for (id, title, width) in [("title", "Title", 260.0), ("url", "Address", 340.0), ("folder", "Folder", 160.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            (column.dataCell as? NSTextFieldCell)?.lineBreakMode = .byTruncatingTail
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.target = self
        table.doubleAction = #selector(openSelected(_:))
        table.onDelete = { [weak self] in self?.deleteSelected(nil) }
        table.menu = contextMenu()

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true

        editButton.target = self
        editButton.action = #selector(editSelected(_:))
        moveButton.target = self
        moveButton.action = #selector(showMoveMenu(_:))
        deleteButton.target = self
        deleteButton.action = #selector(deleteSelected(_:))
        duplicatesButton.target = self
        duplicatesButton.action = #selector(removeDuplicates(_:))
        newFolderButton.target = self
        newFolderButton.action = #selector(createFolder(_:))

        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let bottom = NSStackView(views: [editButton, moveButton, deleteButton, statusLabel, duplicatesButton, newFolderButton])
        bottom.orientation = .horizontal
        bottom.spacing = 8
        bottom.alignment = .centerY

        for view in [topBar, scroll, bottom] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            topBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottom.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            bottom.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(openSelected(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Open in New Tab", action: #selector(openInNewTab(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Edit…", action: #selector(editSelected(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Address", action: #selector(copyAddress(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Delete", action: #selector(deleteSelected(_:)), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        return menu
    }

    @objc private func folderFilterChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        selectedFolderFilter = idx <= 0 ? nil : folderOptions[idx - 1].name
        reload()
    }

    @objc private func reload() {
        folderOptions = Bookmarks.shared.allFolderPaths()
        let prevFilter = selectedFolderFilter
        folderFilter.removeAllItems()
        folderFilter.addItem(withTitle: "All Folders")
        for opt in folderOptions {
            folderFilter.addItem(withTitle: opt.name)
        }
        if let prevFilter, let matchIdx = folderOptions.firstIndex(where: { $0.name == prevFilter }) {
            folderFilter.selectItem(at: matchIdx + 1)
        } else {
            selectedFolderFilter = nil
            folderFilter.selectItem(at: 0)
        }

        let query = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let all = Bookmarks.shared.allBookmarkEntries()
        rows = all.filter { entry in
            if let selectedFolderFilter, entry.folderPath != selectedFolderFilter { return false }
            guard !query.isEmpty else { return true }
            return entry.bookmark.title.lowercased().contains(query)
                || entry.bookmark.url.absoluteString.lowercased().contains(query)
                || entry.folderPath.lowercased().contains(query)
        }
        table.reloadData()
        updateControls()
    }

    private func updateControls() {
        let count = targetEntries.count
        editButton.isEnabled = count == 1
        moveButton.isEnabled = count > 0
        deleteButton.isEnabled = count > 0
        let dupCount = Bookmarks.shared.duplicateBookmarkPaths().count
        duplicatesButton.title = dupCount > 0 ? "Remove Duplicates (\(dupCount))" : "Remove Duplicates"
        duplicatesButton.isEnabled = dupCount > 0
        statusLabel.stringValue = "\(rows.count) bookmark\(rows.count == 1 ? "" : "s")"
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        let entry = rows[row]
        switch column?.identifier.rawValue {
        case "title": return entry.bookmark.title
        case "url": return entry.bookmark.url.absoluteString
        default: return entry.folderPath
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateControls()
    }

    /// Right-clicking an unselected row acts on that row.
    private var targetRows: IndexSet {
        let clicked = table.clickedRow
        if clicked >= 0, !table.selectedRowIndexes.contains(clicked) { return IndexSet(integer: clicked) }
        return table.selectedRowIndexes
    }

    private var targetEntries: [Bookmarks.FlattenedEntry] {
        targetRows.filter { $0 < rows.count }.map { rows[$0] }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(editSelected(_:)) { return targetEntries.count == 1 }
        return !targetEntries.isEmpty
    }

    // MARK: Actions

    @objc private func openSelected(_ sender: Any?) {
        guard let first = targetEntries.first else { return }
        BrowserWindowController.openFromApp(first.bookmark.url, newTab: false)
    }

    @objc private func openInNewTab(_ sender: Any?) {
        targetEntries.forEach { BrowserWindowController.openFromApp($0.bookmark.url, newTab: true) }
    }

    @objc private func copyAddress(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(targetEntries.map(\.bookmark.url.absoluteString).joined(separator: "\n"), forType: .string)
    }

    @objc private func editSelected(_ sender: Any?) {
        guard let entry = targetEntries.first, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Edit Bookmark"
        let titleField = NSTextField(string: entry.bookmark.title)
        titleField.placeholderString = "Title"
        let urlField = NSTextField(string: entry.bookmark.url.absoluteString)
        urlField.placeholderString = "https://example.com"
        let stack = NSStackView(views: [
            NSTextField(labelWithString: "Title:"), titleField,
            NSTextField(labelWithString: "Address:"), urlField,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 380, height: 102)
        titleField.widthAnchor.constraint(equalToConstant: 380).isActive = true
        urlField.widthAnchor.constraint(equalToConstant: 380).isActive = true
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let rawURL = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URLTools.resolve(rawURL) ?? URL(string: rawURL) else { return }
            Bookmarks.shared.updateBookmark(at: entry.path, title: titleField.stringValue, url: url)
        }
    }

    @objc private func showMoveMenu(_ sender: NSButton) {
        let paths = targetEntries.map(\.path)
        guard !paths.isEmpty else { return }
        let menu = NSMenu()
        for opt in folderOptions {
            let item = ClosureMenuItem(title: opt.name) {
                Bookmarks.shared.moveNodes(at: paths, into: opt.path)
            }
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc func deleteSelected(_ sender: Any?) {
        let paths = targetEntries.map(\.path)
        guard !paths.isEmpty else { return }
        Bookmarks.shared.removeNodes(at: paths)
    }

    @objc private func removeDuplicates(_ sender: Any?) {
        guard let window else { return }
        let dupes = Bookmarks.shared.duplicateBookmarkPaths()
        guard !dupes.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Remove \(dupes.count) duplicate bookmark\(dupes.count == 1 ? "" : "s")?"
        alert.informativeText = "The first copy of each URL is kept; extra copies are removed."
        alert.addButton(withTitle: "Remove Duplicates")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Bookmarks.shared.removeDuplicates()
        }
    }

    @objc private func createFolder(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "New Bookmark Folder"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "Folder name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Bookmarks.shared.addFolder(title: field.stringValue)
        }
    }
}

/// Lets the Delete/Backspace key remove selected bookmark rows.
final class BookmarkManagerTable: NSTableView {
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?() } else { super.keyDown(with: event) }
    }
}
