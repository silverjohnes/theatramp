import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ImportState: Equatable {
    var total: Int
    var done: Int
}

struct DeleteTracksRequest: Identifiable {
    let id = UUID()
    let playlistID: UUID?
    let trackIDs: Set<UUID>
    let titles: [String]
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    static let defaultStopAfterCurrent = true
    static let defaultSelectNextOnPlay = false
    private static func roundedTenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
    private static let maxUndoSteps = 10
    private static let columnDefaultsVersion = 2

    // Плейлисты
    @Published var playlists: [Playlist] = []
    @Published var currentPlaylistID: UUID?
    @Published var selection: Set<UUID> = [] {
        didSet {
            if let auto = autoFocusedSelectionID, selection == [auto] { return }
            autoFocusedSelectionID = nil
        }
    }

    // Вид списка
    @Published var search: String = ""
    @Published var groupMode: GroupMode = .none
    @Published var visibleColumns: Set<String> = ColumnSpec.defaultVisible
    @Published var columnOrder: [String] = ColumnSpec.defaultOrder
    @Published var columnWidths: [String: Double] = [:]
    @Published var collapsedGroups: Set<String> = []
    /// Столбец активной сортировки таблицы (nil — исходный порядок плейлиста).
    @Published var sortColumnID: String? = nil
    @Published var sortAscending: Bool = true

    // Воспроизведение
    @Published private(set) var currentTrackID: UUID?
    @Published var volume: Double = 0.8
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffle: Bool = false
    @Published var playNextEnabled: Bool = true
    @Published var stopAfterCurrentEnabled: Bool = AppState.defaultStopAfterCurrent
    @Published var selectNextOnPlayEnabled: Bool = AppState.defaultSelectNextOnPlay
    /// Общая для всех треков интенсивность затухания при остановке (0...5):
    /// 0 — без затухания, 1 — 1 с, 2 — 2 с, ..., 5 — 5 с.
    @Published var stopFadeIntensity: Double = 1.0 {
        didSet {
            let clamped = Self.roundedTenth(min(max(stopFadeIntensity, 0), 5))
            if abs(clamped - stopFadeIntensity) > 0.0001 {
                stopFadeIntensity = clamped
                return
            }
            if abs(player.stopFadeIntensity - clamped) > 0.0001 {
                player.stopFadeIntensity = clamped
            }
        }
    }

    // Интерфейс
    @Published var status: String = ""
    @Published var deleteTracksRequest: DeleteTracksRequest?
    @Published private(set) var canUndo: Bool = false
    @Published var renameToken: Int = 0
    @Published var searchFocusToken: Int = 0
    @Published var tableFocusToken: Int = 0
    @Published var importState: ImportState?

    let player = PlayerEngine()
    private(set) var mediaKeys: MediaKeyCenter?
    private(set) var hotkeyCenter: HotkeyCenter?

    private var saveCancellable: AnyCancellable?
    private var savedCurrentTime: Double = 0
    private var lastVolume: Double = 0.8
    private var didStartServices = false
    private var usesSystemVolume = false
    private var tagEditorWindow: TagEditorWindowController?
    private var commentEditorWindow: CommentEditorWindowController?

    private struct UndoSnapshot {
        let playlists: [Playlist]
        let currentPlaylistID: UUID?
        let selection: Set<UUID>
    }
    private var undoStack: [UndoSnapshot] = []
    private var lastUndoCoalescingKey: String?
    private var lastUndoTime: Date = .distantPast

    // Плавное изменение громкости: volume — целевое значение для интерфейса,
    // appliedVolume — фактически применённое к системе/плееру.
    private var appliedVolume: Double = 0.8
    private var volumeTimer: Timer?
    private var lastVolumeTick: Date?
    private var recentSystemWrites: [(value: Double, date: Date)] = []
    private var autoFocusedSelectionID: UUID?
    private let isSelfTestRun = CommandLine.arguments.contains("--selftest")
    private static let volumeSlewRate: Double = 3.2

    // MARK: - Инициализация

    private init() {
        loadState()

        if playlists.isEmpty {
            playlists = [Playlist(name: "Мой плейлист")]
        }
        if currentPlaylistID == nil || !playlists.contains(where: { $0.id == currentPlaylistID }) {
            currentPlaylistID = playlists.first?.id
        }
        if visibleColumns.isEmpty {
            visibleColumns = ColumnSpec.defaultVisible
        }
        normalizeColumnState()

        if let systemValue = SystemVolume.shared.readVolume() {
            volume = min(max(systemValue, 0), 1)
            usesSystemVolume = true
            player.volume = 1.0
        } else {
            usesSystemVolume = false
            player.volume = volume
        }
        appliedVolume = volume
        if volume > 0 { lastVolume = volume }
        SystemVolume.shared.onChange = { [weak self] newValue in
            self?.systemVolumeDidChange(newValue)
        }
        player.onFinish = { [weak self] in
            self?.trackDidFinish()
        }

        if !isSelfTestRun {
            saveCancellable = objectWillChange
                .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
                .sink { [weak self] in self?.saveNow() }
        }

        restoreCurrentTrack()
    }

    func startServices() {
        guard !didStartServices else { return }
        didStartServices = true
        hotkeyCenter = HotkeyCenter(state: self)
        mediaKeys = MediaKeyCenter(state: self)
        mediaKeys?.setup()
    }

    // MARK: - Плейлисты

    var currentPlaylist: Playlist? {
        guard let id = currentPlaylistID else { return nil }
        return playlists.first { $0.id == id }
    }

    var currentPlaylistIndex: Int? {
        guard let id = currentPlaylistID else { return nil }
        return playlists.firstIndex { $0.id == id }
    }

    var currentTrack: Track? {
        guard let id = currentTrackID else { return nil }
        return track(id: id)
    }

    // MARK: - Отмена изменений (⌘Z)

    var undoCount: Int { undoStack.count }

    private func pushUndo(coalescing key: String? = nil) {
        let now = Date()
        if let key, key == lastUndoCoalescingKey,
           now.timeIntervalSince(lastUndoTime) <= 1.0 {
            lastUndoTime = now
            return
        }
        undoStack.append(UndoSnapshot(playlists: playlists,
                                      currentPlaylistID: currentPlaylistID,
                                      selection: selection))
        if undoStack.count > Self.maxUndoSteps {
            undoStack.removeFirst(undoStack.count - Self.maxUndoSteps)
        }
        canUndo = true
        lastUndoCoalescingKey = key
        lastUndoTime = now
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else {
            status = "Нет изменений для отмены"
            return
        }
        playlists = snapshot.playlists
        currentPlaylistID = snapshot.currentPlaylistID
        autoFocusedSelectionID = nil
        selection = snapshot.selection
        canUndo = !undoStack.isEmpty
        lastUndoCoalescingKey = nil
        lastUndoTime = .distantPast
        if let currentTrackID, track(id: currentTrackID) == nil {
            stopPlayback()
        }
        status = "Изменение отменено"
    }

    func track(id: UUID) -> Track? {
        for playlist in playlists {
            if let track = playlist.tracks.first(where: { $0.id == id }) {
                return track
            }
        }
        return nil
    }

    func selectPlaylist(_ id: UUID) {
        guard id != currentPlaylistID else { return }
        currentPlaylistID = id
        selection = []
    }

    func renameCurrentPlaylist(_ name: String) {
        guard let index = currentPlaylistIndex,
              playlists[index].name != name else { return }
        pushUndo(coalescing: "playlist-name-\(playlists[index].id)")
        playlists[index].name = name
    }

    func renamePlaylist(id: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }),
              playlists[index].name != name else { return }
        pushUndo(coalescing: "playlist-name-\(id)")
        playlists[index].name = name
    }

    func addPlaylist() {
        pushUndo()
        let playlist = Playlist(name: "Плейлист \(playlists.count + 1)")
        playlists.append(playlist)
        currentPlaylistID = playlist.id
        selection = []
        renameToken += 1
    }

    func duplicatePlaylist(id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        var copies: [Track] = []
        for var track in playlists[index].tracks {
            track.id = UUID()
            copies.append(track)
        }
        let copy = Playlist(name: playlists[index].name + " (копия)", tracks: copies)
        playlists.insert(copy, at: index + 1)
        currentPlaylistID = copy.id
        selection = []
    }

    func deletePlaylist(id: UUID) {
        guard playlists.count > 1 else { return }
        pushUndo()
        let removed = playlists.first { $0.id == id }
        if let currentTrackID, removed?.tracks.contains(where: { $0.id == currentTrackID }) == true {
            stopPlayback()
        }
        playlists.removeAll { $0.id == id }
        if currentPlaylistID == id {
            currentPlaylistID = playlists.first?.id
        }
        selection = []
    }

    // MARK: - Импорт

    func openFilesPanel() {
        let panel = NSOpenPanel()
        panel.title = "Добавить аудиофайлы"
        panel.prompt = "Добавить"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = TrackLoader.audioContentTypes
        if panel.runModal() == .OK {
            importFiles(panel.urls, at: nil)
        }
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = "Добавить папку с музыкой"
        panel.prompt = "Добавить"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.folder]
        if panel.runModal() == .OK {
            importFiles(panel.urls, at: nil)
        }
    }

    func importFiles(_ urls: [URL], at index: Int?, playlistID: UUID? = nil) {
        let files = TrackLoader.expand(urls)
        guard !files.isEmpty else {
            status = "Аудиофайлы не найдены"
            return
        }
        guard let targetID = playlistID ?? currentPlaylistID else { return }

        importState = ImportState(total: files.count, done: 0)

        Task {
            var loaded: [(Int, Track)] = []
            await withTaskGroup(of: (Int, Track?).self) { group in
                let maxConcurrent = 4
                var nextIndex = 0
                var doneCount = 0

                while nextIndex < files.count && nextIndex < maxConcurrent {
                    let i = nextIndex
                    group.addTask { (i, await TrackLoader.loadOne(files[i])) }
                    nextIndex += 1
                }

                for await (i, track) in group {
                    doneCount += 1
                    if let track { loaded.append((i, track)) }
                    self.importState = ImportState(total: files.count, done: doneCount)
                    if nextIndex < files.count {
                        let j = nextIndex
                        group.addTask { (j, await TrackLoader.loadOne(files[j])) }
                        nextIndex += 1
                    }
                }
            }

            let tracks = loaded.sorted { $0.0 < $1.0 }.map { $0.1 }
            guard !tracks.isEmpty else {
                self.importState = nil
                self.status = "Не удалось прочитать файлы"
                return
            }

            if let pi = self.playlists.firstIndex(where: { $0.id == targetID }) {
                self.pushUndo()
                let insertAt = min(index ?? self.playlists[pi].tracks.count, self.playlists[pi].tracks.count)
                self.playlists[pi].tracks.insert(contentsOf: tracks, at: insertAt)
            }
            self.importState = nil
            self.status = "Добавлено треков: \(tracks.count)"
        }
    }

    // MARK: - Строки таблицы

    func rows() -> [Row] {
        guard let playlist = currentPlaylist else { return [] }
        let matching = playlist.tracks.indices.filter { matches(playlist.tracks[$0]) }
        let indices = sortedIndices(matching, tracks: playlist.tracks)
        guard groupMode != .none else {
            return indices.map { Row.track(index: $0) }
        }

        var order: [String] = []
        var buckets: [String: (title: String, indices: [Int])] = [:]
        for i in indices {
            let track = playlist.tracks[i]
            let key = groupKey(for: track)
            if buckets[key] == nil {
                buckets[key] = (groupTitle(for: track), [])
                order.append(key)
            }
            buckets[key]?.indices.append(i)
        }
        order.sort { lhs, rhs in
            let a = buckets[lhs]?.title ?? ""
            let b = buckets[rhs]?.title ?? ""
            return a.localizedStandardCompare(b) == .orderedAscending
        }

        var result: [Row] = []
        for key in order {
            guard let bucket = buckets[key] else { continue }
            result.append(Row.group(key: key, title: bucket.title,
                                    count: bucket.indices.count,
                                    firstIndex: bucket.indices.first ?? 0))
            if !collapsedGroups.contains(key) || !search.trimmingCharacters(in: .whitespaces).isEmpty {
                result.append(contentsOf: bucket.indices.map { Row.track(index: $0) })
            }
        }
        return result
    }

    /// Сортирует индексы треков по выбранному столбцу. При равенстве
    /// сохраняется исходный порядок плейлиста.
    private func sortedIndices(_ indices: [Int], tracks: [Track]) -> [Int] {
        guard let columnID = sortColumnID, !columnID.isEmpty else { return indices }
        let ascending = sortAscending
        return indices.sorted { lhs, rhs in
            let result = TrackSorting.compare(tracks[lhs], tracks[rhs], columnID: columnID)
            if result == .orderedSame { return lhs < rhs }
            return ascending
                ? result == .orderedAscending
                : result == .orderedDescending
        }
    }

    /// Порядок воспроизведения «следующий/предыдущий» с учётом сортировки:
    /// треки идут в том же порядке, в котором показаны в таблице.
    func playbackOrderIndices(in tracks: [Track]) -> [Int] {
        sortedIndices(Array(tracks.indices), tracks: tracks)
    }

    func playlistIndex(forDisplayRow row: Int, rows: [Row]) -> Int {
        guard let playlist = currentPlaylist else { return 0 }
        guard row < rows.count else { return playlist.tracks.count }
        switch rows[row] {
        case .track(let index):
            return index
        case .group(_, _, _, let firstIndex):
            return firstIndex
        }
    }

    func toggleGroup(key: String) {
        if collapsedGroups.contains(key) {
            collapsedGroups.remove(key)
        } else {
            collapsedGroups.insert(key)
        }
    }

    private func matches(_ track: Track) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return true }
        return track.title.lowercased().contains(query)
            || track.artist.lowercased().contains(query)
            || track.album.lowercased().contains(query)
            || track.fileName.lowercased().contains(query)
            || track.comment.lowercased().contains(query)
    }

    private func groupKey(for track: Track) -> String {
        groupMode.rawValue + "|" + groupTitle(for: track).lowercased()
    }

    private func groupTitle(for track: Track) -> String {
        switch groupMode {
        case .none:
            return ""
        case .artist:
            return track.artist.isEmpty ? "Без исполнителя" : track.artist
        case .album:
            return track.album.isEmpty ? "Без альбома" : track.album
        case .genre:
            return track.genre.isEmpty ? "Без жанра" : track.genre
        case .year:
            return track.year.isEmpty ? "Без года" : track.year
        case .folder:
            return track.folderName.isEmpty ? "Без папки" : track.folderName
        case .filename:
            if let first = track.fileName.first, first.isLetter {
                return String(first).uppercased()
            }
            if let first = track.fileName.first, first.isNumber {
                return "0–9"
            }
            return "#"
        case .track:
            return GroupMode.trackGroupTitle(for: track.title)
        case .format:
            return track.format.isEmpty ? "Без формата" : track.format.uppercased()
        }
    }

    // MARK: - Столбцы

    /// Видимые столбцы в порядке отображения.
    var orderedVisibleColumns: [String] {
        var order = columnOrder.filter { visibleColumns.contains($0) }
        for id in ColumnSpec.all.map(\.id) where visibleColumns.contains(id) && !order.contains(id) {
            order.append(id)
        }
        return order
    }

    func toggleColumn(_ id: String) {
        if visibleColumns.contains(id) {
            guard visibleColumns.count > 1 else { return }
            visibleColumns.remove(id)
            columnOrder.removeAll { $0 == id }
        } else {
            visibleColumns.insert(id)
            if !columnOrder.contains(id) {
                // Скрытый столбец возвращается на своё место по порядку по умолчанию
                // (например, «Исполнитель» — перед «Треком» и «Названием»).
                let specOrder = ColumnSpec.defaultOrder
                if let specIndex = specOrder.firstIndex(of: id),
                   let nextVisible = specOrder[(specIndex + 1)...].first(where: {
                       visibleColumns.contains($0) && columnOrder.contains($0)
                   }),
                   let position = columnOrder.firstIndex(of: nextVisible) {
                    columnOrder.insert(id, at: position)
                } else {
                    columnOrder.append(id)
                }
            }
        }
    }

    func setColumnOrder(_ ids: [String]) {
        var order = ids.filter { visibleColumns.contains($0) }
        for id in ColumnSpec.all.map(\.id) where visibleColumns.contains(id) && !order.contains(id) {
            order.append(id)
        }
        columnOrder = order
    }

    func setColumnWidth(_ id: String, width: Double) {
        let clamped = max(50, width)
        guard abs((columnWidths[id] ?? 0) - clamped) > 0.5 else { return }
        columnWidths[id] = clamped
    }

    // MARK: - Сортировка

    var sortColumnTitle: String? {
        guard let id = sortColumnID else { return nil }
        return ColumnSpec.spec(id)?.title
    }

    /// Клик по заголовку столбца или выбор столбца в кнопке сортировки:
    /// новый столбец — по возрастанию, повторный клик меняет направление.
    func toggleSort(columnID: String) {
        guard ColumnSpec.spec(columnID) != nil else { return }
        if sortColumnID == columnID {
            sortAscending.toggle()
        } else {
            sortColumnID = columnID
            sortAscending = true
        }
    }

    func setSort(columnID: String, ascending: Bool) {
        guard ColumnSpec.spec(columnID) != nil else { return }
        if sortColumnID == columnID && sortAscending == ascending { return }
        sortColumnID = columnID
        sortAscending = ascending
    }

    func setSortAscending(_ ascending: Bool) {
        guard sortColumnID != nil, sortAscending != ascending else { return }
        sortAscending = ascending
    }

    func clearSort() {
        guard sortColumnID != nil else { return }
        sortColumnID = nil
        sortAscending = true
    }

    func resetColumns() {
        visibleColumns = ColumnSpec.defaultVisible
        columnOrder = ColumnSpec.defaultOrder
    }

    private func normalizeColumnState() {
        var order = columnOrder.filter { ColumnSpec.spec($0) != nil && visibleColumns.contains($0) }
        for id in ColumnSpec.all.map(\.id) where visibleColumns.contains(id) && !order.contains(id) {
            order.append(id)
        }
        columnOrder = order
    }

    // MARK: - Изменение списка

    /// Запрашивает подтверждение удаления выбранных треков.
    func removeSelected() {
        requestDeleteSelected()
    }

    func requestDeleteSelected() {
        guard !selection.isEmpty else { return }
        requestDelete(ids: selection)
    }

    func requestDelete(ids: Set<UUID>) {
        guard let playlistID = currentPlaylistID, !ids.isEmpty else { return }
        let tracks = currentPlaylist?.tracks.filter { ids.contains($0.id) } ?? []
        guard !tracks.isEmpty else { return }
        deleteTracksRequest = DeleteTracksRequest(playlistID: playlistID,
                                                  trackIDs: ids,
                                                  titles: tracks.map(\.title))
    }

    func cancelDeleteTracks() {
        deleteTracksRequest = nil
    }

    func confirmDeleteTracks() {
        guard let request = deleteTracksRequest else { return }
        deleteTracksRequest = nil
        guard let index = playlists.firstIndex(where: { $0.id == request.playlistID }) else { return }
        pushUndo()
        if let currentTrackID, request.trackIDs.contains(currentTrackID) {
            stopPlayback()
        }
        let before = playlists[index].tracks.count
        playlists[index].tracks.removeAll { request.trackIDs.contains($0.id) }
        selection.subtract(request.trackIDs)
        let removed = before - playlists[index].tracks.count
        if removed > 0 {
            status = "Удалено треков: \(removed)"
        }
    }

    func removeTrack(id: UUID) {
        guard let index = currentPlaylistIndex else { return }
        pushUndo()
        if currentTrackID == id {
            stopPlayback()
        }
        playlists[index].tracks.removeAll { $0.id == id }
        selection.remove(id)
    }

    func moveTracks(ids: Set<UUID>, to targetIndex: Int) {
        guard let index = currentPlaylistIndex, !ids.isEmpty else { return }
        let before = playlists[index].tracks.map(\.id)
        var playlist = playlists[index]
        playlist.moveTracks(ids: ids, to: targetIndex)
        guard playlist.tracks.map(\.id) != before else {
            selection = ids
            return
        }
        pushUndo()
        playlists[index] = playlist
        selection = ids
    }

    func moveSelected(by offset: Int) {
        guard let index = currentPlaylistIndex, !selection.isEmpty else { return }
        var tracks = playlists[index].tracks
        guard tracks.count > 1 else { return }
        let before = tracks.map(\.id)
        if offset < 0 {
            for i in 1..<tracks.count where selection.contains(tracks[i].id) && !selection.contains(tracks[i - 1].id) {
                tracks.swapAt(i, i - 1)
            }
        } else if offset > 0 {
            for i in stride(from: tracks.count - 2, through: 0, by: -1)
            where selection.contains(tracks[i].id) && !selection.contains(tracks[i + 1].id) {
                tracks.swapAt(i, i + 1)
            }
        }
        guard tracks.map(\.id) != before else { return }
        pushUndo()
        playlists[index].tracks = tracks
    }

    func saveComment(trackID: UUID, text: String) {
        let cleanText = CommentText.sanitized(text)
        guard let target = track(id: trackID), target.comment != cleanText else {
            closeCommentEditor()
            return
        }
        pushUndo(coalescing: "comment-\(trackID)")
        for pi in playlists.indices {
            if let ti = playlists[pi].tracks.firstIndex(where: { $0.id == trackID }) {
                playlists[pi].tracks[ti].comment = cleanText
            }
        }
        closeCommentEditor()
        status = "Комментарий сохранён"
    }

    func openCommentEditor(for track: Track) {
        if commentEditorWindow == nil {
            commentEditorWindow = CommentEditorWindowController()
        }
        commentEditorWindow?.show(track: track, state: self)
    }

    func closeCommentEditor() {
        commentEditorWindow?.close()
    }

    func openCommentEditorForSelection() {
        guard let id = selection.first, let track = track(id: id) else {
            status = "Выберите трек для редактирования комментария"
            return
        }
        openCommentEditor(for: track)
    }

    // MARK: - Редактор тегов

    func openTagEditorForSelection() {
        guard let id = selection.first, let track = track(id: id) else {
            status = "Выберите трек для редактирования тегов"
            return
        }
        openTagEditor(for: track)
    }

    func openTagEditor(for track: Track) {
        if tagEditorWindow == nil {
            tagEditorWindow = TagEditorWindowController()
        }
        tagEditorWindow?.show(track: track, state: self)
    }

    func closeTagEditor() {
        tagEditorWindow?.close()
    }

    @discardableResult
    func saveTags(trackID: UUID, tags: TrackTags) -> Bool {
        guard let original = track(id: trackID) else { return false }
        var clean = tags.trimmed()
        clean.comment = CommentText.sanitized(clean.comment)
        do {
            try TagIO.write(clean, to: original.url)
        } catch {
            presentError("Не удалось сохранить теги", error.localizedDescription)
            return false
        }
        pushUndo(coalescing: "tags-\(trackID)")
        let fallbackTitle = original.url.deletingPathExtension().lastPathComponent
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices {
                let candidate = playlists[pi].tracks[ti]
                guard candidate.id == trackID || candidate.path == original.path else { continue }
                playlists[pi].tracks[ti].title = clean.title.isEmpty ? fallbackTitle : clean.title
                playlists[pi].tracks[ti].artist = clean.artist
                playlists[pi].tracks[ti].album = clean.album
                playlists[pi].tracks[ti].genre = clean.genre
                playlists[pi].tracks[ti].year = clean.year
                playlists[pi].tracks[ti].trackNumber = clean.trackNumber
                playlists[pi].tracks[ti].comment = clean.comment
            }
        }
        if currentTrackID == trackID {
            updateNowPlaying()
        }
        status = "Теги сохранены: \(original.fileName)"
        return true
    }

    // MARK: - Воспроизведение

    var selectedTrack: Track? {
        guard let playlist = currentPlaylist else { return nil }
        return playlist.tracks.first { selection.contains($0.id) }
    }

    func playSelectedOrToggle() {
        // Пробел и кнопка Play всегда запускают выделенный трек:
        // если выделен другой трек — начинаем его, даже если текущий на паузе;
        // если выделен текущий — переключаем паузу/воспроизведение.
        if let track = selectedTrack {
            if currentTrackID == track.id, player.hasTrack {
                togglePlayPause()
            } else {
                play(track: track)
            }
            return
        }
        if player.hasTrack {
            togglePlayPause()
        } else if let playlist = currentPlaylist,
                  let firstIndex = playbackOrderIndices(in: playlist.tracks).first {
            play(track: playlist.tracks[firstIndex])
        }
    }

    func play(track: Track,
              startAt: Double? = nil,
              countPlay: Bool = true) {
        do {
            try player.load(url: track.url,
                            startAt: startAt ?? track.startOffset,
                            startOffset: track.startOffset,
                            endOffset: track.endOffset,
                            fadeIn: track.fadeIn,
                            fadeOut: track.fadeOut,
                            noiseReduction: track.noiseReduction,
                            noiseReductionIntensity: track.noiseReductionIntensity)
        } catch {
            presentError("Не удалось воспроизвести", "\(track.title)\n\(error.localizedDescription)")
            return
        }
        currentTrackID = track.id
        player.trackGain = track.gain
        focusNextTrack(after: track.id)
        if countPlay { incrementPlayCount(track.id) }
        player.play()
        updateNowPlaying()
    }

    /// Следующий видимый трек после указанного (для перевода фокуса при проигрывании).
    func nextFocusTrackID(after id: UUID) -> UUID? {
        guard let playlist = currentPlaylist else { return nil }
        let visible = rows().compactMap { row -> UUID? in
            guard case .track(let index) = row, index < playlist.tracks.count else { return nil }
            return playlist.tracks[index].id
        }
        if let position = visible.firstIndex(of: id), position + 1 < visible.count {
            return visible[position + 1]
        }
        if let index = playlist.tracks.firstIndex(where: { $0.id == id }),
           index + 1 < playlist.tracks.count {
            return playlist.tracks[index + 1].id
        }
        return nil
    }

    private func focusNextTrack(after id: UUID) {
        if selectNextOnPlayEnabled {
            let targetID = nextFocusTrackID(after: id) ?? id
            autoFocusedSelectionID = targetID
            selection = [targetID]
        } else {
            autoFocusedSelectionID = id
            if selection != [id] {
                selection = [id]
            }
        }
        tableFocusToken += 1
    }

    /// Трек, к которому относится поле «Индивидуальная громкость»:
    /// играющий (если фокус лишь автоматически перешёл на следующий),
    /// иначе выбранный, иначе текущий.
    var individualVolumeTrack: Track? {
        if let autoFocusedSelectionID,
           selection == [autoFocusedSelectionID],
           let current = currentTrack {
            return current
        }
        return selectedTrack ?? currentTrack
    }

    func setIndividualVolume(percent: Int, for trackID: UUID) {
        let clamped = min(max(percent, 0), 500)
        let gain = Double(clamped) / 100.0
        if let existing = track(id: trackID), abs(existing.gain - gain) < 0.0001 {
            return
        }
        pushUndo(coalescing: "gain-\(trackID)")
        var found = false
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices where playlists[pi].tracks[ti].id == trackID {
                playlists[pi].tracks[ti].gain = gain
                found = true
            }
        }
        if currentTrackID == trackID {
            player.trackGain = gain
        }
        if found, let target = track(id: trackID) {
            status = "Индивидуальная громкость «\(target.title)»: \(clamped)%"
        }
    }

    func setNoiseReduction(_ enabled: Bool, for trackID: UUID) {
        if let existing = track(id: trackID), existing.noiseReduction == enabled {
            return
        }
        pushUndo(coalescing: "noise-\(trackID)")
        var found = false
        var intensity = 0.5
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices where playlists[pi].tracks[ti].id == trackID {
                playlists[pi].tracks[ti].noiseReduction = enabled
                intensity = playlists[pi].tracks[ti].noiseReductionIntensity
                found = true
            }
        }
        if currentTrackID == trackID {
            player.updateNoiseReduction(enabled, intensity: intensity)
        }
        if found, let target = track(id: trackID) {
            let percent = Int((intensity * 100).rounded())
            status = enabled
                ? "Шумодав «\(target.title)»: \(percent)%"
                : "Шумодав «\(target.title)»: выключен"
        }
    }

    func setNoiseReductionIntensity(_ intensity: Double, for trackID: UUID) {
        let clamped = Self.roundedPercent(min(max(intensity, 0), 1))
        if let existing = track(id: trackID),
           abs(existing.noiseReductionIntensity - clamped) < 0.0001 {
            return
        }
        pushUndo(coalescing: "noise-\(trackID)")
        var found = false
        var enabled = false
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices where playlists[pi].tracks[ti].id == trackID {
                playlists[pi].tracks[ti].noiseReductionIntensity = clamped
                enabled = playlists[pi].tracks[ti].noiseReduction
                found = true
            }
        }
        if currentTrackID == trackID {
            player.updateNoiseReduction(enabled, intensity: clamped)
        }
        if found, let target = track(id: trackID) {
            status = "Шумодав «\(target.title)»: \(Int((clamped * 100).rounded()))%"
        }
    }

    private static func roundedPercent(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    func setIndividualOffsets(startOffset: Double, endOffset: Double, for trackID: UUID) {
        let start = Self.roundedMilliseconds(max(startOffset, 0))
        let end = Self.roundedMilliseconds(max(endOffset, 0))
        if let existing = track(id: trackID),
           abs(existing.startOffset - start) < 0.000001,
           abs(existing.endOffset - end) < 0.000001 {
            return
        }
        pushUndo(coalescing: "offsets-\(trackID)")
        var found = false
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices where playlists[pi].tracks[ti].id == trackID {
                playlists[pi].tracks[ti].startOffset = start
                playlists[pi].tracks[ti].endOffset = end
                found = true
            }
        }
        if currentTrackID == trackID {
            player.updateOffsets(startOffset: start, endOffset: end)
        }
        if found, let target = track(id: trackID) {
            status = "Отступы «\(target.title)»: \(Format.seconds(start)) с / \(Format.seconds(end)) с"
        }
    }

    private static func roundedMilliseconds(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }

    /// Индивидуальные галочки затухания для трека: начало (fade-in) и
    /// окончание по отступу/концу трека (fade-out). Сохраняются в плейлисте.
    func setTrackFades(fadeIn: Bool, fadeOut: Bool, for trackID: UUID) {
        if let existing = track(id: trackID),
           existing.fadeIn == fadeIn && existing.fadeOut == fadeOut {
            return
        }
        pushUndo(coalescing: "fades-\(trackID)")
        var found = false
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices where playlists[pi].tracks[ti].id == trackID {
                playlists[pi].tracks[ti].fadeIn = fadeIn
                playlists[pi].tracks[ti].fadeOut = fadeOut
                found = true
            }
        }
        if currentTrackID == trackID {
            player.updateFades(fadeIn: fadeIn, fadeOut: fadeOut)
        }
        if found, let target = track(id: trackID) {
            status = "Затухание «\(target.title)»: начало \(fadeIn ? "вкл" : "выкл"), конец \(fadeOut ? "вкл" : "выкл")"
        }
    }

    /// Индивидуальная галочка «повторять трек до стопа».
    func setRepeatUntilStop(_ enabled: Bool, for trackID: UUID) {
        if let existing = track(id: trackID), existing.repeatUntilStop == enabled {
            return
        }
        pushUndo(coalescing: "repeat-until-stop-\(trackID)")
        var found = false
        for pi in playlists.indices {
            for ti in playlists[pi].tracks.indices where playlists[pi].tracks[ti].id == trackID {
                playlists[pi].tracks[ti].repeatUntilStop = enabled
                found = true
            }
        }
        if found, let target = track(id: trackID) {
            status = "Повтор трека «\(target.title)» до стопа: \(enabled ? "вкл" : "выкл")"
        }
    }

    /// Общая настройка интенсивности затухания при остановке (0...5).
    func setStopFadeIntensity(_ value: Double) {
        let clamped = Self.roundedTenth(min(max(value, 0), 5))
        guard abs(clamped - stopFadeIntensity) > 0.0001 else { return }
        stopFadeIntensity = clamped
    }

    func togglePlayPause() {
        guard player.hasTrack else {
            playSelectedOrToggle()
            return
        }
        if player.isPlaying {
            player.pause()
        } else {
            player.play()
            if let id = currentTrackID { focusNextTrack(after: id) }
        }
        updateNowPlaying()
    }

    func pausePlayback() {
        player.pause()
        updateNowPlaying()
    }

    func resumePlayback() {
        if player.hasTrack {
            player.play()
            if let id = currentTrackID { focusNextTrack(after: id) }
            updateNowPlaying()
        } else {
            playSelectedOrToggle()
        }
    }

    func stopPlayback() {
        player.stop()
        currentTrackID = nil
        updateNowPlaying()
    }

    /// Остановка по действию пользователя: кнопка Стоп, клавиша S,
    /// пункт меню или медиаклавиша. Все они проходят один и тот же путь.
    func stopFromUserAction() {
        stopPlayback()
        status = "Остановлено"
    }

    func next(manual: Bool = false) {
        guard let playlist = currentPlaylist, !playlist.tracks.isEmpty else { return }

        if !manual, repeatMode == .one {
            replayCurrent()
            return
        }
        let order = playbackOrderIndices(in: playlist.tracks)
        guard !order.isEmpty else { return }
        guard let currentID = currentTrackID,
              let position = order.firstIndex(where: { playlist.tracks[$0].id == currentID }) else {
            play(track: playlist.tracks[order[0]])
            return
        }

        var nextPosition: Int?
        if shuffle, order.count > 1 {
            var candidate = position
            while candidate == position {
                candidate = Int.random(in: 0..<order.count)
            }
            nextPosition = candidate
        } else if position + 1 < order.count {
            nextPosition = position + 1
        } else if manual || repeatMode == .all {
            nextPosition = 0
        }

        if let nextPosition {
            play(track: playlist.tracks[order[nextPosition]])
        } else {
            stopPlayback()
        }
    }

    func previous(manual: Bool = false) {
        guard let playlist = currentPlaylist, !playlist.tracks.isEmpty else { return }
        if player.currentTime > 3, !manual {
            player.seek(to: 0)
            updateNowPlaying()
            return
        }
        let order = playbackOrderIndices(in: playlist.tracks)
        guard !order.isEmpty else { return }
        guard let currentID = currentTrackID,
              let position = order.firstIndex(where: { playlist.tracks[$0].id == currentID }) else {
            play(track: playlist.tracks[order[0]])
            return
        }
        if position > 0 {
            play(track: playlist.tracks[order[position - 1]])
        } else if repeatMode == .all || manual {
            play(track: playlist.tracks[order[order.count - 1]])
        } else {
            player.seek(to: 0)
            updateNowPlaying()
        }
    }

    private func replayCurrent() {
        player.seek(to: 0)
        player.play()
        if let id = currentTrackID { focusNextTrack(after: id) }
        updateNowPlaying()
    }

    private func trackDidFinish() {
        if let current = currentTrack, current.repeatUntilStop {
            replayCurrent()
            return
        }
        if repeatMode == .one {
            replayCurrent()
            return
        }
        if stopAfterCurrentEnabled {
            stopPlayback()
            status = "Остановлено после текущего трека"
            return
        }
        guard playNextEnabled else {
            status = "Трек завершён"
            return
        }
        next(manual: false)
    }

    func seek(by delta: Double) {
        player.seek(by: delta)
        updateNowPlaying()
    }

    func seek(to time: Double) {
        player.seek(to: time)
        updateNowPlaying()
    }

    func togglePlaybackRate(_ rate: Double) {
        if abs(player.playbackRate - rate) < 0.001 {
            player.playbackRate = 1.0
            status = "Скорость воспроизведения: обычная"
        } else {
            player.playbackRate = rate
            let label = rate == rate.rounded() ? "\(Int(rate))" : String(format: "%.1f", rate)
            status = "Скорость воспроизведения: ×\(label)"
        }
    }

    func setVolume(_ value: Double, animated: Bool = true) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        if clamped > 0 { lastVolume = clamped }
        if !animated || abs(clamped - appliedVolume) < 0.0005 {
            stopVolumeTimer()
            appliedVolume = clamped
            applyVolume(clamped)
        } else {
            startVolumeTimer()
        }
    }

    private func startVolumeTimer() {
        guard volumeTimer == nil else { return }
        lastVolumeTick = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepVolume()
        }
        RunLoop.main.add(timer, forMode: .common)
        volumeTimer = timer
    }

    private func stopVolumeTimer() {
        volumeTimer?.invalidate()
        volumeTimer = nil
        lastVolumeTick = nil
    }

    private func stepVolume() {
        let now = Date()
        let dt = min(max(now.timeIntervalSince(lastVolumeTick ?? now), 1.0 / 240.0), 0.05)
        lastVolumeTick = now
        let diff = volume - appliedVolume
        let maxStep = Self.volumeSlewRate * dt
        if abs(diff) <= maxStep {
            appliedVolume = volume
            stopVolumeTimer()
        } else {
            appliedVolume += diff > 0 ? maxStep : -maxStep
        }
        applyVolume(appliedVolume)
    }

    private func applyVolume(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        if SystemVolume.shared.writeVolume(clamped) {
            usesSystemVolume = true
            if player.volume != 1.0 { player.volume = 1.0 }
            let now = Date()
            recentSystemWrites.append((clamped, now))
            recentSystemWrites.removeAll { now.timeIntervalSince($0.date) > 0.35 }
        } else {
            usesSystemVolume = false
            player.volume = clamped
        }
    }

    private func systemVolumeDidChange(_ newValue: Double?) {
        guard let newValue else { return }
        let clamped = min(max(newValue, 0), 1)
        let now = Date()
        recentSystemWrites.removeAll { now.timeIntervalSince($0.date) > 0.35 }
        // Эхо от наших собственных плавных записей системной громкости.
        if recentSystemWrites.contains(where: { abs($0.value - clamped) < 0.01 }) {
            return
        }
        stopVolumeTimer()
        appliedVolume = clamped
        if abs(clamped - volume) > 0.0005 {
            volume = clamped
            if clamped > 0 { lastVolume = clamped }
        }
        usesSystemVolume = true
        if player.volume != 1.0 {
            player.volume = 1.0
        }
    }

    func toggleMute() {
        if volume > 0 {
            lastVolume = volume
            setVolume(0)
        } else {
            setVolume(lastVolume > 0 ? lastVolume : 0.8)
        }
    }

    func toggleRepeatAll() {
        repeatMode = repeatMode == .all ? .off : .all
    }

    func toggleRepeatOne() {
        repeatMode = repeatMode == .one ? .off : .one
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    func togglePlayNext() {
        playNextEnabled.toggle()
    }

    func toggleStopAfterCurrent() {
        stopAfterCurrentEnabled.toggle()
    }

    func toggleSelectNextOnPlay() {
        selectNextOnPlayEnabled.toggle()
    }

    func toggleShuffle() {
        shuffle.toggle()
    }

    private func incrementPlayCount(_ id: UUID) {
        for pi in playlists.indices {
            if let ti = playlists[pi].tracks.firstIndex(where: { $0.id == id }) {
                playlists[pi].tracks[ti].playCount += 1
                playlists[pi].tracks[ti].lastPlayed = Date()
            }
        }
    }

    func updateNowPlaying() {
        mediaKeys?.refresh()
    }

    // MARK: - Горячие клавиши

    @discardableResult
    func handleHotkey(_ action: HotkeyAction) -> Bool {
        switch action {
        case .playPause: playSelectedOrToggle()
        case .stop: stopFromUserAction()
        case .nextTrack: next(manual: true)
        case .previousTrack: previous(manual: true)
        case .volumeUp: setVolume(volume + 0.05)
        case .volumeDown: setVolume(volume - 0.05)
        case .mute: toggleMute()
        case .seekForward: seek(by: 5)
        case .seekBackward: seek(by: -5)
        case .repeatAll: toggleRepeatAll()
        case .repeatOne: toggleRepeatOne()
        case .shuffle: toggleShuffle()
        case .renamePlaylist: renameToken += 1
        case .newPlaylist: addPlaylist()
        case .addFiles: openFilesPanel()
        case .exportPlaylist: exportCurrent(as: .m3u8)
        case .focusSearch: searchFocusToken += 1
        case .editComment: openCommentEditorForSelection()
        case .editTag: openTagEditorForSelection()
        case .undo: undo()
        case .deleteTrack: requestDeleteSelected()
        case .moveUp: moveSelected(by: -1)
        case .moveDown: moveSelected(by: 1)
        }
        return true
    }

    // MARK: - Экспорт

    func exportCurrent(as format: ExportFormat) {
        guard let playlist = currentPlaylist else { return }
        let panel = NSSavePanel()
        panel.title = "Экспорт плейлиста"
        panel.prompt = "Экспортировать"
        panel.nameFieldStringValue = sanitizedFileName(playlist.name) + "." + format.ext
        if let type = UTType(filenameExtension: format.ext) {
            panel.allowedContentTypes = [type]
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Exporter.data(for: playlist, format: format).write(to: url)
            status = "Экспортировано: \(url.lastPathComponent)"
        } catch {
            presentError("Не удалось экспортировать", error.localizedDescription)
        }
    }

    private func sanitizedFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "playlist" : trimmed
        return base.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }

    // MARK: - Сохранение состояния

    private struct Persisted: Codable {
        var playlists: [Playlist]
        var currentPlaylistID: UUID?
        var volume: Double
        var repeatMode: RepeatMode
        var shuffle: Bool
        var playNext: Bool?
        var stopAfterCurrent: Bool?
        var selectNextOnPlay: Bool?
        var stopFadeIntensity: Double?
        var groupMode: GroupMode
        var visibleColumns: [String]
        var columnOrder: [String]?
        var columnWidths: [String: Double]?
        var columnDefaultsVersion: Int?
        var collapsedGroups: [String]
        var sortColumn: String?
        var sortAscending: Bool?
        var currentTrackID: UUID?
        var currentTime: Double
    }

    // MARK: - Миграция со старого имени megamp (сборки 85–89)
    // Блок миграции оставлен в сборках 85–89 включительно. После сборки 89
    // миграцию можно закомментировать: данные пользователей уже перенесены.

    nonisolated static let legacyMigrationFirstBuild = 85
    nonisolated static let legacyMigrationLastBuild = 89
    nonisolated private static let legacyAppSupportName = "megamp"

    nonisolated static var isSelfTestProcess: Bool {
        CommandLine.arguments.contains("--selftest")
    }

    nonisolated static var buildNumber: Int {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            return Int(raw) ?? 0
        }
        if let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? NSNumber {
            return number.intValue
        }
        return 0
    }

    nonisolated private static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("theatramp", isDirectory: true)
    }

    nonisolated private static var legacySupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent(legacyAppSupportName, isDirectory: true)
    }

    /// Аккуратно копирует данные из Application Support/megamp в
    /// Application Support/theatramp: старая папка не изменяется и не удаляется,
    /// существующие новые файлы не перезаписываются, а state.json пишется
    /// последним и атомарно. Активна только в сборках 85–89.
    @discardableResult
    nonisolated static func migrateLegacySupportIfNeeded(
        standardDirectory: URL = AppState.supportDirectory,
        legacyDirectory: URL = AppState.legacySupportDirectory,
        buildNumber: Int = AppState.buildNumber,
        fileManager: FileManager = .default
    ) -> Bool {
        guard buildNumber >= legacyMigrationFirstBuild,
              buildNumber <= legacyMigrationLastBuild else { return false }
        let oldState = legacyDirectory.appendingPathComponent("state.json")
        let newState = standardDirectory.appendingPathComponent("state.json")
        guard fileManager.fileExists(atPath: oldState.path),
              !fileManager.fileExists(atPath: newState.path) else { return false }
        let oldPath = legacyDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let newPath = standardDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        guard oldPath != newPath else { return false }

        func copyMissingTree(from source: URL, to destination: URL) throws {
            let items = try fileManager.contentsOfDirectory(
                at: source,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
            for item in items {
                // state.json копируем последним, чтобы при сбое миграция
                // повторилась при следующем запуске.
                if item.lastPathComponent == "state.json" { continue }
                let target = destination.appendingPathComponent(item.lastPathComponent)
                let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if fileManager.fileExists(atPath: target.path) {
                    if isDirectory {
                        try copyMissingTree(from: item, to: target)
                    }
                    continue
                }
                if isDirectory {
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                    try copyMissingTree(from: item, to: target)
                } else {
                    try fileManager.copyItem(at: item, to: target)
                }
            }
        }

        do {
            try fileManager.createDirectory(at: standardDirectory, withIntermediateDirectories: true)
            try copyMissingTree(from: legacyDirectory, to: standardDirectory)
            let data = try Data(contentsOf: oldState)
            try data.write(to: newState, options: .atomic)
            return true
        } catch {
            fputs("theatramp: не удалось перенести старые данные megamp: \(error)\n", stderr)
            return false
        }
    }

    /// Папка, в которой лежит сама программа (.app), либо папка исполняемого файла.
    nonisolated private static func appFolderURL() -> URL? {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        if bundleURL.pathExtension.lowercased() == "app" {
            return bundleURL.deletingLastPathComponent()
        }
        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        var folder = executableURL.deletingLastPathComponent()
        if folder.lastPathComponent == "MacOS" {
            let contents = folder.deletingLastPathComponent()
            if contents.lastPathComponent == "Contents" {
                let app = contents.deletingLastPathComponent()
                if app.pathExtension.lowercased() == "app" {
                    return app.deletingLastPathComponent()
                }
            }
        }
        return folder
    }

    /// Ищет state.json в папке запуска, затем в папке программы, затем
    /// в стандартной папке Application Support/theatramp.
    nonisolated static func resolveStateFileURL(launchDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath,
                                                                           isDirectory: true),
                                                appDirectory: URL? = AppState.appFolderURL(),
                                                standardDirectory: URL = AppState.supportDirectory) -> URL {
        let fm = FileManager.default
        let launchCandidate = launchDirectory.appendingPathComponent("state.json")
        if fm.fileExists(atPath: launchCandidate.path) {
            return launchCandidate
        }
        if let appDirectory {
            let appCandidate = appDirectory.appendingPathComponent("state.json")
            if fm.fileExists(atPath: appCandidate.path) {
                return appCandidate
            }
        }
        return standardDirectory.appendingPathComponent("state.json")
    }

    /// Расположение файла настроек. Если рядом с программой (или в папке
    /// запуска) есть state.json — используется он, иначе стандартный путь.
    nonisolated private static let stateURL: URL = {
        // Миграция выполняется до первого чтения стандартного state.json
        // и не запускается во время встроенного self-test.
        // MIGRATION(megamp -> theatramp): сборки 85–89.
        if !isSelfTestProcess {
            migrateLegacySupportIfNeeded()
        }
        return resolveStateFileURL()
    }()

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateURL),
              let saved = try? JSONDecoder().decode(Persisted.self, from: data) else {
            return
        }
        let stateDirectory = Self.stateURL.deletingLastPathComponent()
        playlists = saved.playlists.map { playlist in
            var copy = playlist
            copy.tracks = playlist.tracks.map { track in
                var resolved = track
                resolved.path = track.resolvedPath(relativeTo: stateDirectory)
                return resolved
            }
            return copy
        }
        currentPlaylistID = saved.currentPlaylistID
        volume = min(max(saved.volume, 0), 1)
        repeatMode = saved.repeatMode
        shuffle = saved.shuffle
        playNextEnabled = saved.playNext ?? true
        stopAfterCurrentEnabled = saved.stopAfterCurrent ?? Self.defaultStopAfterCurrent
        selectNextOnPlayEnabled = saved.selectNextOnPlay ?? Self.defaultSelectNextOnPlay
        stopFadeIntensity = Self.roundedTenth(min(max(saved.stopFadeIntensity ?? 1.0, 0), 5))
        player.stopFadeIntensity = stopFadeIntensity
        groupMode = saved.groupMode
        if (saved.columnDefaultsVersion ?? 1) < Self.columnDefaultsVersion {
            // Однократно применяем новый набор столбцов по умолчанию.
            visibleColumns = ColumnSpec.defaultVisible
            columnOrder = ColumnSpec.defaultOrder
        } else {
            visibleColumns = Set(saved.visibleColumns)
            columnOrder = saved.columnOrder ?? ColumnSpec.defaultOrder
        }
        columnWidths = saved.columnWidths ?? [:]
        collapsedGroups = Set(saved.collapsedGroups)
        if let savedSort = saved.sortColumn, ColumnSpec.spec(savedSort) != nil {
            sortColumnID = savedSort
        } else {
            sortColumnID = nil
        }
        sortAscending = saved.sortAscending ?? true
        currentTrackID = saved.currentTrackID
        savedCurrentTime = saved.currentTime
    }

    private func restoreCurrentTrack() {
        guard let id = currentTrackID, let track = track(id: id) else {
            currentTrackID = nil
            return
        }
        do {
            try player.load(url: track.url,
                            startAt: savedCurrentTime,
                            startOffset: track.startOffset,
                            endOffset: track.endOffset,
                            fadeIn: track.fadeIn,
                            fadeOut: track.fadeOut,
                            noiseReduction: track.noiseReduction,
                            noiseReductionIntensity: track.noiseReductionIntensity)
            player.trackGain = track.gain
        } catch {
            currentTrackID = nil
        }
    }

    func saveNow() {
        guard !isSelfTestRun else { return }
        let stateDirectory = Self.stateURL.deletingLastPathComponent()
        let portablePlaylists = playlists.map { playlist in
            var copy = playlist
            copy.tracks = playlist.tracks.map { track in
                var portable = track
                portable.path = track.pathRelativeToDirectory(stateDirectory)
                return portable
            }
            return copy
        }
        let persisted = Persisted(
            playlists: portablePlaylists,
            currentPlaylistID: currentPlaylistID,
            volume: volume,
            repeatMode: repeatMode,
            shuffle: shuffle,
            playNext: playNextEnabled,
            stopAfterCurrent: stopAfterCurrentEnabled,
            selectNextOnPlay: selectNextOnPlayEnabled,
            stopFadeIntensity: stopFadeIntensity,
            groupMode: groupMode,
            visibleColumns: Array(visibleColumns),
            columnOrder: orderedVisibleColumns,
            columnWidths: columnWidths,
            columnDefaultsVersion: Self.columnDefaultsVersion,
            collapsedGroups: Array(collapsedGroups),
            sortColumn: sortColumnID,
            sortAscending: sortAscending,
            currentTrackID: currentTrackID,
            currentTime: player.currentTime
        )
        do {
            try FileManager.default.createDirectory(at: stateDirectory,
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(persisted)
            try data.write(to: Self.stateURL, options: .atomic)
        } catch {
            // тихо игнорируем ошибки сохранения
        }
    }

    // MARK: - Ошибки

    func presentError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
