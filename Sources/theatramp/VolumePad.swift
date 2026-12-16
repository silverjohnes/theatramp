import AppKit
import SwiftUI

/// Большая площадка для громкости: клик по уровню, перетаскивание или прокрутка трекпадом.
struct VolumePad: NSViewRepresentable {
    @Binding var value: Double
    var scaleMax: Double = 1.0
    var accessibilityLabel: String = "Громкость"
    var padEnabled: Bool = true

    func makeNSView(context: Context) -> VolumePadView {
        let view = VolumePadView()
        view.scaleMax = scaleMax
        view.padEnabled = padEnabled
        view.setAccessibilityLabel(accessibilityLabel)
        view.value = value
        view.onChange = { newValue in
            value = newValue
        }
        return view
    }

    func updateNSView(_ nsView: VolumePadView, context: Context) {
        nsView.scaleMax = scaleMax
        nsView.padEnabled = padEnabled
        nsView.setAccessibilityLabel(accessibilityLabel)
        if !nsView.isDragging, abs(nsView.value - value) > 0.001 {
            nsView.value = value
        }
    }
}

final class VolumePadView: NSView {
    var scaleMax: Double = 1.0 {
        didSet {
            let clampedMax = max(scaleMax, 0.0001)
            if abs(clampedMax - scaleMax) > 0.0001 {
                scaleMax = clampedMax
                return
            }
            let clamped = min(max(value, 0), scaleMax)
            if abs(clamped - value) > 0.0001 {
                value = clamped
                return
            }
            setAccessibilityMinValue(NSNumber(value: 0))
            setAccessibilityMaxValue(NSNumber(value: scaleMax))
            setAccessibilityValue(NSNumber(value: value))
            needsDisplay = true
        }
    }

    var padEnabled: Bool = true {
        didSet {
            guard padEnabled != oldValue else { return }
            if !padEnabled {
                isDragging = false
                hideTooltip()
            }
            alphaValue = padEnabled ? 1.0 : 0.45
            setAccessibilityEnabled(padEnabled)
            needsDisplay = true
        }
    }

    var value: Double = 0.8 {
        didSet {
            let clamped = min(max(value, 0), max(scaleMax, 0.0001))
            if abs(clamped - value) > 0.0001 {
                value = clamped
                return
            }
            needsDisplay = true
            setAccessibilityValue(NSNumber(value: clamped))
        }
    }

    var onChange: ((Double) -> Void)?
    private(set) var isDragging = false
    private var dragStartPoint: NSPoint = .zero
    private var dragStartFraction: Double = 0
    private var trackingArea: NSTrackingArea?
    private var resignObserver: NSObjectProtocol?
    private var hoverFraction: Double? {
        didSet {
            if hoverFraction != oldValue { needsDisplay = true }
        }
    }
    private let hoverBubble = HoverBubble()

    private var fraction: Double {
        min(max(value / max(scaleMax, 0.0001), 0), 1)
    }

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
        setAccessibilityLabel("Громкость")
        setAccessibilityHelp("Кликните по нужному уровню, прокрутите трекпадом или перетащите вверх/вниз")
        setAccessibilityMinValue(NSNumber(value: 0))
        setAccessibilityMaxValue(NSNumber(value: 1))
        setAccessibilityValue(NSNumber(value: value))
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
        hideTooltip()
        guard let window else { return }
        window.acceptsMouseMovedEvents = true
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.hideTooltip()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            hideTooltip()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func accessibilityValue() -> Any? {
        NSNumber(value: value)
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard padEnabled else { return false }
        emit(fraction: fraction + 0.05)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard padEnabled else { return false }
        emit(fraction: fraction - 0.05)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let radius: CGFloat = 14
        let currentFraction = padEnabled ? fraction : 0

        // фон
        let background = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if let gradient = NSGradient(colors: [
            NSColor.textBackgroundColor.withAlphaComponent(0.78),
            NSColor.textBackgroundColor.withAlphaComponent(0.52),
        ]) {
            gradient.draw(in: background, angle: 90)
        } else {
            NSColor.textBackgroundColor.withAlphaComponent(0.6).setFill()
            background.fill()
        }
        let isHovered = hoverFraction != nil && padEnabled
        (isHovered ? NSColor.controlAccentColor.withAlphaComponent(0.55)
                   : NSColor.separatorColor.withAlphaComponent(0.55)).setStroke()
        background.lineWidth = isHovered ? 1.5 : 1
        background.stroke()

        // заполнение
        let fillHeight = max(rect.height * CGFloat(currentFraction), 0)
        if fillHeight > 0 {
            let fillRect = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: fillHeight)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            NSGraphicsContext.saveGraphicsState()
            fillPath.addClip()
            let gradient = NSGradient(colors: [
                NSColor.controlAccentColor.withAlphaComponent(0.88),
                NSColor.controlAccentColor.withAlphaComponent(0.42),
            ])
            gradient?.draw(in: fillRect, angle: 90)
            if fillHeight > 6 {
                let shineRect = NSRect(x: rect.minX + 7, y: rect.minY + fillHeight - 3,
                                       width: max(rect.width - 14, 1), height: 1.5)
                NSColor.white.withAlphaComponent(0.32).setFill()
                NSBezierPath(roundedRect: shineRect, xRadius: 0.75, yRadius: 0.75).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        // деления
        context.saveGState()
        NSColor.secondaryLabelColor.withAlphaComponent(0.22).setStroke()
        for i in 1..<5 {
            let y = rect.minY + rect.height * CGFloat(i) / 5
            let line = NSBezierPath()
            line.move(to: NSPoint(x: rect.minX + 12, y: y))
            line.line(to: NSPoint(x: rect.maxX - 12, y: y))
            line.lineWidth = 0.5
            line.stroke()
        }
        context.restoreGState()

        // линия под курсором при наведении
        if let hoverFraction, padEnabled {
            let y = rect.minY + rect.height * CGFloat(min(max(hoverFraction, 0), 1))
            let shadowLine = NSBezierPath()
            shadowLine.move(to: NSPoint(x: rect.minX + 9, y: y))
            shadowLine.line(to: NSPoint(x: rect.maxX - 9, y: y))
            shadowLine.lineWidth = 3
            shadowLine.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.22).setStroke()
            shadowLine.stroke()

            let hoverLine = NSBezierPath()
            hoverLine.move(to: NSPoint(x: rect.minX + 9, y: y))
            hoverLine.line(to: NSPoint(x: rect.maxX - 9, y: y))
            hoverLine.lineWidth = 1.4
            hoverLine.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.92).setStroke()
            hoverLine.stroke()
        }

        // подпись
        let percentText = padEnabled ? "\(Int((value * 100).rounded()))%" : "—"
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        let fontSize: CGFloat = rect.width < 64 ? 15 : (rect.width < 88 ? 19 : 24)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .heavy),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
            .shadow: shadow,
        ]
        let string = NSAttributedString(string: percentText, attributes: attributes)
        let size = string.size()
        let textRect = NSRect(x: rect.minX,
                              y: rect.midY - size.height / 2 + 2,
                              width: rect.width,
                              height: size.height)
        string.draw(in: textRect)

        // иконка
        if let image = NSImage(systemSymbolName: currentFraction > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill",
                               accessibilityDescription: "Громкость") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            let symbol = image.withSymbolConfiguration(config) ?? image
            let symbolSize = symbol.size
            let iconRect = NSRect(x: rect.midX - symbolSize.width / 2,
                                  y: rect.minY + 12,
                                  width: symbolSize.width,
                                  height: symbolSize.height)
            symbol.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 0.65)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard padEnabled else { return }
        let delta: Double
        if event.hasPreciseScrollingDeltas {
            // Трекпад: направление прокрутки инвертировано относительно колеса —
            // движение пальцами вверх повышает громкость.
            delta = Double(event.scrollingDeltaY) * -0.01
        } else {
            delta = Double(event.scrollingDeltaY) * 0.04
        }
        guard delta != 0 else { return }
        emit(fraction: fraction + delta)
    }

    override func mouseDown(with event: NSEvent) {
        guard padEnabled else { return }
        window?.makeFirstResponder(self)
        hideTooltip()
        let point = convert(event.locationInWindow, from: nil)
        let target = fraction(at: point)
        emit(fraction: target)
        isDragging = true
        dragStartPoint = point
        dragStartFraction = target
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, padEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let delta = Double(point.y - dragStartPoint.y) / Double(max(rect.height, 1))
        emit(fraction: dragStartFraction + delta)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        let point = convert(event.locationInWindow, from: nil)
        if padEnabled, bounds.contains(point) {
            updateTooltip(for: point)
        } else {
            hideTooltip()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard padEnabled, !isDragging else { return }
        updateTooltip(for: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard padEnabled, !isDragging else { return }
        updateTooltip(for: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hideTooltip()
    }

    override func keyDown(with event: NSEvent) {
        guard padEnabled else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 126:
            emit(fraction: fraction + 0.05)
        case 125:
            emit(fraction: fraction - 0.05)
        default:
            super.keyDown(with: event)
        }
    }

    private func fraction(at point: NSPoint) -> Double {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        guard rect.height > 0 else { return 0 }
        let y = min(max(point.y, rect.minY), rect.maxY)
        return Double((y - rect.minY) / rect.height)
    }

    private func updateTooltip(for point: NSPoint) {
        guard padEnabled, bounds.contains(point) else {
            hideTooltip()
            return
        }
        let pointFraction = fraction(at: point)
        hoverFraction = pointFraction
        let percent = Int((pointFraction * scaleMax * 100).rounded())
        showTooltip(percent: percent, at: point)
    }

    private func showTooltip(percent: Int, at point: NSPoint) {
        guard let window else { return }
        let windowPoint = convert(point, to: nil)
        hoverBubble.show(text: "\(percent)%", near: windowPoint, in: window)
    }

    private func hideTooltip() {
        hoverFraction = nil
        hoverBubble.hide()
    }

    private func emit(fraction newFraction: Double) {
        let clampedFraction = min(max(newFraction, 0), 1)
        let newValue = clampedFraction * scaleMax
        value = newValue
        onChange?(newValue)
    }
}
