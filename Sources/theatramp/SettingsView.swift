import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var hotkeys: HotkeySettings
    @EnvironmentObject var state: AppState

    var body: some View {
        TabView {
            hotkeysTab
                .tabItem { Label("Горячие клавиши", systemImage: "keyboard") }
            aboutTab
                .tabItem { Label("О программе", systemImage: "info.circle") }
        }
        .frame(width: 580, height: 580)
    }

    private var hotkeysTab: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(["Воспроизведение", "Плейлист", "Навигация"], id: \.self) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)

                            ForEach(HotkeyAction.allCases.filter { $0.section == section }) { action in
                                HStack(spacing: 10) {
                                    Text(action.title)
                                        .font(.system(size: 12))
                                    Spacer(minLength: 12)
                                    KeyRecorderView(label: action.title, hotkey: hotkeys.hotkeys[action]) { newValue in
                                        hotkeys.set(newValue, for: action)
                                    }
                                    .frame(width: 150, height: 24)

                                    Button {
                                        hotkeys.set(nil, for: action)
                                    } label: {
                                        Image(systemName: "xmark.circle")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Убрать комбинацию")
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }

            Divider()

            HStack {
                Text("Комбинации работают, пока окно «Театральный проигрыватель» активно. Нажмите на поле и введите сочетание; Esc — отмена.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("Сбросить по умолчанию") {
                    hotkeys.reset()
                }
            }
            .padding(12)
        }
    }

    private var aboutTab: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.tint)
            Text("Театральный проигрыватель")
                .font(.system(size: 24, weight: .heavy, design: .rounded))
            Text("Офлайн-плеер для macOS")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                bullet("Плейлисты с автозапоминанием")
                bullet("Группировка по тегам и именам файлов")
                bullet("Настраиваемые столбцы списка")
                bullet("Комментарии поверх строки трека")
                bullet("Редактор тегов (⌘T)")
                bullet("Громкость привязана к системной")
                bullet("Медиаклавиши и горячие клавиши")
                bullet("Экспорт в M3U8, M3U, PLS, XSPF, JSON и CSV")
            }
            .padding(.top, 8)

            Spacer()

            Text(versionText)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           !build.isEmpty, build != "0" {
            return "Версия \(version) (\(build))"
        }
        return "Версия \(version)"
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•")
            Text(text)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

// MARK: - Запись комбинации

struct KeyRecorderView: NSViewRepresentable {
    let label: String
    let hotkey: Hotkey?
    let onChange: (Hotkey?) -> Void

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.actionName = label
        view.hotkey = hotkey
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: RecorderView, context: Context) {
        nsView.onChange = onChange
        nsView.actionName = label
        if !nsView.isRecording, nsView.hotkey != hotkey {
            nsView.hotkey = hotkey
        }
    }
}

final class RecorderView: NSView {
    var actionName: String = "" {
        didSet { updateAccessibility() }
    }
    var hotkey: Hotkey? {
        didSet {
            needsDisplay = true
            updateAccessibility()
        }
    }
    var onChange: ((Hotkey?) -> Void)?
    private(set) var isRecording = false {
        didSet {
            needsDisplay = true
            updateAccessibility()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }

    private func updateAccessibility() {
        setAccessibilityLabel(actionName.isEmpty ? "Комбинация клавиш" : "Комбинация: \(actionName)")
        setAccessibilityValue(isRecording ? "Запись" : (hotkey?.display ?? "Не задано"))
        setAccessibilityHelp("Нажмите, чтобы записать новую комбинацию. Esc — отмена.")
    }

    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        isRecording = true
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        if isRecording {
            NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        } else {
            NSColor.textBackgroundColor.setFill()
        }
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = isRecording ? 1.5 : 1
        path.stroke()

        let text: String
        if isRecording {
            text = "Нажмите комбинацию…"
        } else if let hotkey {
            text = hotkey.display
        } else {
            text = "Не задано"
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: isRecording ? .semibold : .regular),
            .foregroundColor: isRecording ? NSColor.controlAccentColor : (hotkey == nil ? NSColor.tertiaryLabelColor : NSColor.labelColor),
            .paragraphStyle: style,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let height = string.size().height
        string.draw(in: NSRect(x: rect.minX + 6,
                               y: rect.midY - height / 2,
                               width: rect.width - 12,
                               height: height))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isRecording = true
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 {
            isRecording = false
            window?.makeFirstResponder(nil)
            needsDisplay = true
            return
        }
        let recorded = Hotkey(event: event)
        hotkey = recorded
        onChange?(recorded)
        isRecording = false
        window?.makeFirstResponder(nil)
        needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        needsDisplay = true
        return true
    }
}
