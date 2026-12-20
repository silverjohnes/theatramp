import AppKit
import SwiftUI

extension NSPasteboard.PasteboardType {
    static let theatrampTrack = NSPasteboard.PasteboardType("com.theatramp.track")
}

// MARK: - Пункт меню с замыканием

final class ActionMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    init(title: String,
         hotkey: HotkeyAction? = nil,
         handler: (() -> Void)? = nil) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let hotkey {
            let key = MainActor.assumeIsolated { HotkeySettings.shared.hotkeys[hotkey] }
            if let shortcut = key?.appKitShortcut {
                keyEquivalent = shortcut.key
                keyEquivalentModifierMask = shortcut.modifiers
            }
        }
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }

    @objc private func fire() {
        handler?()
    }
}

// MARK: - Комментарий поверх строки

final class CommentOverlay: NSView {
    static let baseRowHeight: CGFloat = 24
    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let horizontalTextInset: CGFloat = 24
    // Запас по ширине на случай, если ячейка чуть уже столбца из-за отступов таблицы.
    private static let horizontalSafety: CGFloat = 8
    private static let verticalPadding: CGFloat = 14
    private static let singleLineVerticalPadding: CGFloat = 8

    var text: String = "" {
        didSet {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private static func attributedText(_ text: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = 1
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: style,
        ]
        return NSAttributedString(string: CommentText.sanitized(text), attributes: attributes)
    }

    /// Требуемая высота строки таблицы для комментария при заданной ширине
    /// столбца комментария. Высота считается с небольшим запасом, чтобы текст
    /// никогда не обрезался сверху или снизу.
    static func requiredRowHeight(comment: String, tableWidth: CGFloat) -> CGFloat {
        guard !comment.isEmpty else { return baseRowHeight }
        let width = max(tableWidth - horizontalTextInset - horizontalSafety, 30)
        let bounds = attributedText(comment).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin]
        )
        let height = ceil(bounds.height)
        let padding = height > 16 ? verticalPadding : singleLineVerticalPadding
        return max(baseRowHeight, height + padding)
    }

    override func draw(_ dirtyRect: NSRect) {
        let cleanText = CommentText.sanitized(text)
        guard !cleanText.isEmpty else { return }
        let pillRect = bounds.insetBy(dx: 4, dy: 2)
        guard pillRect.width > 20, pillRect.height > 8 else { return }

        // Полностью непрозрачная плашка: под ней не должно просвечивать
        // название трека или другие ячейки строки.
        let path = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
        NSColor.controlAccentColor.setFill()
        path.fill()

        let string = Self.attributedText(cleanText)
        let textWidth = max(bounds.width - Self.horizontalTextInset, 30)
        let measured = string.boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin]
        )
        // Небольшой вертикальный запас: глифы с диакритикой и выносными
        // элементами не должны упираться в края плашки или обрезаться.
        let drawHeight = max(ceil(measured.height) + 2, 15)
        let textRect = NSRect(x: bounds.minX + Self.horizontalTextInset / 2,
                              y: bounds.midY - drawHeight / 2,
                              width: textWidth,
                              height: drawHeight)
        string.draw(with: textRect,
                    options: [.usesLineFragmentOrigin])
    }
}

final class CommentCellView: NSTableCellView {
    let overlay = CommentOverlay()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = true
        addSubview(overlay)
    }

    func configure(comment: String) {
        let clean = CommentText.sanitized(comment)
        overlay.text = clean
        overlay.isHidden = clean.isEmpty
        overlay.frame = bounds
        overlay.needsDisplay = true
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
    }
}

// MARK: - Заголовок с контекстным меню столбцов

final class TheatrampHeaderView: NSTableHeaderView {
    weak var appState: AppState?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let appState else { return nil }
        let menu = NSMenu()
        let titleItem = NSMenuItem(title: "Столбцы", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        for spec in ColumnSpec.all {
            let item = ActionMenuItem(title: spec.title) { [weak appState] in
                appState?.toggleColumn(spec.id)
            }
            item.state = appState.visibleColumns.contains(spec.id) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: "Сбросить набор столбцов") { [weak appState] in
            appState?.resetColumns()
        })
        return menu
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menu(for: event) else {
            super.rightMouseDown(with: event)
            return
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

// MARK: - Таблица

final class TheatrampTableView: NSTableView {
    weak var appState: AppState?
    var rowsProvider: (() -> [Row])?
    var onToggleGroup: ((String) -> Void)?
    var onPlayRow: ((Int) -> Void)?
    var onCommentRow: ((Int) -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.5
        super.setFrameSize(newSize)
        guard widthChanged, numberOfRows > 0 else { return }
        let rowsToUpdate = IndexSet(integersIn: 0..<numberOfRows)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.numberOfRows > 0 else { return }
            self.noteHeightOfRows(withIndexesChanged: rowsToUpdate)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0, let rows = rowsProvider?(), row < rows.count,
           case .group(let key, _, _, _) = rows[row] {
            onToggleGroup?(key)
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        guard row >= 0, let appState, let rows = rowsProvider?(), row < rows.count,
              case .track(let index) = rows[row] else { return nil }
        let tracks = appState.currentPlaylist?.tracks ?? []
        guard index < tracks.count else { return nil }
        let track = tracks[index]

        if !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }

        let menu = NSMenu()
        menu.addItem(ActionMenuItem(title: "Воспроизвести", hotkey: .playPause) { [weak self] in
            self?.onPlayRow?(row)
        })
        menu.addItem(ActionMenuItem(title: "Остановить трек", hotkey: .stop) { [weak appState] in
            appState?.stopFromUserAction()
        })
        menu.addItem(ActionMenuItem(title: "Редактировать комментарий…", hotkey: .editComment) { [weak self] in
            self?.onCommentRow?(row)
        })
        menu.addItem(ActionMenuItem(title: "Редактировать тег…", hotkey: .editTag) { [weak appState] in
            appState?.openTagEditor(for: track)
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: "Показать в Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([track.url])
        })
        menu.addItem(ActionMenuItem(title: "Скопировать путь") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(track.path, forType: .string)
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: "Переместить вверх", hotkey: .moveUp) {
            appState.moveSelected(by: -1)
        })
        menu.addItem(ActionMenuItem(title: "Переместить вниз", hotkey: .moveDown) {
            appState.moveSelected(by: 1)
        })
        menu.addItem(ActionMenuItem(title: "Удалить из плейлиста…", hotkey: .deleteTrack) {
            appState.requestDeleteSelected()
        })
        return menu
    }
}

// MARK: - SwiftUI-обёртка

struct TrackTable: NSViewRepresentable {
    @EnvironmentObject var state: AppState

    func makeCoordinator() -> Coordinator {
        Coordinator(state: state)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = TheatrampTableView()
        tableView.appState = state
        tableView.style = .fullWidth
        tableView.rowSizeStyle = .medium
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.allowsColumnReordering = true
        tableView.headerView = TheatrampHeaderView(frame: NSRect(x: 0, y: 0, width: 900, height: 24))
        (tableView.headerView as? TheatrampHeaderView)?.appState = state
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.doubleClicked(_:))
        tableView.registerForDraggedTypes([.fileURL, .theatrampTrack])
        tableView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: false)

        tableView.rowsProvider = { [weak state] in state?.rows() ?? [] }
        tableView.onToggleGroup = { [weak state] key in state?.toggleGroup(key: key) }
        tableView.onPlayRow = { [weak state, weak tableView] row in
            guard let state, let rows = tableView?.rowsProvider?(), row < rows.count,
                  case .track(let index) = rows[row],
                  let tracks = state.currentPlaylist?.tracks, index < tracks.count else { return }
            state.play(track: tracks[index])
        }
        tableView.onCommentRow = { [weak state, weak tableView] row in
            guard let state, let rows = tableView?.rowsProvider?(), row < rows.count,
                  case .track(let index) = rows[row],
                  let tracks = state.currentPlaylist?.tracks, index < tracks.count else { return }
            state.openCommentEditor(for: tracks[index])
        }

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.scrollerStyle = .overlay

        context.coordinator.tableView = tableView
        context.coordinator.sync()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.sync()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let state: AppState
        weak var tableView: TheatrampTableView?
        private var rows: [Row] = []
        private var tracks: [Track] = []
        private var lastSignature = ""
        private var lastFocusToken = 0
        private var lastCommentColumnWidth: CGFloat = 0
        private var syncingSelection = false

        init(state: AppState) {
            self.state = state
        }

        func sync() {
            guard let tableView else { return }
            rebuildColumnsIfNeeded(tableView)
            updateSortIndicators(tableView)
            let signature = makeSignature()
            if signature != lastSignature {
                lastSignature = signature
                rows = state.rows()
                tracks = state.currentPlaylist?.tracks ?? []
                // reloadData может сохранить/сбросить выделение и вызвать
                // tableViewSelectionDidChange; не даём ему перетереть новое
                // выделение (например, переход фокуса на следующий трек).
                syncingSelection = true
                tableView.reloadData()
                syncingSelection = false
            }
            syncSelection(tableView)
            if state.tableFocusToken != lastFocusToken {
                lastFocusToken = state.tableFocusToken
                DispatchQueue.main.async { [weak tableView] in
                    guard let tableView, let window = tableView.window else { return }
                    window.makeFirstResponder(tableView)
                }
            }
        }

        func makeSignature() -> String {
            var hasher = Hasher()
            hasher.combine(state.currentPlaylistID)
            hasher.combine(state.search)
            hasher.combine(state.groupMode)
            hasher.combine(state.collapsedGroups)
            hasher.combine(state.sortColumnID ?? "")
            hasher.combine(state.sortAscending)
            hasher.combine(state.currentTrackID)
            let playlist = state.currentPlaylist
            hasher.combine(playlist?.tracks.count ?? 0)
            for track in playlist?.tracks ?? [] {
                hasher.combine(track.id)
                // Все значения, которые могут отображаться в столбцах,
                // участвовать в поиске или влиять на группировку.
                for spec in ColumnSpec.all {
                    hasher.combine(track.value(for: spec.id))
                }
            }
            return String(hasher.finalize())
        }

        private func rebuildColumnsIfNeeded(_ tableView: NSTableView) {
            let desired = state.orderedVisibleColumns
            let current = tableView.tableColumns.map { $0.identifier.rawValue }
            guard current != desired else { return }

            for column in tableView.tableColumns {
                tableView.removeTableColumn(column)
            }
            for id in desired {
                guard let spec = ColumnSpec.spec(id) else { continue }
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
                column.title = spec.title
                column.width = state.columnWidths[id].map { CGFloat($0) } ?? spec.width
                column.minWidth = 50
                column.resizingMask = .userResizingMask
                tableView.addTableColumn(column)
            }
            tableView.reloadData()
        }

        private func updateSortIndicators(_ tableView: NSTableView) {
            for column in tableView.tableColumns {
                let id = column.identifier.rawValue
                if id == state.sortColumnID {
                    let name = state.sortAscending
                        ? "NSAscendingSortIndicator"
                        : "NSDescendingSortIndicator"
                    tableView.setIndicatorImage(NSImage(named: NSImage.Name(name)), in: column)
                } else {
                    tableView.setIndicatorImage(nil, in: column)
                }
            }
        }

        private func syncSelection(_ tableView: NSTableView) {
            var desired = IndexSet()
            for (row, item) in rows.enumerated() {
                if case .track(let index) = item, index < tracks.count,
                   state.selection.contains(tracks[index].id) {
                    desired.insert(row)
                }
            }
            guard tableView.selectedRowIndexes != desired else { return }
            syncingSelection = true
            tableView.selectRowIndexes(desired, byExtendingSelection: false)
            syncingSelection = false
            if let first = desired.first {
                tableView.scrollRowToVisible(first)
            }
        }

        // MARK: DataSource

        func numberOfRows(in tableView: NSTableView) -> Int {
            rows.count
        }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
            guard row < rows.count else { return false }
            if case .group = rows[row] { return true }
            return false
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard row < rows.count else { return CommentOverlay.baseRowHeight }
            switch rows[row] {
            case .group:
                return 26
            case .track(let index):
                guard index < tracks.count else { return CommentOverlay.baseRowHeight }
                guard state.visibleColumns.contains("comment"),
                      let commentColumn = tableView.tableColumn(
                        withIdentifier: NSUserInterfaceItemIdentifier("comment")
                      ) else {
                    return CommentOverlay.baseRowHeight
                }
                let width = commentColumn.width > 0 ? commentColumn.width : 200
                return CommentOverlay.requiredRowHeight(comment: tracks[index].comment,
                                                        tableWidth: width)
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            guard row < rows.count else { return false }
            if case .group = rows[row] { return false }
            return true
        }

        // MARK: Delegate

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row < rows.count else { return nil }
            switch rows[row] {
            case .group(_, let title, let count, _):
                let identifier = NSUserInterfaceItemIdentifier("groupCell")
                let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView)
                    ?? makeGroupCell(identifier: identifier)
                cell.textField?.stringValue = "\(title)    ·    \(count)"
                return cell
            case .track(let index):
                guard index < tracks.count, let tableColumn else { return nil }
                let track = tracks[index]
                let columnID = tableColumn.identifier.rawValue
                if columnID == "comment" {
                    let identifier = NSUserInterfaceItemIdentifier("cell-comment")
                    let cell: CommentCellView
                    if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? CommentCellView {
                        cell = reused
                    } else {
                        cell = CommentCellView()
                        cell.identifier = identifier
                    }
                    cell.configure(comment: track.comment)
                    cell.toolTip = CommentText.sanitized(track.comment)
                    return cell
                }
                let identifier = NSUserInterfaceItemIdentifier("cell-" + columnID)
                let spec = ColumnSpec.spec(columnID)
                let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView)
                    ?? makeCell(identifier: identifier, alignment: spec?.align ?? .left)
                cell.textField?.stringValue = track.value(for: columnID)
                let isCurrent = track.id == state.currentTrackID
                cell.textField?.textColor = isCurrent
                    ? .controlAccentColor
                    : (columnID == "path" ? .secondaryLabelColor : .labelColor)
                cell.textField?.font = .systemFont(ofSize: 12, weight: isCurrent ? .semibold : .regular)
                cell.toolTip = columnID == "path" ? track.path : nil
                return cell
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncingSelection, let tableView else { return }
            var ids = Set<UUID>()
            for row in tableView.selectedRowIndexes where row < rows.count {
                if case .track(let index) = rows[row], index < tracks.count {
                    ids.insert(tracks[index].id)
                }
            }
            state.selection = ids
        }

        // MARK: Столбцы

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            state.toggleSort(columnID: tableColumn.identifier.rawValue)
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            guard let tableView else { return }
            state.setColumnOrder(tableView.tableColumns.map { $0.identifier.rawValue })
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard let tableView else { return }
            for column in tableView.tableColumns {
                state.setColumnWidth(column.identifier.rawValue, width: Double(column.width))
            }
            let commentWidth = tableView.tableColumn(
                withIdentifier: NSUserInterfaceItemIdentifier("comment")
            )?.width ?? 0
            if abs(commentWidth - lastCommentColumnWidth) > 0.5 {
                lastCommentColumnWidth = commentWidth
                DispatchQueue.main.async { [weak tableView] in
                    guard let tableView, tableView.numberOfRows > 0 else { return }
                    let allRows = IndexSet(integersIn: 0..<tableView.numberOfRows)
                    tableView.noteHeightOfRows(withIndexesChanged: allRows)
                }
            }
        }

        // MARK: Drag & Drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row < rows.count, case .track(let index) = rows[row], index < tracks.count else {
                return nil
            }
            let item = NSPasteboardItem()
            item.setString(tracks[index].id.uuidString, forType: .theatrampTrack)
            return item
        }

        func tableView(_ tableView: NSTableView,
                       validateDrop info: NSDraggingInfo,
                       proposedRow row: Int,
                       proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            tableView.setDropRow(row, dropOperation: .above)
            if info.draggingPasteboard.availableType(from: [.theatrampTrack]) != nil {
                return .move
            }
            if info.draggingPasteboard.availableType(from: [.fileURL]) != nil {
                return .copy
            }
            return []
        }

        func tableView(_ tableView: NSTableView,
                       acceptDrop info: NSDraggingInfo,
                       row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let currentRows = state.rows()
            let target = state.playlistIndex(forDisplayRow: row, rows: currentRows)
            let pasteboard = info.draggingPasteboard

            if let items = pasteboard.pasteboardItems {
                let ids = items.compactMap { $0.string(forType: .theatrampTrack) }.compactMap(UUID.init)
                if !ids.isEmpty {
                    state.moveTracks(ids: Set(ids), to: target)
                    return true
                }
            }
            if let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) {
                let urls = objects.compactMap { object -> URL? in
                    if let url = object as? URL { return url }
                    if let url = object as? NSURL { return url as URL }
                    return nil
                }
                if !urls.isEmpty {
                    state.importFiles(urls, at: target)
                    return true
                }
            }
            return false
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0, row < rows.count, case .track(let index) = rows[row], index < tracks.count else {
                return
            }
            let clickedColumn = sender.clickedColumn
            if clickedColumn >= 0, clickedColumn < sender.tableColumns.count,
               sender.tableColumns[clickedColumn].identifier.rawValue == "comment" {
                state.openCommentEditor(for: tracks[index])
                return
            }
            state.play(track: tracks[index])
        }

        // MARK: Ячейки

        private func makeCell(identifier: NSUserInterfaceItemIdentifier, alignment: NSTextAlignment) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.translatesAutoresizingMaskIntoConstraints = false
            field.lineBreakMode = .byTruncatingTail
            field.alignment = alignment
            field.font = .systemFont(ofSize: 12)
            field.textColor = .labelColor
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        private func makeGroupCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.translatesAutoresizingMaskIntoConstraints = false
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: 11, weight: .semibold)
            field.textColor = .secondaryLabelColor
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }
}
