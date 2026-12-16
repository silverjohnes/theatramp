import Foundation
import AVFoundation
import Combine

/// Часто обновляемый прогресс воспроизведения вынесен в отдельный объект,
/// чтобы тики позиции (25 Гц) не инвалидировали всё дерево SwiftUI.
final class PlaybackProgress: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var startOffset: Double = 0
    @Published var endOffset: Double = 0
}

final class PlayerEngine: NSObject, ObservableObject {
    static let fadeInDuration: TimeInterval = 0.16
    static let fadeOutDuration: TimeInterval = 0.09
    /// Частота обновления позиции/прогресса (25 Гц вместо 100 Гц).
    static let positionUpdateInterval: TimeInterval = 1.0 / 25.0
    static let maxTrackGain: Double = 5.0
    static let maxNoiseReductionDecibels: Float = 54.0

    @Published private(set) var isPlaying = false
    let progress = PlaybackProgress()
    var currentTime: Double {
        get { progress.currentTime }
        set { progress.currentTime = newValue }
    }
    var duration: Double {
        get { progress.duration }
        set { progress.duration = newValue }
    }
    @Published var playbackRate: Double = 1.0 {
        didSet {
            let clamped = min(max(playbackRate, 0.25), 4)
            if clamped != playbackRate {
                playbackRate = clamped
                return
            }
            activeGraph?.setRate(clamped)
            if let anchor = timeAnchor {
                positionAtAnchor = clampedPosition(
                    positionAtAnchor + Date().timeIntervalSince(anchor) * rateAnchor
                )
                timeAnchor = Date()
                rateAnchor = clamped
                currentTime = positionAtAnchor
            }
            if isPlaying && !stopping {
                scheduleEndFade()
            }
        }
    }
    @Published var volume: Double = 0.8 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if clamped != volume {
                volume = clamped
                return
            }
            applyCurrentGain()
        }
    }
    /// Плавное нарастание громкости в начале трека (индивидуально для трека).
    private(set) var fadeInEnabled = false
    /// Плавное затухание перед окончанием воспроизводимого участка трека.
    private(set) var fadeOutEnabled = true
    private var endFadeWorkItem: DispatchWorkItem?
    /// Интенсивность затухания при остановке (0...5): 1 = 0.09 с, 0 = без затухания.
    var stopFadeIntensity: Double = 1.0 {
        didSet {
            let clamped = min(max(stopFadeIntensity, 0), 5)
            if abs(clamped - stopFadeIntensity) > 0.0001 {
                stopFadeIntensity = clamped
            }
        }
    }
    private var stopFadeDuration: TimeInterval {
        Self.fadeOutDuration * min(max(stopFadeIntensity, 0), 5)
    }
    /// Индивидуальная громкость текущего трека: 1.0 = 100%, до 5.0 = 500%.
    @Published var trackGain: Double = 1.0 {
        didSet {
            let clamped = min(max(trackGain, 0), Self.maxTrackGain)
            if clamped != trackGain {
                trackGain = clamped
                return
            }
            applyCurrentGain()
        }
    }

    var onFinish: (() -> Void)?

    /// Итоговый линейный коэффициент усиления с учётом громкости, фейда и трека.
    var effectiveVolume: Double {
        volume * fadeLevel * trackGain
    }

    /// Текущее усиление активного трека в децибелах (для проверок).
    var appliedGainDecibels: Float {
        activeGraph?.gainUnit.globalGain ?? -96
    }

    /// Суммарное ослабление полок шумодава активного трека в децибелах (для проверок).
    var appliedNoiseReductionDecibels: Float {
        activeGraph?.noiseReductionDecibels ?? 0
    }

    /// Частота среза низкочастотного фильтра шумодава (для проверок).
    var appliedNoiseReductionLowPassFrequency: Float {
        activeGraph?.noiseReductionLowPassFrequency ?? 20000
    }

    private var activeGraph: PlaybackGraph?
    private var outgoing: [OutgoingFade] = []
    private var timer: Timer?

    // Фейд текущего трека
    private var fadeLevel: Double = 1.0
    private var fadeFrom: Double = 1.0
    private var fadeTo: Double = 1.0
    private var fadeStart: Date?
    private var fadeSpan: TimeInterval = 0.001
    private var fadeCompletion: (() -> Void)?
    private var fadeGeneration = 0
    private var stopping = false
    private var fadeTimer: Timer?

    // Позиция воспроизведения по часам
    private var positionAtAnchor: Double = 0
    private var timeAnchor: Date?
    private var rateAnchor: Double = 1.0
    // Отступы воспроизведения трека, секунды: начало и конец.
    var startOffset: Double {
        get { progress.startOffset }
        set { progress.startOffset = newValue }
    }
    var endOffset: Double {
        get { progress.endOffset }
        set { progress.endOffset = newValue }
    }

    private var playableStart: Double {
        min(max(startOffset, 0), max(duration, 0))
    }

    private var playableEnd: Double {
        let end = max(playableStart, duration - max(endOffset, 0))
        return min(end, max(duration, 0))
    }

    private struct OutgoingFade {
        let graph: PlaybackGraph
        let trackGain: Double
        let fromFade: Double
        let start: Date
        var factor: Double
    }

    var hasTrack: Bool { activeGraph != nil && !stopping }

    func load(url: URL, startAt: Double = 0,
              startOffset: Double = 0, endOffset: Double = 0,
              fadeIn: Bool = false, fadeOut: Bool = true,
              noiseReduction: Bool = false,
              noiseReductionIntensity: Double = 0.5) throws {
        // Сначала создаём новый граф: при ошибке открытия файла старый трек не страдает.
        let graph = try PlaybackGraph(url: url)
        graph.setNoiseReduction(noiseReduction, intensity: noiseReductionIntensity)

        cancelMainFade()
        cancelEndFade()
        if let old = activeGraph {
            if old.node.isPlaying {
                outgoing.append(OutgoingFade(graph: old,
                                             trackGain: trackGain,
                                             fromFade: fadeLevel,
                                             start: Date(),
                                             factor: fadeLevel))
                ensureFadeTimer()
            } else {
                old.shutdown()
            }
        }

        activeGraph = graph
        stopping = false
        graph.setRate(playbackRate)
        duration = graph.duration
        self.startOffset = max(startOffset, 0)
        self.endOffset = max(endOffset, 0)
        self.fadeInEnabled = fadeIn
        self.fadeOutEnabled = fadeOut
        let start = clampedPosition(startAt)
        positionAtAnchor = start
        timeAnchor = nil
        rateAnchor = playbackRate
        currentTime = start
        isPlaying = false
        fadeLevel = 1.0
        applyCurrentGain()
        scheduleCompletion(for: graph, from: start)
        stopTimer()
    }

    /// Обновляет индивидуальные настройки затухания активного трека.
    func updateFades(fadeIn: Bool, fadeOut: Bool) {
        let endChanged = fadeOutEnabled != fadeOut
        fadeInEnabled = fadeIn
        fadeOutEnabled = fadeOut
        if !fadeOut {
            cancelEndFade()
        } else if endChanged, isPlaying, !stopping {
            scheduleEndFade()
        }
    }

    /// Включает или выключает фильтрацию шипения активного трека
    /// с заданной интенсивностью 0...1.
    func updateNoiseReduction(_ enabled: Bool, intensity: Double) {
        activeGraph?.setNoiseReduction(enabled, intensity: intensity)
    }

    /// Обновляет отступы активного трека (например, при редактировании в плейлисте).
    func updateOffsets(startOffset: Double, endOffset: Double) {
        let newStart = max(startOffset, 0)
        let newEnd = max(endOffset, 0)
        guard abs(newStart - self.startOffset) > 0.0000001
                || abs(newEnd - self.endOffset) > 0.0000001 else { return }
        self.startOffset = newStart
        self.endOffset = newEnd
        guard let graph = activeGraph, !stopping else { return }
        let wasPlaying = isPlaying && !stopping
        let oldPosition = timeAnchor != nil ? computedPosition() : positionAtAnchor
        let target = clampedPosition(oldPosition)
        if !wasPlaying {
            cancelMainFade()
        }
        positionAtAnchor = target
        currentTime = target
        scheduleCompletion(for: graph, from: target)
        if wasPlaying {
            timeAnchor = Date()
            rateAnchor = playbackRate
            graph.node.play()
            scheduleEndFade()
        } else {
            timeAnchor = nil
            cancelEndFade()
        }
    }

    func play() {
        guard let graph = activeGraph, !stopping else { return }

        if graph.node.isPlaying {
            // Возобновление во время затухания: разворачиваем громкость обратно,
            // если для трека включён фейд начала.
            isPlaying = true
            if fadeInEnabled {
                startFade(to: 1.0, duration: Self.fadeInDuration, completion: nil)
            } else {
                cancelMainFade()
                fadeLevel = 1.0
                applyCurrentGain()
            }
            scheduleEndFade()
            return
        }

        if timeAnchor == nil, duration > 0, positionAtAnchor >= playableEnd - 0.05 {
            positionAtAnchor = playableStart
            currentTime = playableStart
            scheduleCompletion(for: graph, from: playableStart)
        }

        cancelMainFade()
        if fadeInEnabled {
            fadeLevel = 0
        } else {
            // По умолчанию начало трека звучит сразу с полной громкостью.
            fadeLevel = 1.0
        }
        applyCurrentGain()
        graph.setRate(playbackRate)
        timeAnchor = Date()
        rateAnchor = playbackRate
        graph.node.play()
        isPlaying = true
        startTimer()
        if fadeInEnabled {
            startFade(to: 1.0, duration: Self.fadeInDuration, completion: nil)
        }
        scheduleEndFade()
    }

    func pause() {
        guard let graph = activeGraph, graph.node.isPlaying, !stopping else {
            isPlaying = false
            return
        }
        isPlaying = false
        cancelEndFade()
        startFade(to: 0, duration: Self.fadeOutDuration) { [weak self, weak graph] in
            guard let self, let graph, self.activeGraph === graph else { return }
            let pos = self.computedPosition()
            graph.node.pause()
            self.positionAtAnchor = pos
            self.timeAnchor = nil
            self.currentTime = pos
            self.isPlaying = false
            self.stopTimer()
        }
    }

    func stop() {
        guard let graph = activeGraph, !stopping else {
            if activeGraph == nil {
                finalizeStop()
            }
            return
        }
        isPlaying = false
        stopping = true
        cancelEndFade()
        stopTimer()
        let duration = stopFadeDuration
        if graph.node.isPlaying, duration > 0.001 {
            startFade(to: 0, duration: duration) { [weak self, weak graph] in
                guard let self, let graph, self.activeGraph === graph else { return }
                self.finalizeStop()
            }
        } else {
            finalizeStop()
        }
    }

    private func finalizeStop() {
        activeGraph?.shutdown()
        activeGraph = nil
        stopping = false
        isPlaying = false
        positionAtAnchor = 0
        timeAnchor = nil
        currentTime = 0
        duration = 0
        cancelMainFade()
        cancelEndFade()
        fadeLevel = 1.0
        applyCurrentGain()
        stopTimer()
        stopFadeTimerIfIdle()
    }

    func seek(to time: Double) {
        guard let graph = activeGraph else { return }
        let target = clampedPosition(time)
        let shouldPlay = isPlaying && !stopping
        if !shouldPlay {
            cancelMainFade()
            cancelEndFade()
        }
        positionAtAnchor = target
        currentTime = target
        scheduleCompletion(for: graph, from: target)
        if shouldPlay {
            timeAnchor = Date()
            rateAnchor = playbackRate
            graph.node.play()
            scheduleEndFade()
        } else {
            timeAnchor = nil
        }
    }

    func seek(by delta: Double) {
        seek(to: currentTime + delta)
    }

    // MARK: - Граф и позиция

    private func scheduleCompletion(for graph: PlaybackGraph, from time: Double) {
        graph.schedule(from: time, to: playableEnd, rate: playbackRate) { [weak self, weak graph] in
            guard let self, let graph, self.activeGraph === graph, !self.stopping else { return }
            self.handleTrackFinished()
        }
    }

    private func handleTrackFinished() {
        cancelMainFade()
        cancelEndFade()
        fadeLevel = 1.0
        isPlaying = false
        positionAtAnchor = playableEnd
        timeAnchor = nil
        currentTime = playableEnd
        stopTimer()
        stopFadeTimerIfIdle()
        onFinish?()
    }

    private func clampedPosition(_ value: Double) -> Double {
        min(max(value, playableStart), playableEnd)
    }

    private func computedPosition(now: Date = Date()) -> Double {
        guard let anchor = timeAnchor else { return clampedPosition(positionAtAnchor) }
        let elapsed = now.timeIntervalSince(anchor) * rateAnchor
        return clampedPosition(positionAtAnchor + elapsed)
    }

    // MARK: - Фейд и громкость

    private func startFade(to target: Double,
                           duration: TimeInterval,
                           completion: (() -> Void)?) {
        fadeGeneration += 1
        fadeFrom = fadeLevel
        fadeTo = target
        fadeStart = Date()
        fadeSpan = max(duration, 0.001)
        fadeCompletion = completion
        ensureFadeTimer()
    }

    private func cancelMainFade() {
        fadeGeneration += 1
        fadeStart = nil
        fadeCompletion = nil
        fadeTo = fadeLevel
    }

    /// Планирует плавное затухание так, чтобы оно закончилось ровно на
    /// конечном отступе (или в конце трека), если оно включено для трека.
    private func scheduleEndFade() {
        cancelEndFade()
        guard fadeOutEnabled, isPlaying, !stopping,
              let graph = activeGraph, graph.node.isPlaying else { return }
        let remaining = playableEnd - computedPosition()
        guard remaining > 0 else { return }
        let wallRemaining = remaining / max(playbackRate, 0.25)
        let delay = wallRemaining - Self.fadeOutDuration
        let item = DispatchWorkItem { [weak self] in
            self?.beginEndFadeIfNeeded()
        }
        endFadeWorkItem = item
        if delay <= 0 {
            DispatchQueue.main.async(execute: item)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    private func cancelEndFade() {
        endFadeWorkItem?.cancel()
        endFadeWorkItem = nil
    }

    private func beginEndFadeIfNeeded() {
        endFadeWorkItem = nil
        guard fadeOutEnabled, isPlaying, !stopping,
              let graph = activeGraph, graph.node.isPlaying else { return }
        let remaining = playableEnd - computedPosition()
        guard remaining > 0 else { return }
        let wallRemaining = remaining / max(playbackRate, 0.25)
        if wallRemaining > Self.fadeOutDuration + 0.08 {
            // Планировщик сработал слишком рано (например, после перемотки).
            scheduleEndFade()
            return
        }
        if fadeStart != nil && fadeTo == 0 { return }
        startFade(to: 0, duration: max(wallRemaining, 0.01), completion: nil)
    }

    private func applyCurrentGain() {
        activeGraph?.setGain(effectiveVolume)
    }

    private func ensureFadeTimer() {
        guard fadeTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickFade()
        }
        RunLoop.main.add(t, forMode: .common)
        fadeTimer = t
    }

    private func stopFadeTimerIfIdle() {
        guard fadeStart == nil, outgoing.isEmpty else { return }
        fadeTimer?.invalidate()
        fadeTimer = nil
    }

    private func tickFade() {
        let now = Date()
        let baseVolume = min(max(volume, 0), 1)

        if let start = fadeStart {
            let progress = min(max(now.timeIntervalSince(start) / fadeSpan, 0), 1)
            let eased = progress * progress * (3 - 2 * progress)
            fadeLevel = fadeFrom + (fadeTo - fadeFrom) * eased
            applyCurrentGain()
            if progress >= 1 {
                fadeStart = nil
                let completion = fadeCompletion
                fadeCompletion = nil
                completion?()
            }
        }

        var index = 0
        while index < outgoing.count {
            let elapsed = now.timeIntervalSince(outgoing[index].start)
            let progress = min(max(elapsed / Self.fadeOutDuration, 0), 1)
            let eased = 1 - progress * progress * (3 - 2 * progress)
            outgoing[index].factor = outgoing[index].fromFade * eased
            let gain = baseVolume * outgoing[index].trackGain * outgoing[index].factor
            outgoing[index].graph.setGain(gain)
            if progress >= 1 {
                outgoing[index].graph.shutdown()
                outgoing.remove(at: index)
            } else {
                index += 1
            }
        }

        stopFadeTimerIfIdle()
    }

    // MARK: - Таймер позиции

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: Self.positionUpdateInterval, repeats: true) { [weak self] _ in
            guard let self, self.timeAnchor != nil else { return }
            self.currentTime = self.computedPosition()
        }
        t.tolerance = Self.positionUpdateInterval * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - Аудиограф одного трека

private final class PlaybackGraph {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let rateUnit = AVAudioUnitTimePitch()
    let gainUnit = AVAudioUnitEQ(numberOfBands: 4)
    let file: AVAudioFile
    let format: AVAudioFormat
    let duration: Double
    private var scheduleToken = 0
    private var lastAppliedGain: Float = .nan

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url)
        format = file.processingFormat
        duration = format.sampleRate > 0 ? Double(file.length) / format.sampleRate : 0
        let shelfSetup: [(Float, Float)] = [(2500, 1.0), (5000, 1.0), (9000, 1.0)]
        for (index, setup) in shelfSetup.enumerated() {
            let band = gainUnit.bands[index]
            band.filterType = .highShelf
            band.frequency = setup.0
            band.bandwidth = setup.1
            band.gain = 0.0
            band.bypass = true
        }
        let lowPassBand = gainUnit.bands[3]
        lowPassBand.filterType = .lowPass
        lowPassBand.frequency = 20000
        lowPassBand.bandwidth = 0.5
        lowPassBand.bypass = true
        rateUnit.bypass = true
        gainUnit.globalGain = 0
        engine.attach(node)
        engine.attach(rateUnit)
        engine.attach(gainUnit)
        engine.connect(node, to: rateUnit, format: format)
        engine.connect(rateUnit, to: gainUnit, format: format)
        engine.connect(gainUnit, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
    }

    /// При обычной скорости (×1) обходим блок изменения темпа/скорости,
    /// чтобы не тратить CPU на его обработку.
    func setRate(_ rate: Double) {
        let clamped = min(max(rate, 0.25), 4)
        let bypass = abs(clamped - 1.0) < 0.0001
        if rateUnit.bypass != bypass { rateUnit.bypass = bypass }
        let value = Float(clamped)
        if abs(rateUnit.rate - value) > 0.0001 {
            rateUnit.rate = value
        }
    }

    func setGain(_ linear: Double) {
        let clamped = max(linear, 0)
        let decibels: Float = clamped <= 0.0001 ? -96 : min(24, Float(20 * log10(clamped)))
        if lastAppliedGain.isNaN || abs(decibels - lastAppliedGain) > 0.01 {
            lastAppliedGain = decibels
            gainUnit.globalGain = decibels
        }
    }

    var noiseReductionDecibels: Float {
        var sum: Float = 0
        for index in 0..<3 where !gainUnit.bands[index].bypass {
            sum += gainUnit.bands[index].gain
        }
        return sum
    }

    var noiseReductionLowPassFrequency: Float {
        let band = gainUnit.bands[3]
        return band.bypass ? 20000 : band.frequency
    }

    func setNoiseReduction(_ enabled: Bool, intensity: Double) {
        let amount = Float(min(max(intensity, 0), 1))
        // Три полки высоких частот (суммарно до -54 дБ) + плавное сужение
        // полосы низкочастотным фильтром: от 20 кГц до 3,5 кГц.
        let shelfLevels: [Float] = [-12, -18, -24]
        for index in 0..<3 {
            let band = gainUnit.bands[index]
            band.gain = shelfLevels[index] * amount
            band.bypass = !enabled || amount <= 0.0001
        }
        let lowPass = gainUnit.bands[3]
        lowPass.frequency = 20000 * powf(3500.0 / 20000.0, amount)
        lowPass.bypass = !enabled || amount <= 0.01
    }

    func schedule(from time: Double, to endTime: Double,
                  rate: Double, completion: @escaping () -> Void) {
        scheduleToken += 1
        let token = scheduleToken
        node.stop()
        let sampleRate = format.sampleRate
        var startFrame = AVAudioFramePosition((max(time, 0) * sampleRate).rounded())
        if startFrame < 0 { startFrame = 0 }
        if startFrame > file.length { startFrame = file.length }
        var endFrame = AVAudioFramePosition((max(endTime, 0) * sampleRate).rounded())
        if endFrame < startFrame { endFrame = startFrame }
        if endFrame > file.length { endFrame = file.length }
        let remaining = endFrame - startFrame
        if remaining <= 0 {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scheduleToken == token else { return }
                completion()
            }
            return
        }
        setRate(rate)
        let frames = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
        node.scheduleSegment(file,
                             startingFrame: startFrame,
                             frameCount: frames,
                             at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.scheduleToken == token else { return }
                completion()
            }
        }
    }

    func shutdown() {
        scheduleToken += 1
        node.stop()
        engine.stop()
    }

    deinit {
        engine.stop()
    }
}
