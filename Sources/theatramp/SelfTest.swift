import Foundation
import AppKit
import SwiftUI

/// Встроенные проверки логики. Запуск: theatramp --selftest
enum SelfTest {
    @MainActor
    static func run() -> Never {
        var failures = 0
        func check(_ condition: Bool, _ name: String) {
            print((condition ? "OK   " : "FAIL ") + name)
            if !condition { failures += 1 }
        }

        func track(_ title: String) -> Track {
            Track(path: "/tmp/\(title).mp3", title: title, fileName: "\(title).mp3")
        }

        var playlist = Playlist(name: "t", tracks: [track("a"), track("b"), track("c")])
        playlist.moveTracks(ids: [playlist.tracks[2].id], to: 0)
        check(playlist.tracks.map(\.title) == ["c", "a", "b"], "перемещение в начало")

        playlist = Playlist(name: "t", tracks: [track("a"), track("b"), track("c")])
        playlist.moveTracks(ids: [playlist.tracks[0].id], to: 3)
        check(playlist.tracks.map(\.title) == ["b", "c", "a"], "перемещение в конец")

        playlist = Playlist(name: "t", tracks: [track("a"), track("b"), track("c")])
        let ids: Set<UUID> = [playlist.tracks[0].id, playlist.tracks[2].id]
        playlist.moveTracks(ids: ids, to: 1)
        check(playlist.tracks.map(\.title) == ["a", "c", "b"], "групповое перемещение")

        playlist = Playlist(name: "t", tracks: [track("a"), track("b"), track("c")])
        playlist.moveTracks(ids: [playlist.tracks[1].id], to: 2)
        check(playlist.tracks.map(\.title) == ["a", "b", "c"], "перемещение на своё место")

        let sample = Playlist(name: "Тест & <x>", tracks: [
            Track(path: "/tmp/a & b.mp3", title: "A \"song\"", artist: "B",
                  album: "Alb", genre: "Rock", year: "2020", fileName: "a.mp3",
                  format: "MP3", duration: 61, bitrate: 320, sampleRate: 44100,
                  fileSize: 1234567)
        ])
        let m3u = String(data: Exporter.data(for: sample, format: .m3u8), encoding: .utf8) ?? ""
        check(m3u.hasPrefix("#EXTM3U"), "M3U8 заголовок")
        check(m3u.contains("/tmp/a & b.mp3"), "M3U8 путь")
        let xspf = String(data: Exporter.data(for: sample, format: .xspf), encoding: .utf8) ?? ""
        check(xspf.contains("Тест &amp; &lt;x&gt;"), "XSPF экранирование")
        let csv = String(data: Exporter.data(for: sample, format: .csv), encoding: .utf8) ?? ""
        check(csv.contains("\"A \"\"song\"\"\""), "CSV кавычки")
        let json = Exporter.data(for: sample, format: .json)
        check((try? JSONSerialization.jsonObject(with: json)) != nil, "JSON валиден")

        check(Hotkey.make(49, [], "Space").display == "Space", "подпись Space")
        check(Hotkey.make(15, [.command, .shift], "R").display == "⇧⌘R", "подпись ⇧⌘R")
        check(Hotkey.defaults[.editTag]?.display == "⌘T", "горячая клавиша редактора тегов")
        check(Hotkey.defaults[.undo]?.display == "⌘Z", "горячая клавиша отмены ⌘Z")
        check(ColumnSpec.defaultOrder.starts(with: ["comment", "artist", "trackNumber", "title", "duration", "fileName"]),
              "порядок столбцов по умолчанию: комментарий, исполнитель, трек, название, время, имя файла")
        check(ColumnSpec.defaultVisible == ["comment", "trackNumber", "title", "duration", "fileName"],
              "столбцы по умолчанию: комментарий, трек, название, время, имя файла")
        check(ColumnSpec.defaultVisible.contains("comment")
                && ColumnSpec.defaultVisible.contains("trackNumber")
                && ColumnSpec.defaultVisible.contains("title")
                && ColumnSpec.defaultVisible.contains("duration")
                && ColumnSpec.defaultVisible.contains("fileName")
                && !ColumnSpec.defaultVisible.contains("artist")
                && ColumnSpec.all.count == 17,
              "исполнитель добавлен, но скрыт по умолчанию")
        check(AppState.defaultStopAfterCurrent == true && AppState.defaultSelectNextOnPlay == false,
              "галочки по умолчанию: останов после текущего включена, выделять след выключена")
        let savedStopAfter = AppState.shared.stopAfterCurrentEnabled
        let savedSelectNext = AppState.shared.selectNextOnPlayEnabled
        AppState.shared.toggleStopAfterCurrent()
        AppState.shared.toggleSelectNextOnPlay()
        check(AppState.shared.stopAfterCurrentEnabled == !savedStopAfter
                && AppState.shared.selectNextOnPlayEnabled == !savedSelectNext,
              "переключатели «Останов. после текущ» и «Выделять след»")
        AppState.shared.stopAfterCurrentEnabled = savedStopAfter
        AppState.shared.selectNextOnPlayEnabled = savedSelectNext
        check(Hotkey.defaults[.playPause]?.display == "Space"
                && Hotkey.defaults[.stop]?.display == "S",
              "по умолчанию Space — пауза / продолжить, S — остановить трек")
        check(HotkeyAction.playPause.title == "Пауза / продолжить"
                && HotkeyAction.stop.title == "Остановить трек",
              "подписи действий: Space — пауза, S — остановка трека")
        check(OffsetField.replacingYuWithDot("1ю25") == "1.25"
                && OffsetField.replacingYuWithDot("0Ю5") == "0.5",
              "буква ю в поле отступа заменяется на точку")
        check(Hotkey.defaults[.shuffle]?.display == "⇧S"
                && Hotkey.defaults[.shuffle] != Hotkey.defaults[.stop],
              "перемешивание переназначено без конфликта с остановкой")
        let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        if displayName != nil {
            check(displayName == "Театральный проигрыватель", "название приложения")
        }
        check(Format.playbackTime(0) == "0:00.000" && Format.playbackTime(75.1234) == "1:15.123"
                && Format.playbackTime(3661) == "1:01:01.000", "формат времени перемотки")
        check(GroupMode.trackGroupTitle(for: "01 Музыка для Рождества") == "М"
                && GroupMode.trackGroupTitle(for: "2. Будильник") == "Б"
                && GroupMode.trackGroupTitle(for: "11 2 волшебный звук") == "В"
                && GroupMode.trackGroupTitle(for: "30 crazy_frog") == "C"
                && GroupMode.trackGroupTitle(for: "01 Happy New Year") == "H"
                && GroupMode.trackGroupTitle(for: "2001: Космическая одиссея") == "К"
                && GroupMode.trackGroupTitle(for: "") == "#",
              "группировка по треку без номера в начале")

        // Сортировка таблицы по имени файла с числовыми префиксами
        check({
            let names = [
                "10 трек.mp3", "2 Будильник.mp3", "1.2 Снегурочка.mp3",
                "11 Волшебный.mp3", "1.1 Три коня.mp3", "3 Частушки.mp3",
                "13.10.mp3", "13.2.mp3",
            ]
            let sorted = names.sorted {
                TrackSorting.naturalCompare($0, $1) == .orderedAscending
            }
            return sorted == [
                "1.1 Три коня.mp3", "1.2 Снегурочка.mp3", "2 Будильник.mp3",
                "3 Частушки.mp3", "10 трек.mp3", "11 Волшебный.mp3",
                "13.2.mp3", "13.10.mp3",
            ]
        }(), "натуральное сравнение имён файлов с цифрами")

        do {
            let savedPlaylists = AppState.shared.playlists
            let savedPlaylistID = AppState.shared.currentPlaylistID
            let savedSearch = AppState.shared.search
            let savedGroupMode = AppState.shared.groupMode
            let savedSortColumn = AppState.shared.sortColumnID
            let savedSortAscending = AppState.shared.sortAscending
            defer {
                AppState.shared.playlists = savedPlaylists
                AppState.shared.currentPlaylistID = savedPlaylistID
                AppState.shared.search = savedSearch
                AppState.shared.groupMode = savedGroupMode
                AppState.shared.sortColumnID = savedSortColumn
                AppState.shared.sortAscending = savedSortAscending
            }

            func rowIndices(_ rows: [Row]) -> [Int] {
                rows.compactMap { row in
                    if case .track(let index) = row { return index }
                    return nil
                }
            }

            let sortNames = [
                "10 трек.mp3", "2 Будильник.mp3", "1.2 Снегурочка.mp3",
                "11 Волшебный.mp3", "1.1 Три коня.mp3", "3 Частушки.mp3",
            ]
            let sortTracks = sortNames.map { name in
                Track(path: "/tmp/\(name)", title: name, fileName: name)
            }
            let sortPlaylist = Playlist(name: "sort", tracks: sortTracks)
            AppState.shared.playlists = [sortPlaylist]
            AppState.shared.currentPlaylistID = sortPlaylist.id
            AppState.shared.search = ""
            AppState.shared.groupMode = .none
            AppState.shared.clearSort()
            check(rowIndices(AppState.shared.rows()) == [0, 1, 2, 3, 4, 5],
                  "без сортировки строки идут в порядке плейлиста")
            AppState.shared.toggleSort(columnID: "fileName")
            check(AppState.shared.sortColumnID == "fileName" && AppState.shared.sortAscending
                    && rowIndices(AppState.shared.rows()) == [4, 2, 1, 5, 0, 3],
                  "сортировка по имени файла по возрастанию (числовые префиксы)")
            check(AppState.shared.playbackOrderIndices(in: sortTracks) == [4, 2, 1, 5, 0, 3],
                  "порядок воспроизведения учитывает сортировку")
            AppState.shared.toggleSort(columnID: "fileName")
            check(!AppState.shared.sortAscending
                    && rowIndices(AppState.shared.rows()) == [3, 0, 5, 1, 2, 4],
                  "повторный клик по столбцу — сортировка по убыванию")
            AppState.shared.setSort(columnID: "title", ascending: true)
            check(AppState.shared.sortColumnID == "title" && AppState.shared.sortAscending,
                  "выбор столбца в кнопке сортировки")
            AppState.shared.setSortAscending(false)
            check(!AppState.shared.sortAscending,
                  "направление сортировки переключается из кнопки")
            AppState.shared.clearSort()
            check(AppState.shared.sortColumnID == nil && AppState.shared.sortAscending
                    && rowIndices(AppState.shared.rows()) == [0, 1, 2, 3, 4, 5],
                  "сброс сортировки возвращает исходный порядок")
        }

        AppState.shared.togglePlaybackRate(0.5)
        check(abs(AppState.shared.player.playbackRate - 0.5) < 0.001, "скорость ×0.5")
        AppState.shared.togglePlaybackRate(0.5)
        check(abs(AppState.shared.player.playbackRate - 1.0) < 0.001,
              "повторное нажатие ×0.5 возвращает обычную скорость")
        AppState.shared.togglePlaybackRate(1.5)
        check(abs(AppState.shared.player.playbackRate - 1.5) < 0.001, "скорость ×1.5")
        AppState.shared.togglePlaybackRate(1.5)
        check(abs(AppState.shared.player.playbackRate - 1.0) < 0.001,
              "повторное нажатие возвращает обычную скорость")
        AppState.shared.togglePlaybackRate(2.0)
        check(abs(AppState.shared.player.playbackRate - 2.0) < 0.001, "скорость ×2")
        AppState.shared.togglePlaybackRate(2.0)
        check(abs(AppState.shared.player.playbackRate - 1.0) < 0.001,
              "повторное нажатие ×2 возвращает обычную скорость")

        let savedRepeat = AppState.shared.repeatMode
        AppState.shared.repeatMode = .off
        AppState.shared.cycleRepeatMode()
        check(AppState.shared.repeatMode == .all, "повтор: выкл → плейлист")
        AppState.shared.cycleRepeatMode()
        check(AppState.shared.repeatMode == .one, "повтор: плейлист → один трек")
        AppState.shared.cycleRepeatMode()
        check(AppState.shared.repeatMode == .off, "повтор: один трек → выкл")
        AppState.shared.repeatMode = savedRepeat

        let savedPlayNext = AppState.shared.playNextEnabled
        AppState.shared.togglePlayNext()
        check(AppState.shared.playNextEnabled != savedPlayNext, "переключатель «играть следующий»")
        AppState.shared.togglePlayNext()
        check(AppState.shared.playNextEnabled == savedPlayNext, "возврат «играть следующий»")

        // Переход фокуса на следующий трек
        let savedFocusPlaylists = AppState.shared.playlists
        let savedFocusPlaylistID = AppState.shared.currentPlaylistID
        let savedFocusGroup = AppState.shared.groupMode
        let savedFocusSearch = AppState.shared.search
        let focusTracks = [track("f1"), track("f2"), track("f3")]
        let focusPlaylist = Playlist(name: "focus", tracks: focusTracks)
        AppState.shared.playlists.append(focusPlaylist)
        AppState.shared.currentPlaylistID = focusPlaylist.id
        AppState.shared.groupMode = .none
        AppState.shared.search = ""
        check(AppState.shared.nextFocusTrackID(after: focusTracks[0].id) == focusTracks[1].id,
              "фокус переходит на следующий трек")
        check(AppState.shared.nextFocusTrackID(after: focusTracks[1].id) == focusTracks[2].id,
              "фокус переходит на следующий трек (середина списка)")
        check(AppState.shared.nextFocusTrackID(after: focusTracks[2].id) == nil,
              "у последнего трека следующего нет")
        AppState.shared.playlists = savedFocusPlaylists
        AppState.shared.currentPlaylistID = savedFocusPlaylistID
        AppState.shared.groupMode = savedFocusGroup
        AppState.shared.search = savedFocusSearch

        // Многострочный комментарий: высота строки
        check(CommentOverlay.requiredRowHeight(comment: "", tableWidth: 800) == 24,
              "пустой комментарий не увеличивает строку")
        check(CommentOverlay.requiredRowHeight(comment: "одна строка", tableWidth: 800) == 24,
              "однострочный комментарий не увеличивает строку")
        let multiHeight = CommentOverlay.requiredRowHeight(comment: "Первая строка\nВторая строка\nТретья строка",
                                                           tableWidth: 800)
        check(multiHeight > 24, "многострочный комментарий увеличивает высоту строки")
        let longComment = "Очень длинный комментарий, который переносится на несколько строк при узкой таблице и занимает меньше строк при широкой."
        check(CommentOverlay.requiredRowHeight(comment: longComment, tableWidth: 240)
                > CommentOverlay.requiredRowHeight(comment: longComment, tableWidth: 800),
              "высота строки учитывает ширину столбца комментария")
        let narrowComment = "На сцене большие часы. Ёлка не горит.\nАня играет с игрушками."
        let narrowHeight = CommentOverlay.requiredRowHeight(comment: narrowComment, tableWidth: 133)
        let wideHeight = CommentOverlay.requiredRowHeight(comment: narrowComment, tableWidth: 240)
        check(narrowHeight > wideHeight && narrowHeight >= 70,
              "узкий столбец комментария увеличивает высоту без обрезки строк")
        let cleanedComment = CommentText.sanitized("Привет 💬😀 мир!\n🎭 Театр")
        check(!cleanedComment.unicodeScalars.contains {
                $0.properties.isEmojiPresentation || ($0.properties.isEmoji && !$0.isASCII)
              },
              "эмодзи удаляются из комментария")
        check(cleanedComment.contains("Привет") && cleanedComment.contains("мир!\n") && cleanedComment.contains("Театр"),
              "обычный текст и переносы строк в комментарии сохраняются")
        let commentCell = CommentCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        commentCell.configure(comment: "Первая строка\nВторая строка")
        check(!commentCell.overlay.isHidden, "комментарий отображается в своей ячейке")
        commentCell.configure(comment: "")
        check(commentCell.overlay.isHidden, "пустой комментарий скрывает плашку ячейки")

        // Удаление с подтверждением и отмена изменений
        let savedUndoPlaylists = AppState.shared.playlists
        let savedUndoPlaylistID = AppState.shared.currentPlaylistID
        let savedUndoSelection = AppState.shared.selection
        let undoA = track("undo-a")
        let undoB = track("undo-b")
        let undoPlaylist = Playlist(name: "undo", tracks: [undoA, undoB])
        AppState.shared.playlists.append(undoPlaylist)
        AppState.shared.currentPlaylistID = undoPlaylist.id
        AppState.shared.selection = [undoA.id]
        AppState.shared.requestDeleteSelected()
        check(AppState.shared.deleteTracksRequest != nil
                && AppState.shared.track(id: undoA.id) != nil,
              "удаление трека запрашивает подтверждение")
        AppState.shared.cancelDeleteTracks()
        check(AppState.shared.deleteTracksRequest == nil
                && AppState.shared.track(id: undoA.id) != nil,
              "отмена подтверждения сохраняет трек")
        AppState.shared.requestDeleteSelected()
        AppState.shared.confirmDeleteTracks()
        check(AppState.shared.deleteTracksRequest == nil
                && AppState.shared.track(id: undoA.id) == nil
                && AppState.shared.currentPlaylist?.tracks.count == 1,
              "подтверждение удаляет выбранный трек")
        check(AppState.shared.canUndo, "после удаления доступна отмена")
        AppState.shared.undo()
        check(AppState.shared.track(id: undoA.id) != nil
                && AppState.shared.currentPlaylist?.tracks.count == 2,
              "⌘Z отменяет удаление трека")
        AppState.shared.saveComment(trackID: undoA.id, text: "Строка 1\nСтрока 2")
        check(AppState.shared.track(id: undoA.id)?.comment == "Строка 1\nСтрока 2",
              "многострочный комментарий сохраняется")
        AppState.shared.undo()
        check(AppState.shared.track(id: undoA.id)?.comment == "",
              "⌘Z отменяет изменение многострочного комментария")
        for _ in 0..<15 { AppState.shared.addPlaylist() }
        check(AppState.shared.undoCount <= 10,
              "история отмены хранит не более 10 изменений")
        AppState.shared.playlists = savedUndoPlaylists
        AppState.shared.currentPlaylistID = savedUndoPlaylistID
        AppState.shared.selection = savedUndoSelection

        // Редактор тегов
        let tags = TrackTags(title: "Тест", artist: "Артист", album: "Альбом",
                             genre: "Рок", year: "2024", trackNumber: "2/10", comment: "Заметка").trimmed()
        let id3 = ID3Tag.build(tags)
        check(ID3Tag.parse(id3) == tags, "ID3v2 запись и чтение")

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("theatramp-selftest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Индивидуальная громкость трека
        let gainTrack = Track(path: "/tmp/gain.mp3", title: "Громкий",
                              fileName: "gain.mp3", gain: 2.5,
                              startOffset: 1.234, endOffset: 0.5,
                              noiseReduction: true, noiseReductionIntensity: 0.75)
        if let encoded = try? JSONEncoder().encode(gainTrack),
           let decoded = try? JSONDecoder().decode(Track.self, from: encoded) {
            check(abs(decoded.gain - 2.5) < 0.001,
                  "индивидуальная громкость сохраняется в модели трека")
            check(abs(decoded.startOffset - 1.234) < 0.0001
                    && abs(decoded.endOffset - 0.5) < 0.0001,
                  "отступы трека сохраняются в модели трека")
            check(decoded.noiseReduction && abs(decoded.noiseReductionIntensity - 0.75) < 0.0001,
                  "интенсивность шумодава сохраняется в модели трека")
            check(!decoded.fadeIn && decoded.fadeOut,
                  "по умолчанию фейд начала выключен, фейд окончания включён")
            check(!decoded.repeatUntilStop,
                  "по умолчанию повтор трека до стопа выключен")
        } else {
            check(false, "индивидуальная громкость: сериализация трека")
        }
        let repeatModel = Track(path: "/tmp/repeat.mp3", title: "Повтор",
                                fileName: "repeat.mp3", repeatUntilStop: true)
        if let encoded = try? JSONEncoder().encode(repeatModel),
           let decoded = try? JSONDecoder().decode(Track.self, from: encoded) {
            check(decoded.repeatUntilStop,
                  "повтор трека до стопа сохраняется в модели трека")
        } else {
            check(false, "повтор трека до стопа: сериализация трека")
        }
        check(Format.seconds(1.5) == "1.5" && Format.seconds(0.125) == "0.125"
                && Format.seconds(2) == "2", "формат отступов в секундах")
        let savedGainPlaylists = AppState.shared.playlists
        let gainTarget = Track(path: "/tmp/gain-target.mp3", title: "Цель",
                               fileName: "gain-target.mp3")
        AppState.shared.playlists.append(Playlist(name: "gain", tracks: [gainTarget]))
        AppState.shared.setIndividualVolume(percent: 250, for: gainTarget.id)
        check(abs((AppState.shared.track(id: gainTarget.id)?.gain ?? 0) - 2.5) < 0.001,
              "индивидуальная громкость записывается в плейлист")
        AppState.shared.setIndividualVolume(percent: 900, for: gainTarget.id)
        check(abs((AppState.shared.track(id: gainTarget.id)?.gain ?? 0) - 5.0) < 0.001,
              "индивидуальная громкость ограничена 500%")
        AppState.shared.setIndividualVolume(percent: 0, for: gainTarget.id)
        check(abs(AppState.shared.track(id: gainTarget.id)?.gain ?? -1) < 0.001,
              "индивидуальная громкость может быть 0%")
        AppState.shared.setIndividualOffsets(startOffset: 1.234, endOffset: 0.5,
                                             for: gainTarget.id)
        let offsetTrack = AppState.shared.track(id: gainTarget.id)
        check(abs((offsetTrack?.startOffset ?? 0) - 1.234) < 0.0001
                && abs((offsetTrack?.endOffset ?? 0) - 0.5) < 0.0001,
              "отступы записываются в плейлист")
        AppState.shared.setIndividualOffsets(startOffset: -1, endOffset: 2.3456,
                                             for: gainTarget.id)
        let offsetTrack2 = AppState.shared.track(id: gainTarget.id)
        check(offsetTrack2?.startOffset == 0
                && abs((offsetTrack2?.endOffset ?? 0) - 2.346) < 0.0001,
              "отступы ограничены и округлены до 0,001 с")
        AppState.shared.setNoiseReduction(true, for: gainTarget.id)
        AppState.shared.setNoiseReductionIntensity(0.73, for: gainTarget.id)
        let noiseTrack = AppState.shared.track(id: gainTarget.id)
        check(noiseTrack?.noiseReduction == true
                && abs((noiseTrack?.noiseReductionIntensity ?? 0) - 0.73) < 0.0001,
              "шумодав и его интенсивность записываются в плейлист")
        AppState.shared.setNoiseReductionIntensity(2.0, for: gainTarget.id)
        check(AppState.shared.track(id: gainTarget.id)?.noiseReductionIntensity == 1.0,
              "интенсивность шумодава ограничена 100%")
        AppState.shared.setTrackFades(fadeIn: true, fadeOut: false, for: gainTarget.id)
        let fadeSettingsTrack = AppState.shared.track(id: gainTarget.id)
        check(fadeSettingsTrack?.fadeIn == true && fadeSettingsTrack?.fadeOut == false,
              "галочки затухания сохраняются в плейлисте для трека")
        AppState.shared.setRepeatUntilStop(true, for: gainTarget.id)
        check(AppState.shared.track(id: gainTarget.id)?.repeatUntilStop == true,
              "повтор трека до стопа сохраняется в плейлисте для трека")
        AppState.shared.setRepeatUntilStop(false, for: gainTarget.id)
        check(AppState.shared.track(id: gainTarget.id)?.repeatUntilStop == false,
              "повтор трека до стопа выключается")
        let savedStopFade = AppState.shared.stopFadeIntensity
        AppState.shared.setStopFadeIntensity(2.56)
        check(abs(AppState.shared.stopFadeIntensity - 2.6) < 0.0001
                && abs(AppState.shared.player.stopFadeIntensity - 2.6) < 0.0001,
              "интенсивность затухания при стопе передаётся плееру")
        AppState.shared.setStopFadeIntensity(9)
        check(AppState.shared.stopFadeIntensity == 5,
              "интенсивность затухания при стопе ограничена 5")
        AppState.shared.setStopFadeIntensity(-1)
        check(AppState.shared.stopFadeIntensity == 0
                && AppState.shared.player.stopFadeIntensity == 0,
              "интенсивность затухания при стопе может быть 0 (без затухания)")
        AppState.shared.setStopFadeIntensity(savedStopFade)
        check(abs(AppState.shared.player.stopFadeIntensity - savedStopFade) < 0.0001,
              "интенсивность затухания при стопе восстановлена")
        AppState.shared.playlists = savedGainPlaylists

        // Относительные пути и поиск state.json
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("theatramp-paths-\(UUID().uuidString)", isDirectory: true)
        let launchDir = tempRoot.appendingPathComponent("launch", isDirectory: true)
        let appDir = tempRoot.appendingPathComponent("app", isDirectory: true)
        let standardDir = tempRoot.appendingPathComponent("standard", isDirectory: true)
        try? FileManager.default.createDirectory(at: launchDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: standardDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let fallbackURL = AppState.resolveStateFileURL(launchDirectory: launchDir,
                                                       appDirectory: appDir,
                                                       standardDirectory: standardDir)
        check(fallbackURL == standardDir.appendingPathComponent("state.json"),
              "если state.json нет рядом, используется стандартная папка")
        try? Data("{}".utf8).write(to: appDir.appendingPathComponent("state.json"))
        let appResolved = AppState.resolveStateFileURL(launchDirectory: launchDir,
                                                       appDirectory: appDir,
                                                       standardDirectory: standardDir)
        check(appResolved == appDir.appendingPathComponent("state.json"),
              "state.json рядом с программой подхватывается")
        try? Data("{}".utf8).write(to: launchDir.appendingPathComponent("state.json"))
        let launchResolved = AppState.resolveStateFileURL(launchDirectory: launchDir,
                                                          appDirectory: appDir,
                                                          standardDirectory: standardDir)
        check(launchResolved == launchDir.appendingPathComponent("state.json"),
              "state.json в папке запуска имеет приоритет")
        let portableTrack = Track(path: appDir.appendingPathComponent("музыка/трек.mp3").path,
                                  title: "Т", fileName: "трек.mp3")
        let relative = portableTrack.pathRelativeToDirectory(appDir)
        check(relative == "музыка/трек.mp3", "путь внутри папки сохраняется относительным")
        var relativeTrack = portableTrack
        relativeTrack.path = relative
        check(relativeTrack.resolvedPath(relativeTo: appDir) == portableTrack.path,
              "относительный путь разрешается от папки state.json")
        let outsideTrack = Track(path: "/tmp/outside.mp3", title: "O", fileName: "outside.mp3")
        check(outsideTrack.pathRelativeToDirectory(appDir) == "/tmp/outside.mp3",
              "путь вне папки остаётся абсолютным")

        // Фейд запуска, паузы и остановки
        let fadeWAV = tmpDir.appendingPathComponent("fade.wav")
        makeSilentWAV(at: fadeWAV, seconds: 3)
        do {
            let plainEngine = PlayerEngine()
            plainEngine.volume = 1.0
            try plainEngine.load(url: fadeWAV)
            check(!plainEngine.fadeInEnabled && plainEngine.fadeOutEnabled,
                  "по умолчанию фейд начала выключен, окончания включён")
            plainEngine.play()
            check(plainEngine.effectiveVolume > 0.98,
                  "по умолчанию запуск без фейда")
            plainEngine.stop()

            let engine = PlayerEngine()
            engine.volume = 1.0
            try engine.load(url: fadeWAV, fadeIn: true)
            engine.play()
            check(engine.effectiveVolume < 0.05, "фейд: запуск с нулевой громкости")
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            let rise = engine.effectiveVolume
            check(rise > 0.02 && rise < 0.98, "фейд: плавное нарастание")
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            check(engine.effectiveVolume > 0.98, "фейд: выход на полную громкость")
            check(engine.currentTime > 0.15 && engine.currentTime < 0.5,
                  "позиция воспроизведения растёт")
            engine.trackGain = 5.0
            check(abs(engine.effectiveVolume - 5.0) < 0.01,
                  "индивидуальная громкость 500%")
            check(engine.appliedGainDecibels > 13.5 && engine.appliedGainDecibels < 14.5,
                  "500% дают усиление около +14 дБ")
            engine.trackGain = 0.5
            check(abs(engine.effectiveVolume - 0.5) < 0.01 && engine.appliedGainDecibels < 0,
                  "индивидуальная громкость 50%")
            engine.trackGain = 1.0
            engine.seek(to: 1.5)
            check(abs(engine.currentTime - 1.5) < 0.05, "перемотка трека")
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            check(engine.currentTime > 1.55 && engine.currentTime < 1.9,
                  "позиция после перемотки")
            engine.pause()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let fall = engine.effectiveVolume
            check(fall > 0.01 && fall < 0.99, "фейд: плавное затухание при паузе")
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            check(engine.effectiveVolume < 0.01, "фейд: пауза после затухания")
            check(engine.hasTrack && !engine.isPlaying, "пауза сохраняет трек и позицию")
            engine.play()
            RunLoop.main.run(until: Date().addingTimeInterval(0.22))
            engine.stop()
            check(!engine.hasTrack, "стоп: трек сразу помечен остановленным")
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            check(engine.effectiveVolume > 0.01 && engine.effectiveVolume < 0.99,
                  "фейд: плавное затухание при остановке")
            RunLoop.main.run(until: Date().addingTimeInterval(0.95))
            check(engine.currentTime == 0 && engine.duration == 0,
                  "стоп: воспроизведение завершено после фейда")
        } catch {
            check(false, "ошибка теста фейда: \(error.localizedDescription)")
        }

        // Короткий, но заметный fade out для паузы
        do {
            check(PlayerEngine.fadeOutDuration > 0.03 && PlayerEngine.fadeOutDuration < 0.12,
                  "длительность фейд-аута сокращена, но остаётся плавной")
        }

        // Интенсивность затухания при стопе: значение равно длительности в секундах
        do {
            let probe = PlayerEngine()
            probe.stopFadeIntensity = 1
            check(abs(probe.stopFadeDuration - 1.0) < 0.0001,
                  "затухание при стопе 1 — 1 секунда")
            probe.stopFadeIntensity = 5
            check(abs(probe.stopFadeDuration - 5.0) < 0.0001,
                  "затухание при стопе 5 — 5 секунд")
            probe.stopFadeIntensity = 2.5
            check(abs(probe.stopFadeDuration - 2.5) < 0.0001,
                  "затухание при стопе 2,5 — 2,5 секунды")
            probe.stopFadeIntensity = 0
            check(probe.stopFadeDuration == 0,
                  "затухание при стопе 0 — без затухания")
        }

        // Интенсивность шумодава в аудиографе
        do {
            let engine = PlayerEngine()
            try engine.load(url: fadeWAV, noiseReduction: true,
                            noiseReductionIntensity: 0.5)
            check(abs(engine.appliedNoiseReductionDecibels + 27.0) < 0.01,
                  "шумодав 50% ослабляет высокие частоты на 27 дБ")
            let midLowPass = engine.appliedNoiseReductionLowPassFrequency
            check(midLowPass > 5000 && midLowPass < 12000,
                  "шумодав 50% сужает полосу до ~8,4 кГц")
            engine.updateNoiseReduction(true, intensity: 1.0)
            check(abs(engine.appliedNoiseReductionDecibels + 54.0) < 0.01,
                  "шумодав 100% ослабляет высокие частоты на 54 дБ")
            check(abs(engine.appliedNoiseReductionLowPassFrequency - 3500) < 1.0,
                  "шумодав 100% срезает частоты выше 3,5 кГц")
            engine.updateNoiseReduction(true, intensity: 0.25)
            check(abs(engine.appliedNoiseReductionDecibels + 13.5) < 0.01,
                  "интенсивность шумодава плавно меняет ослабление")
            let quarterLowPass = engine.appliedNoiseReductionLowPassFrequency
            check(quarterLowPass > midLowPass && quarterLowPass < 20000,
                  "интенсивность шумодава плавно меняет срез")
            engine.updateNoiseReduction(false, intensity: 1.0)
            check(abs(engine.appliedNoiseReductionDecibels) < 0.001
                    && abs(engine.appliedNoiseReductionLowPassFrequency - 20000) < 1,
                  "выключенный шумодав не меняет звук")
            engine.stop()
        } catch {
            check(false, "ошибка теста шумодава: \(error.localizedDescription)")
        }

        // Отступы воспроизведения трека
        do {
            let engine = PlayerEngine()
            engine.volume = 1.0
            try engine.load(url: fadeWAV, startOffset: 0.5, endOffset: 2.0)
            check(abs(engine.currentTime - 0.5) < 0.01,
                  "трек начинается с начального отступа")
            engine.play()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            check(engine.currentTime > 0.55 && engine.currentTime < 0.95,
                  "воспроизведение идёт внутри отступов")
            engine.seek(to: 2.9)
            check(engine.currentTime <= 1.01,
                  "перемотка не выходит за конечный отступ")
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            engine.stop()

            let endEngine = PlayerEngine()
            endEngine.volume = 1.0
            var didFinish = false
            endEngine.onFinish = { didFinish = true }
            try endEngine.load(url: fadeWAV, startOffset: 0.5, endOffset: 2.0)
            endEngine.play()
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            check(didFinish && !endEngine.isPlaying
                    && abs(endEngine.currentTime - 1.0) < 0.05,
                  "трек завершается на конечном отступе")

            let endFadeEngine = PlayerEngine()
            endFadeEngine.volume = 1.0
            try endFadeEngine.load(url: fadeWAV, startOffset: 0, endOffset: 2.5)
            endFadeEngine.play()
            var sawEndFade = false
            let endFadeDeadline = Date().addingTimeInterval(0.8)
            while Date() < endFadeDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                if !endFadeEngine.isPlaying { break }
                if endFadeEngine.currentTime > 0.40,
                   endFadeEngine.effectiveVolume < 0.98,
                   endFadeEngine.effectiveVolume > 0.001 {
                    sawEndFade = true
                    break
                }
            }
            check(sawEndFade, "по умолчанию завершение по отступу с фейдаутом")

            let abruptEngine = PlayerEngine()
            abruptEngine.volume = 1.0
            try abruptEngine.load(url: fadeWAV, startOffset: 0, endOffset: 2.5,
                                  fadeIn: false, fadeOut: false)
            abruptEngine.play()
            var abruptFaded = false
            let abruptDeadline = Date().addingTimeInterval(0.8)
            while Date() < abruptDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                if !abruptEngine.isPlaying { break }
                if abruptEngine.currentTime > 0.40 && abruptEngine.effectiveVolume < 0.98 {
                    abruptFaded = true
                    break
                }
            }
            check(!abruptFaded, "выключенный фейд окончания не затухает")
        } catch {
            check(false, "ошибка теста отступов: \(error.localizedDescription)")
        }

        func le32(_ value: UInt32) -> [UInt8] {
            [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF),
             UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
        }

        do {
            let mp3URL = tmpDir.appendingPathComponent("sample.mp3")
            let mp3Bytes: [UInt8] = Array("ID3".utf8) + [3, 0, 0, 0, 0, 0, 10] + Array(repeating: 0, count: 10)
                + Array("AUDIO".utf8)
            try Data(mp3Bytes).write(to: mp3URL)
            try TagIO.write(tags, to: mp3URL)
            let written = [UInt8](try Data(contentsOf: mp3URL))
            check(written.suffix(5) == Array("AUDIO".utf8), "MP3: аудиоданные сохранены")
            check(TagIO.readTags(from: mp3URL) == tags, "MP3: теги записаны и прочитаны")

            let wavHeader: [UInt8] = Array("RIFF".utf8) + le32(36) + Array("WAVE".utf8)
                + Array("fmt ".utf8) + le32(16) + Array(repeating: 0, count: 16)
                + Array("data".utf8) + le32(0)
            let wavURL = tmpDir.appendingPathComponent("sample.wav")
            try Data(wavHeader).write(to: wavURL)
            try TagIO.write(tags, to: wavURL)
            check(TagIO.readTags(from: wavURL) == tags, "WAV: теги записаны и прочитаны")

            var flac: [UInt8] = Array("fLaC".utf8)
            flac += [0x80 | 0, 0, 0, 34] + Array(repeating: 0, count: 34)
            flac += [1, 2, 3]
            let flacURL = tmpDir.appendingPathComponent("sample.flac")
            try Data(flac).write(to: flacURL)
            try TagIO.write(tags, to: flacURL)
            let flacWritten = [UInt8](try Data(contentsOf: flacURL))
            check(flacWritten.suffix(3) == [1, 2, 3], "FLAC: аудиоданные сохранены")
            check(TagIO.readTags(from: flacURL) == tags, "FLAC: теги записаны и прочитаны")

            let modelTrack = Track(path: flacURL.path, title: "Старое название", fileName: "sample.flac")
            let savedPlaylists = AppState.shared.playlists
            AppState.shared.playlists[0].tracks.append(modelTrack)
            let saved = AppState.shared.saveTags(trackID: modelTrack.id, tags: tags)
            let updated = AppState.shared.track(id: modelTrack.id)
            check(saved && updated?.title == "Тест" && updated?.artist == "Артист"
                    && updated?.comment == "Заметка" && updated?.trackNumber == "2/10",
                  "модель трека обновляется после сохранения тегов")
            AppState.shared.playlists = savedPlaylists

            // Изменение любого тега должно менять сигнатуру таблицы,
            // чтобы строка обновлялась сразу, без перемещения трека.
            let savedSigPlaylists = AppState.shared.playlists
            let savedSigPlaylistID = AppState.shared.currentPlaylistID
            let savedSigGroup = AppState.shared.groupMode
            let savedSigSearch = AppState.shared.search
            let sigPlaylist = Playlist(name: "sig", tracks: [track("sig")])
            AppState.shared.playlists.append(sigPlaylist)
            AppState.shared.currentPlaylistID = sigPlaylist.id
            AppState.shared.groupMode = .none
            AppState.shared.search = ""
            let signatureCoordinator = TrackTable.Coordinator(state: AppState.shared)
            let sig0 = signatureCoordinator.makeSignature()
            if let si = AppState.shared.playlists.firstIndex(where: { $0.id == sigPlaylist.id }) {
                AppState.shared.playlists[si].tracks[0].trackNumber = "7"
            }
            let sig1 = signatureCoordinator.makeSignature()
            if let si = AppState.shared.playlists.firstIndex(where: { $0.id == sigPlaylist.id }) {
                AppState.shared.playlists[si].tracks[0].album = "Альбом"
            }
            let sig2 = signatureCoordinator.makeSignature()
            if let si = AppState.shared.playlists.firstIndex(where: { $0.id == sigPlaylist.id }) {
                AppState.shared.playlists[si].tracks[0].genre = "Рок"
            }
            let sig3 = signatureCoordinator.makeSignature()
            if let si = AppState.shared.playlists.firstIndex(where: { $0.id == sigPlaylist.id }) {
                AppState.shared.playlists[si].tracks[0].year = "1999"
            }
            let sig4 = signatureCoordinator.makeSignature()
            if let si = AppState.shared.playlists.firstIndex(where: { $0.id == sigPlaylist.id }) {
                AppState.shared.playlists[si].tracks[0].fileName = "renamed.mp3"
            }
            let sig5 = signatureCoordinator.makeSignature()
            check(sig0 != sig1 && sig1 != sig2 && sig2 != sig3 && sig3 != sig4 && sig4 != sig5,
                  "изменение тегов сразу обновляет таблицу без перемещения трека")
            AppState.shared.playlists = savedSigPlaylists
            AppState.shared.currentPlaylistID = savedSigPlaylistID
            AppState.shared.groupMode = savedSigGroup
            AppState.shared.search = savedSigSearch

            let hosting = NSHostingView(rootView: TagEditorView(track: modelTrack)
                .environmentObject(AppState.shared))
            hosting.frame = NSRect(x: 0, y: 0, width: 480, height: 468)
            hosting.layoutSubtreeIfNeeded()
            check(abs(hosting.fittingSize.width - 480) < 2 && hosting.fittingSize.height > 300,
                  "вид редактора тегов строится")

            let commentHosting = NSHostingView(rootView: CommentEditorView(track: modelTrack)
                .environmentObject(AppState.shared))
            commentHosting.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
            commentHosting.layoutSubtreeIfNeeded()
            check(commentHosting.fittingSize.height > 200,
                  "вид редактора многострочного комментария строится")
        } catch {
            check(false, "ошибка тестов тегов: \(error.localizedDescription)")
        }

        if let originalVolume = SystemVolume.shared.readVolume() {
            let target = originalVolume > 0.5 ? 0.25 : 0.75
            AppState.shared.setVolume(target)
            check(abs(AppState.shared.volume - target) < 0.001,
                  "модель громкости обновлена сразу")
            let systemImmediately = SystemVolume.shared.readVolume() ?? originalVolume
            check(abs(systemImmediately - originalVolume) < 0.03,
                  "громкость не меняется мгновенно (сглаживание)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let systemAfter = SystemVolume.shared.readVolume()
            check(systemAfter.map { abs($0 - target) < 0.03 } ?? false,
                  "громкость приложения плавно управляет системной")
            AppState.shared.setVolume(originalVolume, animated: false)
            let restored = SystemVolume.shared.readVolume()
            check(restored.map { abs($0 - originalVolume) < 0.03 } ?? false,
                  "системная громкость восстановлена")
        } else {
            print("SKIP системная громкость недоступна")
        }

        // Проверка поведения Space и S через состояние приложения.
        do {
            let spaceWAV = tmpDir.appendingPathComponent("space.wav")
            makeSilentWAV(at: spaceWAV, seconds: 3)
            let first = Track(path: spaceWAV.path, title: "Первый", fileName: "space.wav")
            let second = Track(path: spaceWAV.path, title: "Второй", fileName: "space.wav")
            let testPlaylist = Playlist(name: "space-test", tracks: [first, second])
            let savedPlaylists = AppState.shared.playlists
            let savedPlaylistID = AppState.shared.currentPlaylistID
            let savedSelection = AppState.shared.selection
            let savedStatus = AppState.shared.status
            AppState.shared.stopPlayback()
            AppState.shared.playlists = [testPlaylist]
            AppState.shared.currentPlaylistID = testPlaylist.id
            AppState.shared.selection = [first.id]
            AppState.shared.playSelectedOrToggle()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            check(AppState.shared.currentTrackID == first.id && AppState.shared.player.isPlaying,
                  "Space запускает выделенный трек")
            // Выделяем другой трек во время воспроизведения: Space запускает выделенный.
            AppState.shared.selection = [second.id]
            _ = AppState.shared.handleHotkey(.playPause)
            var waitUntil = Date().addingTimeInterval(0.2)
            while Date() < waitUntil &&
                    !(AppState.shared.currentTrackID == second.id && AppState.shared.player.isPlaying) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            check(AppState.shared.currentTrackID == second.id && AppState.shared.player.isPlaying,
                  "Space запускает выделенный трек, даже если играет другой")
            // Выделен текущий трек — Space ставит паузу.
            _ = AppState.shared.handleHotkey(.playPause)
            waitUntil = Date().addingTimeInterval(0.15)
            while Date() < waitUntil && AppState.shared.player.isPlaying {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            check(AppState.shared.currentTrackID == second.id
                    && AppState.shared.player.hasTrack
                    && !AppState.shared.player.isPlaying,
                  "Space ставит паузу выделенного текущего трека")
            // На паузе выделяем другой трек — Space запускает именно его.
            AppState.shared.selection = [first.id]
            _ = AppState.shared.handleHotkey(.playPause)
            waitUntil = Date().addingTimeInterval(0.2)
            while Date() < waitUntil &&
                    !(AppState.shared.currentTrackID == first.id && AppState.shared.player.isPlaying) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            check(AppState.shared.currentTrackID == first.id && AppState.shared.player.isPlaying,
                  "Space с паузы запускает другой выделенный трек")
            _ = AppState.shared.handleHotkey(.stop)
            let stopDelay = Date().addingTimeInterval(0.15)
            while Date() < stopDelay && (AppState.shared.player.hasTrack || AppState.shared.player.isPlaying) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            check(AppState.shared.currentTrackID == nil
                    && !AppState.shared.player.hasTrack
                    && AppState.shared.status == "Остановлено",
                  "S останавливает и сбрасывает текущий трек")
            // Кнопка Стоп (и меню/медиаклавиша) должны идти тем же путём, что и S.
            AppState.shared.status = ""
            AppState.shared.selection = [first.id]
            AppState.shared.playSelectedOrToggle()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            check(AppState.shared.currentTrackID == first.id && AppState.shared.player.isPlaying,
                  "перед проверкой кнопки Стоп трек снова запущен")
            AppState.shared.stopFromUserAction()
            waitUntil = Date().addingTimeInterval(1.2)
            while Date() < waitUntil && (AppState.shared.player.hasTrack || AppState.shared.player.isPlaying) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            check(AppState.shared.currentTrackID == nil
                    && !AppState.shared.player.hasTrack
                    && !AppState.shared.player.isPlaying
                    && AppState.shared.status == "Остановлено",
                  "кнопка Стоп останавливает трек и показывает статус как S")
            AppState.shared.stopPlayback()
            AppState.shared.playlists = savedPlaylists
            AppState.shared.currentPlaylistID = savedPlaylistID
            AppState.shared.selection = savedSelection
            AppState.shared.status = savedStatus
        }

        // Миграция данных со старого имени megamp (сборки 85–89).
        do {
            let migrationRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("theatramp-migration-\(UUID().uuidString)", isDirectory: true)
            let oldDir = migrationRoot.appendingPathComponent("old", isDirectory: true)
            let newDir = migrationRoot.appendingPathComponent("new", isDirectory: true)
            let fm = FileManager.default
            defer { try? fm.removeItem(at: migrationRoot) }
            try? fm.createDirectory(at: oldDir.appendingPathComponent("музыка", isDirectory: true),
                                    withIntermediateDirectories: true)
            let oldStateData = Data("{\"playlists\":[]}".utf8)
            try? oldStateData.write(to: oldDir.appendingPathComponent("state.json"))
            let oldTrackData = Data("audio".utf8)
            try? oldTrackData.write(to: oldDir.appendingPathComponent("музыка/трек.wav"))
            check(!AppState.migrateLegacySupportIfNeeded(standardDirectory: newDir,
                                                        legacyDirectory: oldDir,
                                                        buildNumber: 84),
                  "миграция не запускается до сборки 85")
            check(AppState.migrateLegacySupportIfNeeded(standardDirectory: newDir,
                                                        legacyDirectory: oldDir,
                                                        buildNumber: 85),
                  "миграция state.json запускается в сборке 85")
            check(fm.contents(atPath: newDir.appendingPathComponent("state.json").path) == oldStateData
                    && fm.contents(atPath: newDir.appendingPathComponent("музыка/трек.wav").path) == oldTrackData,
                  "миграция переносит state.json и вложенные файлы")
            check(fm.fileExists(atPath: oldDir.appendingPathComponent("state.json").path),
                  "миграция не удаляет старую папку megamp")
            let newerStateData = Data("{\"playlists\":[{\"name\":\"new\"}]}".utf8)
            try? newerStateData.write(to: newDir.appendingPathComponent("state.json"))
            check(!AppState.migrateLegacySupportIfNeeded(standardDirectory: newDir,
                                                        legacyDirectory: oldDir,
                                                        buildNumber: 86),
                  "миграция не перезаписывает существующий новый state.json")
            check(fm.contents(atPath: newDir.appendingPathComponent("state.json").path) == newerStateData,
                  "новый state.json остаётся без изменений")
            let lateDir = migrationRoot.appendingPathComponent("late", isDirectory: true)
            check(!AppState.migrateLegacySupportIfNeeded(standardDirectory: lateDir,
                                                        legacyDirectory: oldDir,
                                                        buildNumber: 90),
                  "миграция отключается после сборки 89")
            check(!fm.fileExists(atPath: lateDir.appendingPathComponent("state.json").path),
                  "после сборки 89 данные не копируются")
        }
        do {
            let suiteName = "theatramp.selftest.\(UUID().uuidString)"
            if let testDefaults = UserDefaults(suiteName: suiteName) {
                defer { testDefaults.removePersistentDomain(forName: suiteName) }
                let legacy = Data("legacy-hotkeys".utf8)
                let newer = Data("new-hotkeys".utf8)
                check(!HotkeySettings.migrateLegacyHotkeysIfNeeded(defaults: testDefaults,
                                                                  legacyData: legacy,
                                                                  buildNumber: 84),
                      "миграция горячих клавиш не запускается до сборки 85")
                check(HotkeySettings.migrateLegacyHotkeysIfNeeded(defaults: testDefaults,
                                                                  legacyData: legacy,
                                                                  buildNumber: 85),
                      "миграция горячих клавиш запускается в сборке 85")
                check(testDefaults.data(forKey: HotkeySettings.defaultsKey) == legacy,
                      "старые горячие клавиши перенесены в новый ключ")
                testDefaults.set(newer, forKey: HotkeySettings.defaultsKey)
                check(!HotkeySettings.migrateLegacyHotkeysIfNeeded(defaults: testDefaults,
                                                                   legacyData: legacy,
                                                                   buildNumber: 86),
                      "миграция горячих клавиш не перезаписывает новые настройки")
                check(testDefaults.data(forKey: HotkeySettings.defaultsKey) == newer,
                      "новые горячие клавиши остаются без изменений")
                check(!HotkeySettings.migrateLegacyHotkeysIfNeeded(defaults: testDefaults,
                                                                   legacyData: legacy,
                                                                   buildNumber: 90),
                      "миграция горячих клавиш отключается после сборки 89")
            } else {
                check(false, "не удалось создать тестовый UserDefaults для миграции")
            }
        }

        // Проверка раскладки: нижняя полоса прогресса не должна растягиваться.
        do {
            func findProgressBar(in view: NSView) -> TrackProgressBarNSView? {
                if let bar = view as? TrackProgressBarNSView { return bar }
                for subview in view.subviews {
                    if let found = findProgressBar(in: subview) { return found }
                }
                return nil
            }
            let host = NSHostingView(rootView: ContentView()
                .environmentObject(AppState.shared)
                .environmentObject(HotkeySettings.shared))
            for size in [NSSize(width: 1150, height: 700), NSSize(width: 560, height: 380)] {
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                host.layoutSubtreeIfNeeded()
                let bar = findProgressBar(in: host)
                let height = bar?.frame.height ?? -1
                check(bar != nil && abs(height - TrackProgressBarNSView.preferredHeight) < 1,
                      "полоса прогресса компактная при \(Int(size.width))×\(Int(size.height)) (высота \(Int(height)))")
            }
        }

        print(failures == 0 ? "Все проверки пройдены" : "Провалено проверок: \(failures)")
        exit(failures == 0 ? 0 : 1)
    }

    /// Генерирует тихий WAV-файл (PCM 16 бит, моно, 8 кГц) для проверки фейда.
    private static func makeSilentWAV(at url: URL, seconds: Double) {
        let sampleRate: UInt32 = 8000
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let frames = UInt32(max(seconds, 0.1) * Double(sampleRate))
        let dataSize = frames * UInt32(channels) * UInt32(bits / 8)
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: UInt32) -> [UInt8] {
            [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF),
             UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
        }
        var bytes: [UInt8] = []
        bytes += Array("RIFF".utf8) + le32(36 + dataSize) + Array("WAVE".utf8)
        bytes += Array("fmt ".utf8) + le32(16)
        bytes += le16(1) + le16(channels) + le32(sampleRate)
        bytes += le32(sampleRate * UInt32(channels) * UInt32(bits / 8))
        bytes += le16(channels * bits / 8) + le16(bits)
        bytes += Array("data".utf8) + le32(dataSize)
        bytes += [UInt8](repeating: 0, count: Int(dataSize))
        try? Data(bytes).write(to: url)
    }
}
