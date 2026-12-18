import SwiftUI
import AppKit

@main
struct TheatrampApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared
    @StateObject private var hotkeys = HotkeySettings.shared

    init() {
        if CommandLine.arguments.contains("--selftest") {
            SelfTest.run()
        }
    }

    var body: some Scene {
        Window("Театральный проигрыватель", id: "main") {
            ContentView()
                .environmentObject(state)
                .environmentObject(hotkeys)
        }
        .defaultSize(width: 1150, height: 700)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Добавить файлы…") { state.openFilesPanel() }
                Button("Добавить папку…") { state.openFolderPanel() }
                Divider()
                Button("Новый плейлист") { state.addPlaylist() }
            }

            CommandGroup(after: .undoRedo) {
                Divider()
                Button("Отменить изменение плейлиста (\(hotkeys.hotkeys[.undo]?.display ?? "⌘Z"))") {
                    state.undo()
                }
                .disabled(!state.canUndo)
            }

            CommandMenu("Воспроизведение") {
                Button("Пауза / продолжить") { state.playSelectedOrToggle() }
                Button("Остановить трек (\(hotkeys.hotkeys[.stop]?.display ?? "S"))") { state.stopFromUserAction() }
                Button("Следующий трек") { state.next(manual: true) }
                Button("Предыдущий трек") { state.previous(manual: true) }
                Divider()
                Button("Вперёд на 5 секунд") { state.seek(by: 5) }
                Button("Назад на 5 секунд") { state.seek(by: -5) }
                Divider()
                Button(state.repeatMode == .all ? "Выключить повтор" : "Повтор плейлиста") {
                    state.toggleRepeatAll()
                }
                Button(state.repeatMode == .one ? "Выключить повтор одного" : "Повтор одного трека") {
                    state.toggleRepeatOne()
                }
                Button(state.shuffle ? "Выключить перемешивание" : "Перемешать") {
                    state.toggleShuffle()
                }
                Divider()
                Button("Громче") { state.setVolume(state.volume + 0.05) }
                Button("Тише") { state.setVolume(state.volume - 0.05) }
                Button("Без звука") { state.toggleMute() }
            }

            CommandGroup(replacing: .importExport) {
                Menu("Экспорт плейлиста") {
                    ForEach(ExportFormat.allCases) { format in
                        Button(format.title) { state.exportCurrent(as: format) }
                    }
                }
            }

            CommandGroup(replacing: .appInfo) {
                Button("О «Театральном проигрывателе»") {
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(hotkeys)
                .environmentObject(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.shared.startServices()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.showMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Окно могло потерять статус key (например, после закрытия листа).
        if NSApp.keyWindow == nil {
            showMainWindow()
        }
    }

    private func showMainWindow() {
        // Сначала активируем приложение: makeKeyAndOrderFront у неактивного
        // приложения делает окно main, но не key, и ввод с клавиатуры теряется.
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain && !(window is NSPanel) {
            // Не даём системе «запомнить» закрытое окно: приложение однооконное.
            window.isRestorable = false
            window.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.saveNow()
    }
}
