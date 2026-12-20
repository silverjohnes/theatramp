import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                LeftPanel()
                rightPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            TrackProgressBar(player: state.player) { time in
                state.seek(to: time)
            }
            .frame(height: TrackProgressBarNSView.preferredHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 560, minHeight: 380)
        .alert("Удалить треки?", isPresented: deleteAlertBinding, presenting: state.deleteTracksRequest) { request in
            Button("Удалить", role: .destructive) {
                state.confirmDeleteTracks()
            }
            Button("Отмена", role: .cancel) {
                state.cancelDeleteTracks()
            }
        } message: { request in
            Text(deleteMessage(for: request))
        }
        .onChange(of: state.searchFocusToken) { _, _ in
            searchFocused = true
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { state.deleteTracksRequest != nil },
            set: { if !$0 { state.cancelDeleteTracks() } }
        )
    }

    private func deleteMessage(for request: DeleteTracksRequest) -> String {
        let count = request.trackIDs.count
        if count == 1 {
            let title = request.titles.first ?? ""
            return "Трек «\(title)» будет удалён из плейлиста. Файл на диске останется."
        }
        let preview = request.titles.prefix(3).map { "«\($0)»" }.joined(separator: ", ")
        let suffix = count > 3 ? " и ещё \(count - 3)" : ""
        return "Будет удалено треков из плейлиста: \(count) — \(preview)\(suffix).\nФайлы на диске останутся."
    }

    private var rightPane: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            ZStack {
                TrackTable()
                if state.currentPlaylist?.tracks.isEmpty ?? true {
                    emptyState
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 280)
    }

    private var toolbarActions: some View {
        HStack(spacing: 8) {
            Button {
                state.openFilesPanel()
            } label: {
                Label("Добавить", systemImage: "plus")
            }
            .help("Добавить файлы (⌘O)")

            Button {
                state.requestDeleteSelected()
            } label: {
                Image(systemName: "minus")
            }
            .disabled(state.selection.isEmpty)
            .help("Удалить выбранные (⌫)")

            Button {
                state.openCommentEditorForSelection()
            } label: {
                Image(systemName: "text.bubble")
            }
            .disabled(state.selection.isEmpty)
            .help("Комментарий к треку (⇧⌘C)")

            Button {
                state.openTagEditorForSelection()
            } label: {
                Image(systemName: "tag")
            }
            .disabled(state.selection.isEmpty)
            .help("Редактировать тег (⌘T)")
        }
        .fixedSize()
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                toolbarActions
                searchField.frame(width: 240)
                Spacer(minLength: 8)
                sortMenu
                groupMenu
                columnsMenu
            }
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    toolbarActions
                    searchField.frame(minWidth: 80, maxWidth: 240)
                }
                HStack(spacing: 8) {
                    sortMenu
                    groupMenu
                    columnsMenu
                    Spacer(minLength: 0)
                }
            }
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    toolbarActions
                    Spacer(minLength: 0)
                }
                searchField.frame(maxWidth: .infinity)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    sortMenu
                    groupMenu
                    columnsMenu
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Поиск по списку", text: $state.search)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
            if !state.search.isEmpty {
                Button {
                    state.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        )
        .help("Поиск (⌘F)")
    }

    private var sortMenuTitle: String {
        guard let id = state.sortColumnID, let spec = ColumnSpec.spec(id) else {
            return "Сортировка"
        }
        return spec.title + (state.sortAscending ? " ↑" : " ↓")
    }

    private var sortMenu: some View {
        Menu {
            ForEach(ColumnSpec.all) { spec in
                Button {
                    state.toggleSort(columnID: spec.id)
                } label: {
                    if state.sortColumnID == spec.id {
                        Label(spec.title + (state.sortAscending ? "  ↑" : "  ↓"),
                              systemImage: "checkmark")
                    } else {
                        Text(spec.title)
                    }
                }
            }
            Divider()
            Button("По возрастанию") {
                state.setSortAscending(true)
            }
            .disabled(state.sortColumnID == nil || state.sortAscending)
            Button("По убыванию") {
                state.setSortAscending(false)
            }
            .disabled(state.sortColumnID == nil || !state.sortAscending)
            Divider()
            Button("Сбросить сортировку") {
                state.clearSort()
            }
            .disabled(state.sortColumnID == nil)
        } label: {
            Label(sortMenuTitle,
                  systemImage: state.sortColumnID == nil
                    ? "arrow.up.arrow.down"
                    : (state.sortAscending ? "arrow.up" : "arrow.down"))
                .font(.system(size: 11))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Сортировка списка (или клик по заголовку столбца)")
    }

    private var groupMenu: some View {
        Menu {
            ForEach(GroupMode.allCases) { mode in
                Button {
                    state.groupMode = mode
                } label: {
                    if state.groupMode == mode {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
            }
        } label: {
            Label(state.groupMode == .none ? "Группировка" : state.groupMode.title,
                  systemImage: "rectangle.3.group")
                .font(.system(size: 11))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Группировка списка")
    }

    private var columnsMenu: some View {
        Menu {
            ForEach(ColumnSpec.all) { spec in
                Button {
                    state.toggleColumn(spec.id)
                } label: {
                    if state.visibleColumns.contains(spec.id) {
                        Label(spec.title, systemImage: "checkmark")
                    } else {
                        Text(spec.title)
                    }
                }
            }
            Divider()
            Button("Сбросить набор столбцов") {
                state.resetColumns()
            }
        } label: {
            Image(systemName: "tablecells")
                .font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Столбцы (или правый клик по заголовку)")
    }

    private var footerStatsText: String {
        let count = state.currentPlaylist?.tracks.count ?? 0
        let duration = state.currentPlaylist?.totalDuration ?? 0
        var text = "\(count) треков · \(Format.totalDuration(duration))"
        if !state.selection.isEmpty {
            text += " · Выбрано: \(state.selection.count)"
        }
        return text
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(footerStatsText)
                Spacer(minLength: 8)
                Text("Перетащите файлы в список · клик по заголовку — сортировка · правый клик — столбцы")
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(footerStatsText)
                    .lineLimit(2)
                Text("Перетащите файлы в список · клик по заголовку — сортировка · правый клик — столбцы")
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Плейлист пуст")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Перетащите сюда аудиофайлы или папку,\nлибо добавьте их через меню «Файл» (⌘O)")
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 220)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .allowsHitTesting(false)
    }
}

// MARK: - Нижняя полоска трека

/// Нижняя полоса прогресса целиком на AppKit: обновляется из Combine-подписок
/// 25 раз в секунду без перерисовки дерева SwiftUI.
private struct TrackProgressBar: NSViewRepresentable {
    let player: PlayerEngine
    let onSeek: (Double) -> Void

    func makeNSView(context: Context) -> TrackProgressBarNSView {
        TrackProgressBarNSView(player: player, onSeek: onSeek)
    }

    func updateNSView(_ nsView: TrackProgressBarNSView, context: Context) {
        nsView.onSeek = onSeek
    }
}

final class TrackProgressBarNSView: NSView {
    /// Полоса прогресса всегда занимает одну компактную строку внизу окна.
    static let preferredHeight: CGFloat = 42

    private let elapsedLabel = NSTextField(labelWithString: "0:00")
    private let totalLabel = NSTextField(labelWithString: "0:00")
    private let seekBar = SeekBarView()
    private let player: PlayerEngine
    var onSeek: ((Double) -> Void)?
    private var cancellables = Set<AnyCancellable>()
    private var lastElapsedLabelUpdate: TimeInterval = 0
    private var lastElapsedLabelTime: Double = -1

    init(player: PlayerEngine, onSeek: @escaping (Double) -> Void) {
        self.player = player
        self.onSeek = onSeek
        super.init(frame: .zero)
        setup()
        bind()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        for label in [elapsedLabel, totalLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byClipping
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
        }
        elapsedLabel.alignment = .right
        totalLabel.alignment = .left
        seekBar.translatesAutoresizingMaskIntoConstraints = true
        seekBar.onSeek = { [weak self] time in
            self?.onSeek?(time)
        }
        addSubview(seekBar)
        refreshTrackState()
    }

    private func bind() {
        let progress = player.progress
        progress.$currentTime
            .sink { [weak self] time in self?.refreshTime(time) }
            .store(in: &cancellables)
        progress.$duration
            .sink { [weak self] _ in self?.refreshTrackState() }
            .store(in: &cancellables)
        progress.$startOffset
            .sink { [weak self] _ in self?.refreshTrackState() }
            .store(in: &cancellables)
        progress.$endOffset
            .sink { [weak self] _ in self?.refreshTrackState() }
            .store(in: &cancellables)
        player.$isPlaying
            .sink { [weak self] _ in self?.refreshTrackState() }
            .store(in: &cancellables)
    }

    private func refreshTime(_ time: Double) {
        if !seekBar.isDragging {
            seekBar.currentTime = time
        }
        // Метка времени перерисовывает текст; во время воспроизведения
        // достаточно 10 Гц, при паузе/перемотке обновляем сразу.
        let now = ProcessInfo.processInfo.systemUptime
        let shouldUpdate = !player.isPlaying
            || now - lastElapsedLabelUpdate >= 0.1
            || abs(time - lastElapsedLabelTime) > 0.2
        guard shouldUpdate else { return }
        lastElapsedLabelUpdate = now
        lastElapsedLabelTime = time
        let text = Format.playbackTime(time)
        if elapsedLabel.stringValue != text {
            elapsedLabel.stringValue = text
        }
    }

    private func refreshTrackState() {
        let progress = player.progress
        seekBar.duration = progress.duration
        seekBar.startOffset = progress.startOffset
        seekBar.endOffset = progress.endOffset
        seekBar.isEnabled = player.hasTrack && progress.duration > 0
        let totalText = Format.playbackTime(progress.duration)
        if totalLabel.stringValue != totalText {
            totalLabel.stringValue = totalText
        }
        if !seekBar.isDragging {
            seekBar.currentTime = progress.currentTime
        }
        let elapsedText = Format.playbackTime(progress.currentTime)
        if elapsedLabel.stringValue != elapsedText {
            elapsedLabel.stringValue = elapsedText
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.preferredHeight)
    }

    override func layout() {
        super.layout()
        let padX: CGFloat = 14
        let labelWidth: CGFloat = 84
        let gap: CGFloat = 10
        let labelY = (bounds.height - 16) / 2
        elapsedLabel.frame = NSRect(x: padX, y: labelY, width: labelWidth, height: 16)
        totalLabel.frame = NSRect(x: bounds.width - padX - labelWidth,
                                  y: labelY, width: labelWidth, height: 16)
        let seekX = padX + labelWidth + gap
        let seekWidth = max(bounds.width - seekX - gap - labelWidth - padX, 1)
        seekBar.frame = NSRect(x: seekX, y: (bounds.height - 26) / 2,
                               width: seekWidth, height: 26)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}
