import AppKit
import SwiftUI

/// Полоска позиции трека: клик/перетаскивание для перемотки, время под курсором.
struct SeekBar: NSViewRepresentable {
    let currentTime: Double
    let duration: Double
    let startOffset: Double
    let endOffset: Double
    let enabled: Bool
    let onSeek: (Double) -> Void

    func makeNSView(context: Context) -> SeekBarView {
        let view = SeekBarView()
        view.onSeek = onSeek
        view.duration = duration
        view.currentTime = currentTime
        view.startOffset = startOffset
        view.endOffset = endOffset
        view.isEnabled = enabled
        return view
    }

    func updateNSView(_ nsView: SeekBarView, context: Context) {
        nsView.onSeek = onSeek
        nsView.isEnabled = enabled
        nsView.duration = duration
        nsView.startOffset = startOffset
        nsView.endOffset = endOffset
        if !nsView.isDragging {
            nsView.currentTime = currentTime
        }
    }
}

final class SeekBarView: NSView {
    var currentTime: Double = 0 {
        didSet {
            if currentTime != oldValue {
                updateProgressLayers()
            }
        }
    }

    var duration: Double = 0 {
        didSet {
            if duration != oldValue {
                applyColors()
                updateLayers()
                updateAccessibility()
                if duration <= 0 { hideHover() }
            }
        }
    }

    var startOffset: Double = 0 {
        didSet {
            if startOffset != oldValue { updateLayers() }
        }
    }

    var endOffset: Double = 0 {
        didSet {
            if endOffset != oldValue { updateLayers() }
        }
    }

    var isEnabled: Bool = true {
        didSet {
            if isEnabled != oldValue {
                applyColors()
                updateLayers()
                updateAccessibility()
                if !isEnabled { hideHover() }
            }
        }
    }

    var onSeek: ((Double) -> Void)?
    private(set) var isDragging = false

    private var hoverFraction: Double? {
        didSet {
            if hoverFraction != oldValue { updateHoverLayer() }
        }
    }
    private var dragFraction: Double?
    private let hoverBubble = HoverBubble()
    private var trackingArea: NSTrackingArea?
    private var resignObserver: NSObjectProtocol?

    // Полоска рисуется слоями CALayer: при 25 Гц меняются только геометрия
    // и видимость слоёв, без перерисовки CoreGraphics с градиентом и тенью.
    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let startMarkerLayer = CALayer()
    private let endMarkerLayer = CALayer()
    private let hoverMarkerLayer = CALayer()
    private let thumbLayer = CALayer()

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Позиция трека")
        setAccessibilityHelp("Кликните по полоске, чтобы перемотать трек")

        wantsLayer = true
        layer?.masksToBounds = false

        trackLayer.cornerRadius = 3
        trackLayer.borderWidth = 0.5
        fillLayer.cornerRadius = 3

        startMarkerLayer.cornerRadius = 1.5
        endMarkerLayer.cornerRadius = 1.5
        startMarkerLayer.opacity = 0
        endMarkerLayer.opacity = 0

        hoverMarkerLayer.cornerRadius = 1

        thumbLayer.borderWidth = 2
        thumbLayer.shadowColor = NSColor.black.cgColor
        thumbLayer.shadowOpacity = 0.28
        thumbLayer.shadowRadius = 3
        thumbLayer.shadowOffset = CGSize(width: 0, height: -1)

        for sublayer in [trackLayer, fillLayer, startMarkerLayer, endMarkerLayer, hoverMarkerLayer, thumbLayer] {
            layer?.addSublayer(sublayer)
        }
        applyColors()
        updateLayers()
        updateAccessibility()
    }

    private func applyColors() {
        let accent = NSColor.controlAccentColor
        let active = isEnabled && duration > 0
        trackLayer.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        trackLayer.borderColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        fillLayer.backgroundColor = accent.withAlphaComponent(0.82).cgColor
        thumbLayer.backgroundColor = NSColor.windowBackgroundColor.cgColor
        thumbLayer.borderColor = accent.withAlphaComponent(active ? 0.95 : 0.5).cgColor
        // Полупрозрачные вертикальные палочки, отмечающие отступы начала/конца.
        let markerColor = NSColor.labelColor.withAlphaComponent(0.42).cgColor
        startMarkerLayer.backgroundColor = markerColor
        endMarkerLayer.backgroundColor = markerColor
        hoverMarkerLayer.backgroundColor = NSColor.white.withAlphaComponent(0.95).cgColor
    }

    private func trackRect() -> NSRect {
        NSRect(x: 8, y: bounds.midY - 3, width: max(bounds.width - 16, 1), height: 6)
    }

    private func progressFraction() -> Double {
        duration > 0 ? min(max(currentTime / duration, 0), 1) : 0
    }

    private func updateProgressLayers() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let rect = trackRect()
        let progressWidth = rect.width * CGFloat(progressFraction())
        let fillFrame = NSRect(x: rect.minX, y: rect.minY,
                               width: progressWidth, height: rect.height)
        if fillLayer.frame != fillFrame { fillLayer.frame = fillFrame }
        let fillHidden = progressWidth <= 0.5
        if fillLayer.isHidden != fillHidden { fillLayer.isHidden = fillHidden }

        let active = isEnabled && duration > 0
        let thumbRadius: CGFloat = active ? 6 : 4.5
        let thumbX = rect.minX + rect.width * CGFloat(progressFraction())
        let thumbFrame = NSRect(x: thumbX - thumbRadius, y: rect.midY - thumbRadius,
                                width: thumbRadius * 2, height: thumbRadius * 2)
        if thumbLayer.frame != thumbFrame { thumbLayer.frame = thumbFrame }
    }

    private func updateHoverLayer() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let rect = trackRect()
        if let hoverFraction, isEnabled, duration > 0 {
            let x = rect.minX + rect.width * CGFloat(min(max(hoverFraction, 0), 1))
            let frame = NSRect(x: x - 1, y: rect.midY - 5, width: 2, height: 10)
            if hoverMarkerLayer.frame != frame { hoverMarkerLayer.frame = frame }
            if hoverMarkerLayer.isHidden { hoverMarkerLayer.isHidden = false }
        } else if !hoverMarkerLayer.isHidden {
            hoverMarkerLayer.isHidden = true
        }
    }

    private func updateLayers() {
        guard bounds.width > 0, bounds.height > 0, let rootLayer = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        rootLayer.contentsScale = window?.backingScaleFactor ?? 2
        for sublayer in [trackLayer, fillLayer, startMarkerLayer, endMarkerLayer, hoverMarkerLayer, thumbLayer] {
            sublayer.contentsScale = rootLayer.contentsScale
        }

        let rect = trackRect()
        let active = isEnabled && duration > 0
        let alpha: Float = active ? 1 : 0.45

        if trackLayer.frame != rect { trackLayer.frame = rect }
        if trackLayer.opacity != alpha { trackLayer.opacity = alpha }
        if fillLayer.opacity != alpha { fillLayer.opacity = alpha }
        if thumbLayer.opacity != alpha { thumbLayer.opacity = alpha }
        if startMarkerLayer.opacity != alpha { startMarkerLayer.opacity = alpha }
        if endMarkerLayer.opacity != alpha { endMarkerLayer.opacity = alpha }

        if active, startOffset > 0 {
            let fraction = min(max(startOffset / duration, 0), 1)
            let frame = markerFrame(fraction: fraction, in: rect)
            if startMarkerLayer.frame != frame { startMarkerLayer.frame = frame }
            if startMarkerLayer.isHidden { startMarkerLayer.isHidden = false }
        } else if !startMarkerLayer.isHidden {
            startMarkerLayer.isHidden = true
        }
        if active, endOffset > 0 {
            let fraction = min(max(1 - endOffset / duration, 0), 1)
            let frame = markerFrame(fraction: fraction, in: rect)
            if endMarkerLayer.frame != frame { endMarkerLayer.frame = frame }
            if endMarkerLayer.isHidden { endMarkerLayer.isHidden = false }
        } else if !endMarkerLayer.isHidden {
            endMarkerLayer.isHidden = true
        }

        let thumbRadius: CGFloat = active ? 6 : 4.5
        if thumbLayer.frame.width != thumbRadius * 2 {
            let thumbX = rect.minX + rect.width * CGFloat(progressFraction())
            thumbLayer.frame = NSRect(x: thumbX - thumbRadius, y: rect.midY - thumbRadius,
                                      width: thumbRadius * 2, height: thumbRadius * 2)
            thumbLayer.cornerRadius = thumbRadius
        } else if thumbLayer.cornerRadius != thumbRadius {
            thumbLayer.cornerRadius = thumbRadius
        }
        updateProgressLayers()
        updateHoverLayer()
    }

    /// Вертикальная палочка-маркер отступа: пересекает полосу и чуть выступает
    /// за её пределы сверху и снизу.
    private func markerFrame(fraction: Double, in rect: NSRect) -> NSRect {
        let x = rect.minX + rect.width * CGFloat(min(max(fraction, 0), 1))
        let width: CGFloat = 2.5
        let height: CGFloat = 15
        return NSRect(x: x - width / 2,
                      y: rect.midY - height / 2,
                      width: width,
                      height: height)
    }

    override func layout() {
        super.layout()
        updateLayers()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        updateLayers()
    }

    private func updateAccessibility() {
        setAccessibilityEnabled(isEnabled && duration > 0)
        setAccessibilityMinValue(NSNumber(value: 0))
        setAccessibilityMaxValue(NSNumber(value: max(duration, 0.01)))
        setAccessibilityValue(NSNumber(value: min(max(currentTime, 0), max(duration, 0.01))))
    }

    override func accessibilityValue() -> Any? {
        NSNumber(value: min(max(currentTime, 0), max(duration, 0.01)))
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard isEnabled, duration > 0 else { return false }
        seek(to: currentTime + max(duration * 0.05, 1))
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard isEnabled, duration > 0 else { return false }
        seek(to: currentTime - max(duration * 0.05, 1))
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited,
                                            .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        hoverBubble.hide()
        guard let window else { return }
        window.acceptsMouseMovedEvents = true
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.hideHover()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            hideHover()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, duration > 0 else { return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        isDragging = true
        let frac = fraction(at: point)
        dragFraction = frac
        currentTime = frac * duration
        onSeek?(currentTime)
        showTimeBubble(for: frac, at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, duration > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let frac = fraction(at: point)
        dragFraction = frac
        currentTime = frac * duration
        onSeek?(currentTime)
        showTimeBubble(for: frac, at: point)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        dragFraction = nil
        let point = convert(event.locationInWindow, from: nil)
        if isEnabled, duration > 0 {
            let frac = fraction(at: point)
            currentTime = frac * duration
            onSeek?(currentTime)
            if bounds.contains(point) {
                hoverFraction = frac
                showTimeBubble(for: frac, at: point)
            } else {
                hideHover()
            }
        } else {
            hideHover()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isDragging else { return }
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isDragging else { return }
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        if !isDragging { hideHover() }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123:
            if isEnabled, duration > 0 { seek(to: currentTime - 5) }
        case 124:
            if isEnabled, duration > 0 { seek(to: currentTime + 5) }
        default:
            super.keyDown(with: event)
        }
    }

    private func seek(to time: Double) {
        let target = min(max(time, 0), max(duration, 0))
        currentTime = target
        onSeek?(target)
    }

    private func fraction(at point: NSPoint) -> Double {
        let trackRect = NSRect(x: 8, y: 0, width: max(bounds.width - 16, 1), height: bounds.height)
        let x = min(max(point.x, trackRect.minX), trackRect.maxX)
        return Double((x - trackRect.minX) / trackRect.width)
    }

    private func updateHover(at point: NSPoint) {
        guard bounds.contains(point), isEnabled, duration > 0 else {
            hideHover()
            return
        }
        let frac = fraction(at: point)
        hoverFraction = frac
        showTimeBubble(for: frac, at: point)
    }

    private func showTimeBubble(for fraction: Double, at point: NSPoint) {
        guard let window else { return }
        let time = min(max(fraction, 0), 1) * duration
        let windowPoint = convert(point, to: nil)
        hoverBubble.show(text: Format.playbackTime(time), near: windowPoint, in: window)
    }

    private func hideHover() {
        hoverFraction = nil
        hoverBubble.hide()
    }
}
