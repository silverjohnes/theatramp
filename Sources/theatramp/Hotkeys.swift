import AppKit
import Combine
import SwiftUI

// MARK: - Действия

enum HotkeyAction: String, CaseIterable, Identifiable, Codable {
    case playPause
    case stop
    case nextTrack
    case previousTrack
    case volumeUp
    case volumeDown
    case mute
    case seekForward
    case seekBackward
    case repeatAll
    case repeatOne
    case shuffle
    case renamePlaylist
    case newPlaylist
    case addFiles
    case exportPlaylist
    case focusSearch
    case editComment
    case editTag
    case deleteTrack
    case moveUp
    case moveDown
    case undo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playPause: return "Пауза / продолжить"
        case .stop: return "Остановить трек"
        case .nextTrack: return "Следующий трек"
        case .previousTrack: return "Предыдущий трек"
        case .volumeUp: return "Громче"
        case .volumeDown: return "Тише"
        case .mute: return "Без звука"
        case .seekForward: return "Вперёд на 5 секунд"
        case .seekBackward: return "Назад на 5 секунд"
        case .repeatAll: return "Повтор плейлиста"
        case .repeatOne: return "Повтор одного трека"
        case .shuffle: return "Перемешать"
        case .renamePlaylist: return "Переименовать плейлист"
        case .newPlaylist: return "Новый плейлист"
        case .addFiles: return "Добавить файлы"
        case .exportPlaylist: return "Экспорт плейлиста"
        case .focusSearch: return "Поиск по списку"
        case .editComment: return "Редактировать комментарий"
        case .editTag: return "Редактировать тег"
        case .deleteTrack: return "Удалить трек"
        case .moveUp: return "Переместить трек вверх"
        case .moveDown: return "Переместить трек вниз"
        case .undo: return "Отменить изменение плейлиста"
        }
    }

    var section: String {
        switch self {
        case .playPause, .stop, .nextTrack, .previousTrack, .volumeUp, .volumeDown, .mute,
             .seekForward, .seekBackward, .repeatAll, .repeatOne, .shuffle:
            return "Воспроизведение"
        case .renamePlaylist, .newPlaylist, .addFiles, .exportPlaylist, .deleteTrack,
             .moveUp, .moveDown, .editComment, .editTag, .undo:
            return "Плейлист"
        case .focusSearch:
            return "Навигация"
        }
    }
}

// MARK: - Комбинация

struct Hotkey: Codable, Equatable, Hashable {
    var keyCode: UInt16
    var modifiers: UInt
    var display: String

    var flags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers)
    }

    init(keyCode: UInt16, flags: NSEvent.ModifierFlags, name: String) {
        self.keyCode = keyCode
        self.modifiers = flags.intersection(Hotkey.interesting).rawValue
        self.display = Hotkey.symbols(flags) + name
    }

    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Hotkey.interesting)
        self.keyCode = event.keyCode
        self.modifiers = flags.rawValue
        let name = Hotkey.keyName(keyCode: event.keyCode,
                                  characters: event.charactersIgnoringModifiers)
        self.display = Hotkey.symbols(flags) + name
    }

    static let interesting: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    func matches(_ event: NSEvent) -> Bool {
        let eventFlags = event.modifierFlags.intersection(Hotkey.interesting).rawValue
        return event.keyCode == keyCode && eventFlags == modifiers
    }

    static func symbols(_ flags: NSEvent.ModifierFlags) -> String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s
    }

    static func keyName(keyCode: UInt16, characters: String?) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36: return "↩"
        case 48: return "⇥"
        case 51: return "⌫"
        case 117: return "⌦"
        case 53: return "⎋"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 115: return "↖"
        case 119: return "↘"
        case 116: return "⇞"
        case 121: return "⇟"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        default:
            let chars = (characters ?? "").uppercased()
            return chars.isEmpty ? "?" : chars
        }
    }

    static func make(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], _ name: String) -> Hotkey {
        Hotkey(keyCode: keyCode, flags: flags, name: name)
    }

    static let defaults: [HotkeyAction: Hotkey] = [
        .playPause: .make(49, [], "Space"),
        .stop: .make(1, [], "S"),
        .nextTrack: .make(124, [.command], "→"),
        .previousTrack: .make(123, [.command], "←"),
        .volumeUp: .make(126, [.command], "↑"),
        .volumeDown: .make(125, [.command], "↓"),
        .mute: .make(46, [], "M"),
        .seekForward: .make(124, [.option], "→"),
        .seekBackward: .make(123, [.option], "←"),
        .repeatAll: .make(15, [], "R"),
        .repeatOne: .make(15, [.shift], "R"),
        .shuffle: .make(1, [.shift], "S"),
        .renamePlaylist: .make(15, [.command], "R"),
        .newPlaylist: .make(45, [.command], "N"),
        .addFiles: .make(31, [.command], "O"),
        .exportPlaylist: .make(14, [.command], "E"),
        .focusSearch: .make(3, [.command], "F"),
        .editComment: .make(8, [.command, .shift], "C"),
        .editTag: .make(17, [.command], "T"),
        .deleteTrack: .make(51, [], "⌫"),
        .moveUp: .make(126, [.command, .option], "↑"),
        .moveDown: .make(125, [.command, .option], "↓"),
        .undo: .make(6, [.command], "Z"),
    ]
}

// MARK: - Подписи сочетаний в меню

extension Hotkey {
    /// Название клавиши без символов модификаторов: «T», «↑», «Space» и т. п.
    var keyToken: String {
        var token = display
        let modifierSymbols: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        while let first = token.first, modifierSymbols.contains(first) {
            token.removeFirst()
        }
        return token
    }

    /// Сочетание для SwiftUI-меню (contextMenu, кнопки с keyboardShortcut).
    var swiftUIShortcut: (key: KeyEquivalent, modifiers: EventModifiers)? {
        let key: KeyEquivalent
        switch keyToken {
        case "Space": key = .space
        case "↩": key = .return
        case "⇥": key = .tab
        case "⌫": key = .delete
        case "⌦": key = .deleteForward
        case "⎋": key = .escape
        case "←": key = .leftArrow
        case "→": key = .rightArrow
        case "↑": key = .upArrow
        case "↓": key = .downArrow
        case "↖": key = .home
        case "↘": key = .end
        case "⇞": key = .pageUp
        case "⇟": key = .pageDown
        default:
            let lower = keyToken.lowercased()
            guard lower.count == 1, let character = lower.first else { return nil }
            key = KeyEquivalent(character)
        }
        var modifiers: EventModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return (key, modifiers)
    }

    /// Сочетание для пункта NSMenu (TrackTable, заголовки столбцов).
    var appKitShortcut: (key: String, modifiers: NSEvent.ModifierFlags)? {
        let key: String
        switch keyToken {
        case "Space": key = " "
        case "↩": key = "\r"
        case "⇥": key = "\t"
        case "⌫": key = String(UnicodeScalar(0x08)!)
        case "⌦": key = String(UnicodeScalar(0xF728)!)
        case "⎋": key = String(UnicodeScalar(0x1B)!)
        case "←": key = String(UnicodeScalar(0xF702)!)
        case "→": key = String(UnicodeScalar(0xF703)!)
        case "↑": key = String(UnicodeScalar(0xF700)!)
        case "↓": key = String(UnicodeScalar(0xF701)!)
        case "↖": key = String(UnicodeScalar(0xF729)!)
        case "↘": key = String(UnicodeScalar(0xF72B)!)
        case "⇞": key = String(UnicodeScalar(0xF72C)!)
        case "⇟": key = String(UnicodeScalar(0xF72D)!)
        default:
            let lower = keyToken.lowercased()
            guard lower.count == 1 else { return nil }
            key = lower
        }
        return (key, flags)
    }
}

// MARK: - Настройки горячих клавиш

@MainActor
final class HotkeySettings: ObservableObject {
    static let shared = HotkeySettings()

    @Published var hotkeys: [HotkeyAction: Hotkey] {
        didSet { save() }
    }

    // MIGRATION(megamp -> theatramp): сборки 85–89.
    // После сборки 89 блок миграции горячих клавиш можно закомментировать.
    static let defaultsKey = "theatramp.hotkeys.v1"
    private static let legacyDefaultsKey = "megamp.hotkeys.v1"
    private static let legacyBundleIdentifier = "com.megamp.player"

    static func migrateLegacyHotkeysIfNeeded(defaults: UserDefaults = .standard,
                                             legacyData: Data?,
                                             buildNumber: Int = AppState.buildNumber) -> Bool {
        guard buildNumber >= AppState.legacyMigrationFirstBuild,
              buildNumber <= AppState.legacyMigrationLastBuild else { return false }
        guard defaults.data(forKey: defaultsKey) == nil,
              let legacyData, !legacyData.isEmpty else { return false }
        defaults.set(legacyData, forKey: defaultsKey)
        return true
    }

    private static func legacyHotkeyData() -> Data? {
        if let suite = UserDefaults(suiteName: legacyBundleIdentifier),
           let data = suite.data(forKey: legacyDefaultsKey) {
            return data
        }
        if let domain = UserDefaults.standard.persistentDomain(forName: legacyBundleIdentifier),
           let data = domain[legacyDefaultsKey] as? Data {
            return data
        }
        return UserDefaults.standard.data(forKey: legacyDefaultsKey)
    }

    private init() {
        if !AppState.isSelfTestProcess {
            _ = Self.migrateLegacyHotkeysIfNeeded(legacyData: Self.legacyHotkeyData())
        }
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([HotkeyAction: Hotkey].self, from: data) {
            hotkeys = decoded
        } else {
            hotkeys = Hotkey.defaults
        }
        // Действие «Стоп» появилось позже; раньше S занимало перемешивание.
        if hotkeys[.stop] == nil {
            hotkeys[.stop] = Hotkey.defaults[.stop]
            if hotkeys[.shuffle] == Hotkey.make(1, [], "S") {
                hotkeys[.shuffle] = Hotkey.defaults[.shuffle]
            }
        }
        // добираем новые действия, появившиеся в обновлении
        for (action, key) in Hotkey.defaults where hotkeys[action] == nil {
            hotkeys[action] = key
        }
    }

    func set(_ hotkey: Hotkey?, for action: HotkeyAction) {
        if let hotkey {
            hotkeys[action] = hotkey
        } else {
            hotkeys.removeValue(forKey: action)
        }
    }

    func reset() {
        hotkeys = Hotkey.defaults
    }

    func action(for event: NSEvent) -> HotkeyAction? {
        for (action, key) in hotkeys where key.matches(event) {
            return action
        }
        return nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hotkeys) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - Перехват клавиш

@MainActor
final class HotkeyCenter {
    private weak var state: AppState?
    private var monitor: Any?

    init(state: AppState) {
        self.state = state
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let state else { return event }
        if NSApp.modalWindow != nil { return event }
        let keyWindowID = NSApp.keyWindow?.identifier?.rawValue
        if keyWindowID == TagEditorWindowController.windowIdentifier
            || keyWindowID == CommentEditorWindowController.windowIdentifier {
            return event
        }
        if NSApp.keyWindow?.firstResponder is RecorderView { return event }
        if event.isARepeat {
            // повтор допустим только для изменения громкости и перемотки
            let repeatable: Set<HotkeyAction> = [.volumeUp, .volumeDown, .seekForward, .seekBackward]
            guard let action = HotkeySettings.shared.action(for: event), repeatable.contains(action) else {
                return event
            }
            _ = state.handleHotkey(action)
            return nil
        }

        // не перехватываем обычный ввод в текстовых полях
        let editingText = NSApp.keyWindow?.firstResponder is NSTextView
        if editingText {
            let mods = event.modifierFlags.intersection(Hotkey.interesting)
            if mods.isEmpty { return event }
            if HotkeySettings.shared.action(for: event) == .undo { return event }
        }

        guard let action = HotkeySettings.shared.action(for: event) else { return event }
        return state.handleHotkey(action) ? nil : event
    }
}
