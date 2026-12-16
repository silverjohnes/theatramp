import SwiftUI
import AppKit

// MARK: - Окно редактора тегов

@MainActor
final class TagEditorWindowController: NSObject, NSWindowDelegate {
    static let windowIdentifier = "theatramp.tagEditor"

    private var panel: NSPanel?

    func show(track: Track, state: AppState) {
        close()
        let view = TagEditorView(track: track)
            .environmentObject(state)
        let hosting = NSHostingController(rootView: view)
        let size = NSSize(width: 480, height: 468)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable],
                            backing: .buffered,
                            defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier(Self.windowIdentifier)
        panel.title = "Редактор тегов — Театральный проигрыватель"
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .windowBackgroundColor
        panel.contentViewController = hosting
        panel.setContentSize(size)
        panel.delegate = self

        if let parent = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) && $0.title == "Театральный проигрыватель" }) {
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

// MARK: - Вид редактора

private enum TagField: Hashable {
    case title, artist, album, genre, year, trackNumber, comment
}

struct TagEditorView: View {
    @EnvironmentObject var state: AppState
    let track: Track

    @State private var tags: TrackTags
    @FocusState private var focusedField: TagField?

    init(track: Track) {
        self.track = track
        _tags = State(initialValue: TrackTags(
            title: track.title,
            artist: track.artist,
            album: track.album,
            genre: track.genre,
            year: track.year,
            trackNumber: track.trackNumber,
            comment: track.comment
        ))
    }

    private var writable: Bool { TagIO.isWritable(track.url) }

    private var formatLabel: String {
        let ext = track.url.pathExtension.uppercased()
        return track.format.isEmpty ? ext : track.format
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            bodyContent
            Divider()
            buttonBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: 480, height: 468)
        .onAppear {
            focusedField = writable ? .title : nil
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "tag")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Теги файла")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(formatLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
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

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !writable {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Формат \(formatLabel) не поддерживает запись тегов")
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                )
            }

            row("Название", field: $tags.title, focus: .title, placeholder: "Название трека")
            row("Исполнитель", field: $tags.artist, focus: .artist, placeholder: "Исполнитель")
            row("Альбом", field: $tags.album, focus: .album, placeholder: "Альбом")
            row("Жанр", field: $tags.genre, focus: .genre, placeholder: "Жанр")
            HStack(spacing: 10) {
                row("Год", field: $tags.year, focus: .year, placeholder: "2020", width: 82, showSpacer: false)
                row("Номер трека", field: $tags.trackNumber, focus: .trackNumber,
                    placeholder: "1/12", width: 82, showSpacer: false)
                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: 10) {
                Text("Комментарий")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 104, alignment: .trailing)
                    .padding(.top, 4)
                TextEditor(text: $tags.comment)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .textBackgroundColor))
                    .frame(height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                    .focused($focusedField, equals: .comment)
                    .accessibilityLabel("Комментарий")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ label: String, field: Binding<String>, focus: TagField,
                     placeholder: String, width: CGFloat? = nil,
                     showSpacer: Bool = true) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 104, alignment: .trailing)
            TextField(placeholder, text: field)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(label)
            if showSpacer, width != nil { Spacer(minLength: 0) }
        }
    }

    // MARK: Кнопки

    private var buttonBar: some View {
        HStack(spacing: 10) {
            Text("Esc — отмена · ↩ — сохранить")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Отмена") {
                state.closeTagEditor()
            }
            .keyboardShortcut(.cancelAction)

            Button("Сохранить") {
                if state.saveTags(trackID: track.id, tags: tags) {
                    state.closeTagEditor()
                }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(!writable)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}
