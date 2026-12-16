import AppKit

/// Небольшая плавающая подсказка (процент громкости, время трека и т. п.).
final class HoverBubble {
    private let panel: HoverBubblePanel
    private let view: HoverBubbleView

    init() {
        view = HoverBubbleView(frame: NSRect(x: 0, y: 0, width: 58, height: 24))
        panel = HoverBubblePanel()
        panel.contentView = view
    }

    /// Показывает подсказку рядом с точкой в координатах окна.
    func show(text: String, near windowPoint: NSPoint, in window: NSWindow) {
        let size = view.preferredSize(for: text)
        view.text = text
        let screenPoint = window.convertToScreen(NSRect(origin: windowPoint, size: .zero)).origin
        var origin = NSPoint(x: screenPoint.x - size.width / 2, y: screenPoint.y + 16)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            if origin.y + size.height > visible.maxY {
                origin.y = screenPoint.y - size.height - 16
            }
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
        if let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
    }
}

private final class HoverBubblePanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 58, height: 24),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
    }
}

private final class HoverBubbleView: NSView {
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

    var text: String = "" {
        didSet { needsDisplay = true }
    }

    func preferredSize(for text: String) -> NSSize {
        let size = NSAttributedString(string: text, attributes: [.font: Self.font]).size()
        return NSSize(width: max(46, ceil(size.width) + 18), height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor(calibratedWhite: 0.08, alpha: 0.94).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        path.lineWidth = 1
        path.stroke()

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: style,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let textRect = NSRect(x: rect.minX,
                              y: rect.midY - size.height / 2,
                              width: rect.width,
                              height: size.height)
        string.draw(in: textRect)
    }
}
