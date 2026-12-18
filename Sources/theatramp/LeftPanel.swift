import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LeftPanel: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var hotkeys: HotkeySettings

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    playlistList
                    Divider().padding(.vertical, 6)
                    nameSection
                    currentTrackInfo
                    Spacer(minLength: 8)
                    stopFadeSection
                    PlayerSection(player: state.player)
                        .padding(.horizontal, 8)
                    playerOptions
                    volumeSection(padHeight: proxy.size.height < 620 ? 78 : 108)
                    repeatSection
                    statusSection
                }
                .frame(minWidth: 0,
                       maxWidth: .infinity,
                       minHeight: proxy.size.height,
                       alignment: .topLeading)
            }
        }
        .frame(minWidth: 210, idealWidth: 290, maxWidth: 360)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Театральный проигрыватель")
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                state.addPlaylist()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Новый плейлист (⌘N)")

            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Настройки")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var playlistList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(state.playlists) { playlist in
                    playlistRow(playlist)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(maxHeight: 130)
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        let isCurrent = playlist.id == state.currentPlaylistID
        return HStack(spacing: 6) {
            Image(systemName: isCurrent ? "music.note.list" : "list.bullet")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
            Text(playlist.name)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(playlist.tracks.count)")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(isCurrent ? Color.accentColor.opacity(0.14) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            state.selectPlaylist(playlist.id)
        }
        .contextMenu {
            contextButton("Переименовать", hotkey: .renamePlaylist) {
                state.selectPlaylist(playlist.id)
                state.renameToken += 1
            }
            Button("Дублировать") {
                state.duplicatePlaylist(id: playlist.id)
            }
            Menu("Экспорт") {
                ForEach(ExportFormat.allCases) { format in
                    if format == .m3u8 {
                        contextButton(format.title, hotkey: .exportPlaylist) {
                            state.selectPlaylist(playlist.id)
                            state.exportCurrent(as: format)
                        }
                    } else {
                        Button(format.title) {
                            state.selectPlaylist(playlist.id)
                            state.exportCurrent(as: format)
                        }
                    }
                }
            }
            Divider()
            Button("Удалить", role: .destructive) {
                state.deletePlaylist(id: playlist.id)
            }
            .disabled(state.playlists.count <= 1)
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
            handleFileDrop(providers: providers, playlistID: playlist.id)
        }
    }

    @ViewBuilder
    private func contextButton(_ title: String,
                               hotkey: HotkeyAction,
                               action: @escaping () -> Void) -> some View {
        if let shortcut = hotkeys.hotkeys[hotkey]?.swiftUIShortcut {
            Button(title, action: action)
                .keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
        } else {
            Button(title, action: action)
        }
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            PlaylistNameField(
                text: Binding(
                    get: { state.currentPlaylist?.name ?? "" },
                    set: { state.renameCurrentPlaylist($0) }
                ),
                focusToken: state.renameToken
            )
            .frame(height: 26)
            .help("Название плейлиста (⌘R — переименовать)")

            let count = state.currentPlaylist?.tracks.count ?? 0
            let duration = state.currentPlaylist?.totalDuration ?? 0
            Text("\(count) треков · \(Format.totalDuration(duration))")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .contextMenu {
            contextButton("Переименовать", hotkey: .renamePlaylist) {
                state.renameToken += 1
            }
            Button("Дублировать плейлист") {
                if let id = state.currentPlaylistID { state.duplicatePlaylist(id: id) }
            }
            Menu("Экспорт") {
                ForEach(ExportFormat.allCases) { format in
                    if format == .m3u8 {
                        contextButton(format.title, hotkey: .exportPlaylist) {
                            state.exportCurrent(as: format)
                        }
                    } else {
                        Button(format.title) { state.exportCurrent(as: format) }
                    }
                }
            }
            Divider()
            Button("Удалить плейлист", role: .destructive) {
                if let id = state.currentPlaylistID { state.deletePlaylist(id: id) }
            }
            .disabled(state.playlists.count <= 1)
        }
    }

    private var currentTrackInfo: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let track = state.currentTrack {
                Text(track.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(track.displayArtist)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !track.comment.isEmpty {
                    Text(track.comment)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 2)
                }
            } else {
                Text("Ничего не играет")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    /// Общая настройка «Интенсивность затухания (при стопе)» 0–5,
    /// расположенная по центру над кнопками Play и Stop.
    private var stopFadeSection: some View {
        VStack(spacing: 3) {
            Text("Интенсивность затухания (при стопе)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .center)
            HStack(spacing: 7) {
                Text("0")
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Slider(value: Binding(
                    get: { state.stopFadeIntensity },
                    set: { state.setStopFadeIntensity($0) }
                ), in: 0...5, step: 0.1)
                .controlSize(.small)
                .accessibilityLabel("Интенсивность затухания (при стопе)")
                .accessibilityValue(String(format: "%.1f с", state.stopFadeIntensity))
                Text("5")
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Text(String(format: "%.1f с", state.stopFadeIntensity))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .help("Затухание при остановке: 0 — без затухания, 1 — 1 с, 2 — 2 с, ..., 5 — 5 с. Общее для всех треков")
    }

    private var playerOptions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                stopAfterCurrentToggle
                Spacer(minLength: 8)
                selectNextOnPlayToggle
            }
            VStack(alignment: .leading, spacing: 3) {
                stopAfterCurrentToggle
                selectNextOnPlayToggle
            }
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .font(.system(size: 10))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var stopAfterCurrentToggle: some View {
        Toggle("Останов. после текущ", isOn: $state.stopAfterCurrentEnabled)
            .help("Останавливать воспроизведение после каждого трека")
            .accessibilityLabel("Останов. после текущ")
    }

    private var selectNextOnPlayToggle: some View {
        Toggle("Выделять след", isOn: $state.selectNextOnPlayEnabled)
            .help("Выделять следующий трек после начала воспроизведения предыдущего")
            .accessibilityLabel("Выделять след")
    }

    private func volumeSection(padHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: padHeight < 100 ? 6 : 8) {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 9, weight: .semibold))
                Text("Громкость")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if state.volume == 0 {
                    Text("Без звука")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                }
            }
            .foregroundStyle(.secondary)
            offsetRow
            individualVolumeRow
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    volumeButtons
                    PlaybackSpeedButtons(player: state.player)
                }
                VStack(spacing: 6) {
                    volumeButtons
                    PlaybackSpeedButtons(player: state.player)
                        .frame(maxWidth: .infinity)
                }
            }
            GeometryReader { geometry in
                let spacing: CGFloat = 6
                let totalWidth = max(geometry.size.width - spacing, 1)
                HStack(spacing: spacing) {
                    VolumePad(
                        value: Binding(
                            get: { state.volume },
                            set: { state.setVolume($0) }
                        ),
                        scaleMax: 1.0,
                        accessibilityLabel: "Общая громкость"
                    )
                    .frame(width: totalWidth * 0.66, height: padHeight)
                    VolumePad(
                        value: Binding(
                            get: { state.individualVolumeTrack?.gain ?? 1.0 },
                            set: { value in
                                guard let target = state.individualVolumeTrack else { return }
                                state.setIndividualVolume(percent: Int((value * 100).rounded()),
                                                          for: target.id)
                            }
                        ),
                        scaleMax: PlayerEngine.maxTrackGain,
                        accessibilityLabel: "Индивидуальная громкость трека",
                        padEnabled: state.individualVolumeTrack != nil
                    )
                    .frame(width: totalWidth * 0.34, height: padHeight)
                }
            }
            .frame(height: padHeight)
            Text("Слева общая громкость · справа громкость трека (0–500%)")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, padHeight < 100 ? 8 : 10)
    }

    private var volumeButtons: some View {
        HStack(spacing: 6) {
            VolumeControlButton(systemImage: "minus", help: "Тише на 6%") {
                state.setVolume(state.volume - 0.06)
            }
            VolumeControlButton(
                systemImage: state.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                help: state.volume == 0 ? "Включить звук (M)" : "Без звука (M)",
                highlighted: state.volume == 0
            ) {
                state.toggleMute()
            }
            VolumeControlButton(systemImage: "plus", help: "Громче на 6%") {
                state.setVolume(state.volume + 0.06)
            }
        }
        .frame(minWidth: 102, idealWidth: 102, maxWidth: .infinity)
    }

    private func noiseCheckbox(_ target: Track?) -> some View {
        let enabled = target?.noiseReduction ?? false
        return Toggle("убрать шум", isOn: Binding(
            get: { enabled },
            set: { value in
                if let target {
                    state.setNoiseReduction(value, for: target.id)
                }
            }
        ))
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .font(.system(size: 10))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .disabled(target == nil)
        .help(target.map {
            "Фильтрация шипения для «\($0.title)»"
        } ?? "Выберите трек, чтобы включить фильтрацию шипения")
    }

    private func offsetField(_ target: Track?, isStart: Bool, width: CGFloat) -> some View {
        let seconds = isStart ? target?.startOffset : target?.endOffset
        return OffsetField(
            seconds: seconds,
            enabled: target != nil,
            label: isStart ? "Отступ с начала трека, с" : "Отступ в конце трека, с"
        ) { value in
            if let target {
                if isStart {
                    state.setIndividualOffsets(startOffset: value,
                                               endOffset: target.endOffset,
                                               for: target.id)
                } else {
                    state.setIndividualOffsets(startOffset: target.startOffset,
                                               endOffset: value,
                                               for: target.id)
                }
            }
        }
        .frame(width: width, height: 22)
    }

    private func fadeCheckbox(_ target: Track?, isStart: Bool, width: CGFloat) -> some View {
        let enabled = isStart ? (target?.fadeIn ?? false) : (target?.fadeOut ?? true)
        return Toggle("", isOn: Binding(
            get: { enabled },
            set: { value in
                if let target {
                    if isStart {
                        state.setTrackFades(fadeIn: value,
                                            fadeOut: target.fadeOut,
                                            for: target.id)
                    } else {
                        state.setTrackFades(fadeIn: target.fadeIn,
                                            fadeOut: value,
                                            for: target.id)
                    }
                }
            }
        ))
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .labelsHidden()
        .disabled(target == nil)
        .frame(width: width, height: 16)
        .help(isStart ? "Плавное нарастание громкости в начале трека"
                      : "Плавное затухание перед отступом в конце трека")
        .accessibilityLabel(isStart ? "Затухание в начале" : "Затухание в конце")
    }

    private func repeatUntilStopCheckbox(_ target: Track?) -> some View {
        let enabled = target?.repeatUntilStop ?? false
        return Toggle("повторять трек до стопа", isOn: Binding(
            get: { enabled },
            set: { value in
                if let target {
                    state.setRepeatUntilStop(value, for: target.id)
                }
            }
        ))
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .font(.system(size: 10))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .disabled(target == nil)
        .help(target.map {
            "Повторять трек «\($0.title)» по кругу, пока его не остановят"
        } ?? "Выберите трек, чтобы включить повтор до стопа")
    }

    private var noiseSliderRow: some View {
        let target = state.individualVolumeTrack
        let noiseEnabled = target?.noiseReduction ?? false
        let noisePercent = Int(((target?.noiseReductionIntensity ?? 0.5) * 100).rounded())
        return HStack(spacing: 5) {
            Text("шумодав")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Slider(value: Binding(
                get: { Double(noisePercent) },
                set: { value in
                    if let target {
                        state.setNoiseReductionIntensity(value / 100, for: target.id)
                    }
                }
            ), in: 0...100)
            .controlSize(.small)
            .disabled(!noiseEnabled)
            .accessibilityLabel("Интенсивность шумодава")
            .help(noiseEnabled
                  ? "Интенсивность шумодава: \(noisePercent)%"
                  : "Сначала включите «убрать шум»")
            Text("\(noisePercent)%")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .opacity(noiseEnabled ? 1 : 0.45)
    }

    private var offsetRow: some View {
        let target = state.individualVolumeTrack
        return ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    noiseCheckbox(target)
                    Spacer(minLength: 0)
                    offsetField(target, isStart: true, width: 48)
                    Text("с.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 11, alignment: .leading)
                    Text("отступ")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 52, alignment: .center)
                    offsetField(target, isStart: false, width: 48)
                    Text("с.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 11, alignment: .leading)
                }
                HStack(spacing: 2) {
                    Spacer(minLength: 0)
                    fadeCheckbox(target, isStart: true, width: 48)
                    Text("").frame(width: 11)
                    Text("затухание")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 52, alignment: .center)
                    fadeCheckbox(target, isStart: false, width: 48)
                    Text("").frame(width: 11)
                }
                noiseSliderRow
                repeatUntilStopCheckbox(target)
            }
            VStack(alignment: .leading, spacing: 4) {
                noiseCheckbox(target)
                HStack(spacing: 2) {
                    Text("отступ")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 44, alignment: .leading)
                    offsetField(target, isStart: true, width: 44)
                    Text("с.")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 9, alignment: .leading)
                    Spacer(minLength: 0)
                    offsetField(target, isStart: false, width: 44)
                    Text("с.")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 9, alignment: .leading)
                }
                HStack(spacing: 2) {
                    Spacer(minLength: 0)
                    fadeCheckbox(target, isStart: true, width: 44)
                    Text("").frame(width: 9)
                    Text("затухание")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 44, alignment: .center)
                    fadeCheckbox(target, isStart: false, width: 44)
                    Text("").frame(width: 9)
                }
                noiseSliderRow
                repeatUntilStopCheckbox(target)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .help(target.map {
            "Отступы трека «\($0.title)»: с начала \(Format.seconds($0.startOffset)) с, в конце \(Format.seconds($0.endOffset)) с (до 0,001 с)"
        } ?? "Выберите трек, чтобы задать отступы воспроизведения")
    }

    private var individualVolumeLabel: some View {
        Text("Индивидуальная громкость")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.78)
    }

    private func individualVolumeField(_ target: Track?) -> some View {
        let percent = target.map { Int(($0.gain * 100).rounded()) }
        return HStack(spacing: 4) {
            IndividualVolumeField(
                percent: percent,
                enabled: target != nil
            ) { value in
                if let target {
                    state.setIndividualVolume(percent: value, for: target.id)
                }
            }
            .frame(width: 54, height: 22)
            Text("%")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var individualVolumeRow: some View {
        let target = state.individualVolumeTrack
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Spacer(minLength: 4)
                individualVolumeLabel
                individualVolumeField(target)
            }
            VStack(alignment: .leading, spacing: 3) {
                individualVolumeLabel
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    individualVolumeField(target)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .help(target.map { "Громкость трека «\($0.title)» (0–500%)" }
            ?? "Выберите трек, чтобы задать индивидуальную громкость")
    }

    private var repeatSection: some View {
        HStack(spacing: 6) {
            VolumeControlButton(
                systemImage: state.repeatMode == .one ? "repeat.1" : "repeat",
                help: repeatHelp,
                highlighted: state.repeatMode != .off,
                highlightColor: .accentColor
            ) {
                state.cycleRepeatMode()
            }
            .accessibilityValue(repeatModeValue)
            VolumeControlButton(
                systemImage: "forward.end.fill",
                help: state.playNextEnabled
                    ? "Играть следующий: включено (нажмите, чтобы играть по одному)"
                    : "Играть следующий: выключено (треки играют по одному)",
                highlighted: state.playNextEnabled,
                highlightColor: .accentColor
            ) {
                state.togglePlayNext()
            }
            .accessibilityValue(state.playNextEnabled ? "включено" : "выключено")
            VolumeControlButton(
                systemImage: "shuffle",
                help: shuffleHelp,
                highlighted: state.shuffle,
                highlightColor: .accentColor
            ) {
                state.toggleShuffle()
            }
            .accessibilityValue(state.shuffle ? "включено" : "выключено")
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var shuffleHelp: String {
        let hotkey = hotkeys.hotkeys[.shuffle]?.display
        let suffix = hotkey.map { " (\($0))" } ?? ""
        return (state.shuffle ? "Перемешивание включено" : "Перемешать") + suffix
    }

    private var repeatHelp: String {
        switch state.repeatMode {
        case .off: return "Повтор: выключен"
        case .all: return "Повтор плейлиста (нажмите для повтора одного трека)"
        case .one: return "Повтор одного трека (нажмите, чтобы выключить)"
        }
    }

    private var repeatModeValue: String {
        switch state.repeatMode {
        case .off: return "выключен"
        case .all: return "плейлист"
        case .one: return "один трек"
        }
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let progress = state.importState {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .controlSize(.small)
                Text("Импорт \(progress.done) из \(progress.total)")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            } else if !state.status.isEmpty {
                Text(state.status)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            } else {
                Text("\(playPauseKeyLabel) — пауза / продолжить · \(stopKeyLabel) — остановить трек · ⌘R — имя · ⌘, — настройки")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var playPauseKeyLabel: String {
        let display = hotkeys.hotkeys[.playPause]?.display ?? "Space"
        return display == "Space" ? "Пробел" : display
    }

    private var stopKeyLabel: String {
        hotkeys.hotkeys[.stop]?.display ?? "S"
    }

    private func handleFileDrop(providers: [NSItemProvider], playlistID: UUID) -> Bool {
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let value = item as? URL {
                    url = value
                } else if let string = item as? String {
                    url = URL(string: string)
                }
                guard let url else { return }
                Task { @MainActor in
                    state.importFiles([url], at: nil, playlistID: playlistID)
                }
            }
        }
        return handled
    }
}

// MARK: - Поле названия плейлиста

/// NSTextField для названия: позволяет надёжно передать фокус по ⌘R.
struct PlaylistNameField: NSViewRepresentable {
    @Binding var text: String
    let focusToken: Int

    func makeCoordinator() -> Coordinator {
        // Запоминаем текущий токен, чтобы при первом появлении поле
        // не забирало фокус у списка треков.
        Coordinator(text: $text, focusToken: focusToken)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = NSFont.systemFont(ofSize: 19, weight: .bold)
        field.placeholderString = "Название плейлиста"
        field.stringValue = text
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.commit(_:))
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(field)
                field.currentEditor()?.selectAll(nil)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var lastFocusToken: Int?

        init(text: Binding<String>, focusToken: Int) {
            self.text = text
            self.lastFocusToken = focusToken
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        @objc func commit(_ sender: NSTextField) {
            text.wrappedValue = sender.stringValue
            finishEditing(sender)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                // Esc: выходим из редактирования и возвращаем фокус списку,
                // иначе следующие нажатия (Space и т. п.) снова попадут в поле.
                if let field = control as? NSTextField {
                    finishEditing(field)
                }
                return true
            }
            return false
        }

        /// Возвращает фокус таблице треков: после Return/Esc окно само
        /// по себе остаётся первым ответчиком, но поле продолжает ловить ввод.
        private func finishEditing(_ field: NSTextField) {
            guard let window = field.window else { return }
            if let table = window.contentView?.theatrampFirstTableView() {
                window.makeFirstResponder(table)
            } else {
                window.makeFirstResponder(nil)
            }
        }
    }
}

// MARK: - Транспорт

struct PlayerSection: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var hotkeys: HotkeySettings
    @ObservedObject var player: PlayerEngine

    private var playPauseKey: String {
        hotkeys.hotkeys[.playPause]?.display ?? "Space"
    }

    private var stopHelp: String {
        let key = hotkeys.hotkeys[.stop]?.display ?? "S"
        return "Остановить трек (\(key))"
    }

    /// Выделен другой трек — кнопка Play запустит его, поэтому показываем «Play».
    private var selectedIsDifferentFromCurrent: Bool {
        guard let selected = state.selectedTrack else { return false }
        return selected.id != state.currentTrackID
    }

    private var showsPlaying: Bool {
        player.isPlaying && !selectedIsDifferentFromCurrent
    }

    private var playPauseHelp: String {
        if showsPlaying { return "Пауза (\(playPauseKey))" }
        if selectedIsDifferentFromCurrent { return "Запустить выделенный трек (\(playPauseKey))" }
        if player.hasTrack { return "Продолжить (\(playPauseKey))" }
        return "Плей (\(playPauseKey))"
    }

    private var playPauseAccessibilityLabel: String {
        if showsPlaying { return "Пауза" }
        if selectedIsDifferentFromCurrent { return "Запустить выделенный трек" }
        if player.hasTrack { return "Продолжить" }
        return "Плей"
    }

    var body: some View {
        HStack(spacing: 8) {
            TransportSideButton(systemImage: "backward.fill", help: "Предыдущий (⌘←)") {
                state.previous(manual: true)
            }
            PlayPauseButton(isPlaying: showsPlaying,
                            help: playPauseHelp,
                            accessibilityLabel: playPauseAccessibilityLabel) {
                state.playSelectedOrToggle()
            }
            TransportSideButton(systemImage: "stop.fill",
                                help: stopHelp,
                                diameter: 34,
                                iconSize: 13) {
                state.stopFromUserAction()
            }
            TransportSideButton(systemImage: "forward.fill", help: "Следующий (⌘→)") {
                state.next(manual: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TransportSideButton: View {
    let systemImage: String
    let help: String
    let diameter: CGFloat
    let iconSize: CGFloat
    let action: () -> Void

    init(systemImage: String,
         help: String,
         diameter: CGFloat = 44,
         iconSize: CGFloat = 19,
         action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.help = help
        self.diameter = diameter
        self.iconSize = iconSize
        self.action = action
    }

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .frame(width: diameter, height: diameter)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: hovering
                                ? [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.12)]
                                : [Color.primary.opacity(0.10), Color.primary.opacity(0.045)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                )
                .overlay(
                    Circle().strokeBorder(
                        hovering ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.12),
                        lineWidth: 1
                    )
                )
                .shadow(color: Color.black.opacity(hovering ? 0.16 : 0.07),
                        radius: hovering ? 4 : 2, x: 0, y: hovering ? 2 : 1)
                .scaleEffect(hovering ? 1.04 : 1.0)
                .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(VolumeControlPressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(hovering ? 1.0 : 0.96),
                                Color.accentColor.opacity(hovering ? 0.84 : 0.76)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                )
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: Color.accentColor.opacity(hovering ? 0.35 : 0.22),
                        radius: hovering ? 9 : 5, x: 0, y: 3)
                .scaleEffect(hovering ? 1.04 : 1.0)
                .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(VolumeControlPressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Кнопка повтора

private struct VolumeControlButton: View {
    var systemImage: String? = nil
    var title: String? = nil
    let help: String
    var highlighted: Bool = false
    var highlightColor: Color = .orange
    var fixedWidth: CGFloat? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            labelContent
                .foregroundStyle(foregroundColor)
                .frame(minWidth: fixedWidth ?? 0,
                       maxWidth: fixedWidth ?? .infinity)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: backgroundColors,
                                             startPoint: .top,
                                             endPoint: .bottom))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(hovering ? 0.18 : 0.07),
                        radius: hovering ? 5 : 2,
                        x: 0, y: hovering ? 2 : 1)
                .scaleEffect(hovering ? 1.02 : 1.0)
                .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(VolumeControlPressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder
    private var labelContent: some View {
        if let systemImage {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .bold))
        } else if let title {
            Text(title)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var foregroundColor: Color {
        if highlighted { return highlightColor }
        return hovering ? .primary : .secondary
    }

    private var borderColor: Color {
        if highlighted { return highlightColor.opacity(0.55) }
        return hovering ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.12)
    }

    private var backgroundColors: [Color] {
        if highlighted {
            return hovering
                ? [highlightColor.opacity(0.28), highlightColor.opacity(0.16)]
                : [highlightColor.opacity(0.22), highlightColor.opacity(0.12)]
        }
        if hovering {
            return [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0.10)]
        }
        return [Color.primary.opacity(0.09), Color.primary.opacity(0.04)]
    }
}

private struct PlaybackSpeedButtons: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var player: PlayerEngine

    var body: some View {
        HStack(spacing: 6) {
            speedButton(rate: 0.5, title: "×0.5")
            speedButton(rate: 1.5, title: "×1.5")
            speedButton(rate: 2.0, title: "×2")
        }
    }

    private func speedButton(rate: Double, title: String) -> some View {
        let active = abs(player.playbackRate - rate) < 0.001
        return VolumeControlButton(
            title: title,
            help: active ? "Скорость \(title) — нажмите для обычной" : "Скорость воспроизведения \(title)",
            highlighted: active,
            highlightColor: .accentColor,
            fixedWidth: 38
        ) {
            state.togglePlaybackRate(rate)
        }
        .accessibilityValue(active ? "включена" : "выключена")
    }
}

private struct VolumeControlPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}




// MARK: - Поле отступа трека (секунды)

struct OffsetField: NSViewRepresentable {
    let seconds: Double?
    let enabled: Bool
    let label: String
    let onCommit: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(seconds: seconds, onCommit: onCommit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.controlSize = .small
        field.alignment = .right
        field.font = .systemFont(ofSize: 11, weight: .medium)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.placeholderString = enabled ? "0" : "—"
        field.stringValue = seconds.map(Format.seconds) ?? ""
        field.isEnabled = enabled
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.commitAction(_:))
        field.setAccessibilityLabel(label)
        field.setAccessibilityHelp("Отступ в секундах, можно с точностью до 0,001 с")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.seconds = seconds
        context.coordinator.onCommit = onCommit
        field.isEnabled = enabled
        field.placeholderString = enabled ? "0" : "—"
        field.setAccessibilityLabel(label)
        if !context.coordinator.isEditing, field.currentEditor() == nil {
            let text = seconds.map(Format.seconds) ?? ""
            if field.stringValue != text {
                field.stringValue = text
            }
        }
    }

    /// На русской раскладке клавиша точки ввода даёт «ю» — заменяем её на точку.
    static func replacingYuWithDot(_ text: String) -> String {
        text.replacingOccurrences(of: "ю", with: ".")
            .replacingOccurrences(of: "Ю", with: ".")
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var seconds: Double?
        var onCommit: (Double) -> Void
        var isEditing = false

        init(seconds: Double?, onCommit: @escaping (Double) -> Void) {
            self.seconds = seconds
            self.onCommit = onCommit
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            isEditing = true
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            let original = editor.string
            let replaced = OffsetField.replacingYuWithDot(original)
            guard replaced != original else { return }
            let selected = editor.selectedRange()
            let ns = original as NSString
            let prefixLength = min(selected.location, ns.length)
            let prefix = ns.substring(to: prefixLength)
            let removed = prefix.unicodeScalars.filter { $0 == "ю" || $0 == "Ю" }.count
            editor.string = replaced
            let length = (replaced as NSString).length
            let location = max(0, min(length, selected.location - removed))
            editor.setSelectedRange(NSRange(location: location, length: 0))
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            isEditing = false
            commit(notification.object as? NSTextField)
        }

        @objc func commitAction(_ sender: NSTextField) {
            commit(sender)
            finishEditing(sender)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                commit(field)
                finishEditing(field)
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                field.stringValue = seconds.map(Format.seconds) ?? ""
                isEditing = false
                finishEditing(field)
                return true
            }
            return false
        }

        private func commit(_ field: NSTextField?) {
            guard let field else { return }
            let source = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
            let raw = OffsetField.replacingYuWithDot(source)
                .replacingOccurrences(of: ",", with: ".")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let value: Double
            if raw.isEmpty {
                value = 0
            } else if let parsed = Double(raw), parsed.isFinite {
                value = parsed
            } else {
                field.stringValue = seconds.map(Format.seconds) ?? ""
                return
            }
            let clamped = min(max((value * 1000).rounded() / 1000, 0), 1_000_000)
            field.stringValue = Format.seconds(clamped)
            guard seconds == nil || abs(clamped - (seconds ?? 0)) > 0.0000001 else {
                if seconds == nil {
                    seconds = clamped
                    onCommit(clamped)
                }
                return
            }
            seconds = clamped
            onCommit(clamped)
        }

        private func finishEditing(_ field: NSTextField) {
            guard let window = field.window else { return }
            if let table = window.contentView?.theatrampFirstTableView() {
                window.makeFirstResponder(table)
            } else {
                window.makeFirstResponder(nil)
            }
        }
    }
}

// MARK: - Поле индивидуальной громкости

struct IndividualVolumeField: NSViewRepresentable {
    let percent: Int?
    let enabled: Bool
    let onCommit: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(percent: percent, onCommit: onCommit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.controlSize = .small
        field.alignment = .right
        field.font = .systemFont(ofSize: 11, weight: .medium)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.placeholderString = enabled ? "100" : "—"
        field.stringValue = percent.map(String.init) ?? ""
        field.isEnabled = enabled
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.commitAction(_:))
        field.setAccessibilityLabel("Индивидуальная громкость")
        field.setAccessibilityHelp("Громкость трека в процентах, от 0 до 500")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.percent = percent
        context.coordinator.onCommit = onCommit
        field.isEnabled = enabled
        field.placeholderString = enabled ? "100" : "—"
        if !context.coordinator.isEditing, field.currentEditor() == nil {
            let text = percent.map(String.init) ?? ""
            if field.stringValue != text {
                field.stringValue = text
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var percent: Int?
        var onCommit: (Int) -> Void
        var isEditing = false

        init(percent: Int?, onCommit: @escaping (Int) -> Void) {
            self.percent = percent
            self.onCommit = onCommit
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            isEditing = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            isEditing = false
            commit(notification.object as? NSTextField)
        }

        @objc func commitAction(_ sender: NSTextField) {
            commit(sender)
            finishEditing(sender)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                commit(field)
                finishEditing(field)
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                field.stringValue = percent.map(String.init) ?? ""
                isEditing = false
                finishEditing(field)
                return true
            }
            return false
        }

        private func commit(_ field: NSTextField?) {
            guard let field else { return }
            let raw = field.stringValue
                .replacingOccurrences(of: "%", with: "")
                .replacingOccurrences(of: ",", with: ".")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = Double(raw), value.isFinite else {
                field.stringValue = percent.map(String.init) ?? ""
                return
            }
            let clamped = min(max(Int(value.rounded()), 0), 500)
            field.stringValue = String(clamped)
            guard clamped != percent else { return }
            percent = clamped
            onCommit(clamped)
        }

        private func finishEditing(_ field: NSTextField) {
            guard let window = field.window else { return }
            if let table = window.contentView?.theatrampFirstTableView() {
                window.makeFirstResponder(table)
            } else {
                window.makeFirstResponder(nil)
            }
        }
    }
}

private extension NSView {
    func theatrampFirstTableView() -> NSTableView? {
        if let table = self as? NSTableView { return table }
        for subview in subviews {
            if let found = subview.theatrampFirstTableView() { return found }
        }
        return nil
    }
}
