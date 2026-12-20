import Foundation
import AppKit

// MARK: - Трек

struct Track: Identifiable, Codable, Hashable {
    var id: UUID
    var path: String
    var title: String
    var artist: String
    var album: String
    var genre: String
    var year: String
    var trackNumber: String
    var fileName: String
    var format: String
    var duration: Double
    var bitrate: Int
    var sampleRate: Int
    var fileSize: Int64
    var dateAdded: Date
    var playCount: Int
    var lastPlayed: Date?
    var comment: String
    /// Индивидуальная громкость трека: 1.0 = 100%, до 5.0 = 500%.
    var gain: Double
    /// Отступ от начала трека, секунды.
    var startOffset: Double
    /// Отступ от конца трека, секунды.
    var endOffset: Double
    /// Плавное нарастание громкости в начале (по умолчанию выключено).
    var fadeIn: Bool
    /// Плавное затухание перед завершением трека/отступом (по умолчанию включено).
    var fadeOut: Bool
    /// Лёгкая фильтрация шипения для трека.
    var noiseReduction: Bool
    /// Интенсивность шумодава: 0.0...1.0.
    var noiseReductionIntensity: Double
    /// Повторять этот трек по кругу, пока его не остановят.
    var repeatUntilStop: Bool

    init(id: UUID = UUID(),
         path: String,
         title: String,
         artist: String = "",
         album: String = "",
         genre: String = "",
         year: String = "",
         trackNumber: String = "",
         fileName: String,
         format: String = "",
         duration: Double = 0,
         bitrate: Int = 0,
         sampleRate: Int = 0,
         fileSize: Int64 = 0,
         dateAdded: Date = Date(),
         playCount: Int = 0,
         lastPlayed: Date? = nil,
         comment: String = "",
         gain: Double = 1.0,
         startOffset: Double = 0,
         endOffset: Double = 0,
         fadeIn: Bool = false,
         fadeOut: Bool = true,
         noiseReduction: Bool = false,
         noiseReductionIntensity: Double = 0.5,
         repeatUntilStop: Bool = false) {
        self.id = id
        self.path = path
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.fileName = fileName
        self.format = format
        self.duration = duration
        self.bitrate = bitrate
        self.sampleRate = sampleRate
        self.fileSize = fileSize
        self.dateAdded = dateAdded
        self.playCount = playCount
        self.lastPlayed = lastPlayed
        self.comment = comment
        self.gain = min(max(gain, 0), 5)
        self.startOffset = max(startOffset, 0)
        self.endOffset = max(endOffset, 0)
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.noiseReduction = noiseReduction
        self.noiseReductionIntensity = min(max(noiseReductionIntensity, 0), 1)
        self.repeatUntilStop = repeatUntilStop
    }

    enum CodingKeys: String, CodingKey {
        case id, path, title, artist, album, genre, year, trackNumber, fileName, format
        case duration, bitrate, sampleRate, fileSize, dateAdded, playCount, lastPlayed, comment, gain
        case startOffset, endOffset, fadeIn, fadeOut, noiseReduction, noiseReductionIntensity
        case repeatUntilStop
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        path = (try? c.decode(String.self, forKey: .path)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        album = (try? c.decode(String.self, forKey: .album)) ?? ""
        genre = (try? c.decode(String.self, forKey: .genre)) ?? ""
        year = (try? c.decode(String.self, forKey: .year)) ?? ""
        trackNumber = (try? c.decode(String.self, forKey: .trackNumber)) ?? ""
        fileName = (try? c.decode(String.self, forKey: .fileName)) ?? ""
        format = (try? c.decode(String.self, forKey: .format)) ?? ""
        duration = (try? c.decode(Double.self, forKey: .duration)) ?? 0
        bitrate = (try? c.decode(Int.self, forKey: .bitrate)) ?? 0
        sampleRate = (try? c.decode(Int.self, forKey: .sampleRate)) ?? 0
        fileSize = (try? c.decode(Int64.self, forKey: .fileSize)) ?? 0
        dateAdded = (try? c.decode(Date.self, forKey: .dateAdded)) ?? Date()
        playCount = (try? c.decode(Int.self, forKey: .playCount)) ?? 0
        lastPlayed = try? c.decodeIfPresent(Date.self, forKey: .lastPlayed)
        comment = CommentText.sanitized((try? c.decode(String.self, forKey: .comment)) ?? "")
        gain = min(max((try? c.decode(Double.self, forKey: .gain)) ?? 1.0, 0), 5)
        startOffset = max((try? c.decode(Double.self, forKey: .startOffset)) ?? 0, 0)
        endOffset = max((try? c.decode(Double.self, forKey: .endOffset)) ?? 0, 0)
        fadeIn = (try? c.decode(Bool.self, forKey: .fadeIn)) ?? false
        fadeOut = (try? c.decode(Bool.self, forKey: .fadeOut)) ?? true
        noiseReduction = (try? c.decode(Bool.self, forKey: .noiseReduction)) ?? false
        noiseReductionIntensity = min(max(
            (try? c.decode(Double.self, forKey: .noiseReductionIntensity)) ?? 0.5, 0), 1)
        repeatUntilStop = (try? c.decode(Bool.self, forKey: .repeatUntilStop)) ?? false
    }

    /// Абсолютный путь к файлу; относительный путь разрешается от папки state.json.
    func resolvedPath(relativeTo directory: URL) -> String {
        guard !path.hasPrefix("/") else { return path }
        return directory.appendingPathComponent(path).standardizedFileURL.path
    }

    /// Путь для сохранения в state.json: файлы внутри папки настроек
    /// сохраняются относительными, чтобы плейлист работал на другом компьютере.
    func pathRelativeToDirectory(_ directory: URL) -> String {
        guard path.hasPrefix("/") else { return path }
        let dirURL = directory.standardizedFileURL
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        // macOS может хранить один и тот же путь в NFC или NFD — сравниваем
        // нормализованные строки, иначе путь внутри папки не станет относительным.
        func relativePath(dir: String, file: String) -> String? {
            let normalizedDir = dir.precomposedStringWithCanonicalMapping
            let normalizedFile = file.precomposedStringWithCanonicalMapping
            let prefix = normalizedDir.hasSuffix("/") ? normalizedDir : normalizedDir + "/"
            guard normalizedFile.hasPrefix(prefix) else { return nil }
            return String(normalizedFile.dropFirst(prefix.count))
        }
        if let relative = relativePath(dir: dirURL.path, file: fileURL.path) {
            return relative
        }
        // Учитываем возможные символические ссылки (например /var -> /private/var).
        if let relative = relativePath(dir: dirURL.resolvingSymlinksInPath().path,
                                       file: fileURL.resolvingSymlinksInPath().path) {
            return relative
        }
        return path
    }

    var url: URL { URL(fileURLWithPath: path) }
    var folderName: String { url.deletingLastPathComponent().lastPathComponent }
    var fileExists: Bool { FileManager.default.fileExists(atPath: path) }

    var displayArtist: String { artist.isEmpty ? "—" : artist }
    var displayAlbum: String { album.isEmpty ? "—" : album }
    var displayGenre: String { genre.isEmpty ? "—" : genre }
    var displayYear: String { year.isEmpty ? "—" : year }

    func value(for columnID: String) -> String {
        switch columnID {
        case "title": return title
        case "artist": return displayArtist
        case "trackNumber": return trackNumber.isEmpty ? "—" : trackNumber
        case "album": return displayAlbum
        case "genre": return displayGenre
        case "year": return displayYear
        case "duration": return Format.duration(duration)
        case "format": return format.isEmpty ? "—" : format
        case "bitrate": return bitrate > 0 ? "\(bitrate) kbps" : "—"
        case "sampleRate": return sampleRate > 0 ? "\(sampleRate / 1000) kHz" : "—"
        case "size": return Format.size(fileSize)
        case "dateAdded": return Format.date(dateAdded)
        case "playCount": return "\(playCount)"
        case "lastPlayed": return Format.date(lastPlayed)
        case "comment": return comment
        case "fileName": return fileName
        case "path": return path
        default: return ""
        }
    }
}

// MARK: - Комментарий

enum CommentText {
    /// Убирает эмодзи/смайлики и связанные с ними модификаторы
    /// (вариативные селекторы, ZWJ, тон кожи), сохраняя обычный текст и переносы строк.
    static func sanitized(_ text: String) -> String {
        guard !text.unicodeScalars.isEmpty else { return text }
        var result = String.UnicodeScalarView()
        result.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if isEmojiScalar(scalar) { continue }
            result.append(scalar)
        }
        return String(result)
    }

    private static func isEmojiScalar(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        if value == 0xFE0E || value == 0xFE0F || value == 0x200D || value == 0x20E3 { return true }
        if (0x1F3FB...0x1F3FF).contains(value) { return true }
        let props = scalar.properties
        if props.isEmojiPresentation { return true }
        if props.isEmoji && !scalar.isASCII { return true }
        return false
    }
}

// MARK: - Плейлист

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var tracks: [Track]

    init(id: UUID = UUID(), name: String, tracks: [Track] = []) {
        self.id = id
        self.name = name
        self.tracks = tracks
    }

    enum CodingKeys: String, CodingKey { case id, name, tracks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Плейлист"
        tracks = (try? c.decode([Track].self, forKey: .tracks)) ?? []
    }

    var totalDuration: Double { tracks.reduce(0) { $0 + $1.duration } }
}

extension Playlist {
    /// Перемещает треки в позицию targetIndex исходного списка.
    mutating func moveTracks(ids: Set<UUID>, to targetIndex: Int) {
        let moving = tracks.filter { ids.contains($0.id) }
        guard !moving.isEmpty else { return }
        let removedBefore = tracks.prefix(max(targetIndex, 0)).filter { ids.contains($0.id) }.count
        tracks.removeAll { ids.contains($0.id) }
        let insertAt = min(max(targetIndex - removedBefore, 0), tracks.count)
        tracks.insert(contentsOf: moving, at: insertAt)
    }
}

// MARK: - Режимы

enum RepeatMode: String, Codable {
    case off, all, one
}

enum GroupMode: String, Codable, CaseIterable, Identifiable {
    case none, artist, album, genre, year, folder, filename, track, format

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Без группировки"
        case .artist: return "По исполнителю"
        case .album: return "По альбому"
        case .genre: return "По жанру"
        case .year: return "По году"
        case .folder: return "По папке"
        case .filename: return "По имени файла"
        case .track: return "По треку"
        case .format: return "По формату"
        }
    }

    /// Убирает номер трека в начале названия: «01 Песня», «2. Песня»,
    /// «11 - Песня», «11 2 Песня» → «Песня».
    static func trackTitleWithoutNumber(_ title: String) -> String {
        var result = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^\s*\d{1,4}\s*(?:[\.\)\-–—:]\s*|\s+)"#
        while let range = result.range(of: pattern, options: .regularExpression) {
            let rest = String(result[range.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty { break }
            result = rest
        }
        return result
    }

    /// Группа для режима «По треку»: первая буква названия без начального номера.
    static func trackGroupTitle(for title: String) -> String {
        let base = trackTitleWithoutNumber(title)
        if let first = base.first, first.isLetter {
            return String(first).uppercased()
        }
        if let first = base.first, first.isNumber {
            return "0–9"
        }
        return "#"
    }
}

// MARK: - Столбцы

struct ColumnSpec: Identifiable, Hashable {
    let id: String
    let title: String
    let width: CGFloat
    let align: NSTextAlignment

    static let all: [ColumnSpec] = [
        ColumnSpec(id: "comment", title: "Комментарий", width: 200, align: .left),
        ColumnSpec(id: "artist", title: "Исполнитель", width: 160, align: .left),
        ColumnSpec(id: "trackNumber", title: "Трек", width: 56, align: .center),
        ColumnSpec(id: "title", title: "Название", width: 230, align: .left),
        ColumnSpec(id: "duration", title: "Время", width: 70, align: .right),
        ColumnSpec(id: "fileName", title: "Имя файла", width: 200, align: .left),
        ColumnSpec(id: "album", title: "Альбом", width: 160, align: .left),
        ColumnSpec(id: "genre", title: "Жанр", width: 110, align: .left),
        ColumnSpec(id: "year", title: "Год", width: 60, align: .right),
        ColumnSpec(id: "format", title: "Формат", width: 70, align: .center),
        ColumnSpec(id: "bitrate", title: "Битрейт", width: 80, align: .right),
        ColumnSpec(id: "sampleRate", title: "Частота", width: 80, align: .right),
        ColumnSpec(id: "size", title: "Размер", width: 80, align: .right),
        ColumnSpec(id: "dateAdded", title: "Добавлен", width: 130, align: .left),
        ColumnSpec(id: "playCount", title: "Прослушиваний", width: 105, align: .right),
        ColumnSpec(id: "lastPlayed", title: "Последний раз", width: 130, align: .left),
        ColumnSpec(id: "path", title: "Путь", width: 320, align: .left),
    ]

    /// Полный порядок столбцов, включая скрытые по умолчанию.
    static let defaultOrder: [String] = [
        "comment", "artist", "trackNumber", "title", "duration", "fileName",
        "album", "genre", "year", "format", "bitrate", "sampleRate",
        "size", "dateAdded", "playCount", "lastPlayed", "path"
    ]

    static let defaultVisible: Set<String> = [
        "comment", "trackNumber", "title", "duration", "fileName"
    ]

    /// Старый набор по умолчанию — для однократной миграции состояния.
    static let legacyDefaultVisible: Set<String> = [
        "title", "artist", "album", "duration", "format", "dateAdded"
    ]
    static let legacyDefaultOrder: [String] = [
        "title", "artist", "album", "duration", "format", "dateAdded"
    ]

    static func spec(_ id: String) -> ColumnSpec? {
        all.first { $0.id == id }
    }
}

// MARK: - Строки таблицы

enum Row: Equatable {
    case group(key: String, title: String, count: Int, firstIndex: Int)
    case track(index: Int)
}

// MARK: - Сортировка

/// Сравнение треков для сортировки таблицы. Строковые значения сравниваются
/// «натурально»: числа внутри имён файлов («2» и «10», «1.1» и «1.2»)
/// учитываются как числа, а не как последовательность цифр.
enum TrackSorting {
    static func naturalCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = lhs.precomposedStringWithCanonicalMapping
        let b = rhs.precomposedStringWithCanonicalMapping
        return a.localizedStandardCompare(b)
    }

    static func compare(_ a: Track, _ b: Track, columnID: String) -> ComparisonResult {
        switch columnID {
        case "duration":
            return compareValues(a.duration, b.duration)
        case "bitrate":
            return compareValues(a.bitrate, b.bitrate)
        case "sampleRate":
            return compareValues(a.sampleRate, b.sampleRate)
        case "size":
            return compareValues(a.fileSize, b.fileSize)
        case "playCount":
            return compareValues(a.playCount, b.playCount)
        case "dateAdded":
            return compareValues(a.dateAdded, b.dateAdded)
        case "lastPlayed":
            switch (a.lastPlayed, b.lastPlayed) {
            case let (x?, y?): return compareValues(x, y)
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedDescending
            case (_, nil): return .orderedAscending
            }
        default:
            return naturalCompare(a.value(for: columnID), b.value(for: columnID))
        }
    }

    private static func compareValues<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if rhs < lhs { return .orderedDescending }
        return .orderedSame
    }
}

// MARK: - Форматирование

enum Format {
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f
    }()

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// Секунды с точностью до тысячных, без лишних нулей: 1.5, 0.125, 0.
    static func seconds(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        var text = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func playbackTime(_ seconds: Double) -> String {
        let clamped = seconds.isFinite ? max(seconds, 0) : 0
        let totalMillis = Int((clamped * 1000).rounded())
        let total = totalMillis / 1000
        let ms = totalMillis % 1000
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d.%03d", h, m, s, ms) }
        return String(format: "%d:%02d.%03d", m, s, ms)
    }

    static func size(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func date(_ date: Date?) -> String {
        guard let date else { return "—" }
        return dateFormatter.string(from: date)
    }

    static func totalDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h) ч \(m) мин" }
        if m > 0 { return "\(m) мин" }
        return "\(total) сек"
    }
}
