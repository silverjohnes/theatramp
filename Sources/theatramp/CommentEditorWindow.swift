import SwiftUI
import AppKit

// MARK: - Окно редактирования комментария

@MainActor
final class CommentEditorWindowController: NSObject, NSWindowDelegate {
    static let windowIdentifier = "theatramp.commentEditor"

    private var panel: NSPanel?

    func show(track: Track, state: AppState) {
        close()
        let view = CommentEditorView(track: track)
            .environmentObject(state)
        let hosting = NSHostingController(rootView: view)
        let size = NSSize(width: 520, height: 360)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered,
                            defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier(Self.windowIdentifier)
        panel.title = "Редактор комментария — Театральный проигрыватель"
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 420, height: 260)
        panel.backgroundColor = .windowBackgroundColor
        panel.contentViewController = hosting
        panel.setContentSize(size)
        panel.delegate = self

        if let parent = NSApp.windows.first(where: {
            $0.isVisible && !($0 is NSPanel) && $0.title == "Театральный проигрыватель"
        }) {
            let origin = NSPoint(x: parent.frame.midX - size.width / 2,
                                 y: parent.frame.midY - size.height / 2)
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
    }
}

// MARK: - Вид редактора комментария

struct CommentEditorView: View {
    @EnvironmentObject var state: AppState
    let track: Track
    @State private var text: String
    @FocusState private var focused: Bool

    init(track: Track) {
        self.track = track
        _text = State(initialValue: track.comment)
    }

    private var lineCount: Int {
        max(1, text.components(separatedBy: "\n").count)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            editor
            Divider()
            buttonBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 420, minHeight: 260)
        .onAppear { focused = true }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.bubble")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(track.displayArtist)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("Строк: \(lineCount)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                )
                .focused($focused)
                .accessibilityLabel("Комментарий")
            if text.isEmpty {
                Text("Введите комментарий. Можно использовать несколько строк…")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
                    .allowsHitTesting(false)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var buttonBar: some View {
        HStack(spacing: 10) {
            Text("Многострочный комментарий · ⌘↩ — сохранить")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Отмена") {
                state.closeCommentEditor()
            }
            .keyboardShortcut(.cancelAction)

            Button("Сохранить") {
                state.saveComment(trackID: track.id, text: text)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}
