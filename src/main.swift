import AppKit
import Darwin
import Foundation

// MARK: - Data Models

struct BoardState: Decodable, Equatable {
    var version: Int
    var updatedAt: Double
    var tasks: [String: TaskItem]
    var deleted: [String: Double]?
    var syncErrors: [String: String]?
}

struct TaskItem: Decodable, Equatable {
    var id: String
    var tool: String
    var conversationId: String
    var title: String
    var status: String
    var riskLevel: String
    var workspace: String
    var workspaceLabel: String
    var branch: String
    var summary: String
    var completed: String
    var verification: String
    var decision: String
    var nextStep: String
    var pinNote: String
    var unread: Bool
    var lastRealUnread: Bool?
    var archived: Bool
    var startedAt: Double
    var updatedAt: Double
    var turnKey: String?
    var revision: String?
}

// MARK: - 跟随系统外观的语义色

enum Theme {
    private static func pair(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: isDark ? darkAlpha ?? alpha : alpha)
        }
    }

    static let panelTint = pair(0xF7F7FA, 0x2B2C30, alpha: 0.94)
    static let hairline = pair(0, 0xFFFFFF, alpha: 0.104, darkAlpha: 0.115)
    static let strip = pair(0, 0xFFFFFF, alpha: 0.037, darkAlpha: 0.048)
    static let control = pair(0, 0xFFFFFF, alpha: 0.057, darkAlpha: 0.081)
    static let hover = pair(0, 0xFFFFFF, alpha: 0.09, darkAlpha: 0.14)
    static let coral = pair(0xBC3042, 0xFF7483)
    static let sky = pair(0x0077B8, 0x60D0FF)
    // 浅色外观下让星核和图标更亮，保留小字号文字的对比度。
    static let statusRed = pair(0xCC2C42, 0xFF8B99)
    static let statusAmber = pair(0xBD5800, 0xFFCB7D)
    static let statusBlue = pair(0x007BCC, 0x7BDBFF)
    static let statusGreen = pair(0x008457, 0x69ECB1)
    static let signalRed = pair(0xE53F56, 0xFF8B99)
    static let signalAmber = pair(0xD66200, 0xFFCB7D)
    static let signalBlue = pair(0x0086DE, 0x7BDBFF)
    static let signalGreen = pair(0x009964, 0x69ECB1)
    static let idle = pair(0x818593, 0xBCC0CB)
    static let violet = pair(0x8244C6, 0xCA9AFF)
    static let textPrimary = pair(0x1A1B20, 0xF7F7FA)
    static let textSecondary = pair(0x4C4D55, 0xC8C9D1)
    static let textMuted = pair(0x686972, 0xADAEB9)
    static let textDisabled = pair(0x858DA0, 0x757C8D)
}

enum StatusInfo {
    static func priority(_ status: String) -> Int {
        switch status {
        case "blocked": return 0
        case "waiting_decision": return 1
        case "ready_review": return 2
        default: return 3
        }
    }

    static func label(_ status: String) -> String {
        switch status {
        case "blocked": return "阻塞"
        case "waiting_decision": return "待拍板"
        case "ready_review": return "待验收"
        case "reply": return "未读回复"
        default: return "执行中"
        }
    }

    static func color(_ status: String, signal: Bool = false) -> NSColor {
        switch status {
        case "blocked": return signal ? Theme.signalRed : Theme.statusRed
        case "waiting_decision", "ready_review": return signal ? Theme.signalAmber : Theme.statusAmber
        case "reply": return signal ? Theme.signalBlue : Theme.statusBlue
        case "running": return signal ? Theme.signalGreen : Theme.statusGreen
        default: return Theme.textMuted
        }
    }

    static func toolStyle(_ tool: String) -> (name: String, fg: NSColor) {
        tool.lowercased() == "codex" ? ("Codex", Theme.violet) : ("AGY", Theme.sky)
    }

    static func displayTime(_ timestamp: Double) -> String {
        let date = Date(timeIntervalSince1970: timestamp)
        if Calendar.current.isDateInToday(date) {
            return date.formatted(.dateTime.hour().minute())
        }
        return date.formatted(.dateTime.month().day())
    }

    static func isMeaningfulDecision(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty { return false }
        let ignored: Set<String> = ["无", "无。", "暂无", "none", "n/a", "-", "—", "无，确认即继续/收尾"]
        return !ignored.contains(t.trimmingCharacters(in: CharacterSet(charactersIn: "。.")))
    }
}

// MARK: - Custom Vector Logo ("Dual-Orbit AI Spark")

enum BrandLogo {
    /// Two opposing sleek orbital arcs framing a crisp 4-point AI spark core.
    /// 浮窗四芒星使用调用方指定的主题色，菜单栏另行绘制。
    static func draw(in rect: NSRect, trackColor: NSColor, accentColor: NSColor) {
        let cx = rect.midX
        let cy = rect.midY
        let size = min(rect.width, rect.height)
        let r = size * 0.41
        let strokeW = max(1.45, size * 0.105)

        // Upper-left orbital arc (async track 1)
        let arc1 = NSBezierPath()
        arc1.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: 28, endAngle: 158, clockwise: false)
        arc1.lineWidth = strokeW
        arc1.lineCapStyle = .round
        trackColor.withAlphaComponent(0.90).setStroke()
        arc1.stroke()

        // Lower-right orbital arc (async track 2)
        let arc2 = NSBezierPath()
        arc2.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: 208, endAngle: 338, clockwise: false)
        arc2.lineWidth = strokeW
        arc2.lineCapStyle = .round
        trackColor.withAlphaComponent(0.55).setStroke()
        arc2.stroke()

        // 四芒星的颜色与外圈分开绘制。
        let outer = size * 0.27
        let inner = size * 0.085
        let spark = NSBezierPath()
        spark.move(to: NSPoint(x: cx, y: cy + outer))
        spark.curve(
            to: NSPoint(x: cx + outer, y: cy),
            controlPoint1: NSPoint(x: cx + inner, y: cy + inner),
            controlPoint2: NSPoint(x: cx + inner, y: cy + inner)
        )
        spark.curve(
            to: NSPoint(x: cx, y: cy - outer),
            controlPoint1: NSPoint(x: cx + inner, y: cy - inner),
            controlPoint2: NSPoint(x: cx + inner, y: cy - inner)
        )
        spark.curve(
            to: NSPoint(x: cx - outer, y: cy),
            controlPoint1: NSPoint(x: cx - inner, y: cy - inner),
            controlPoint2: NSPoint(x: cx - inner, y: cy - inner)
        )
        spark.curve(
            to: NSPoint(x: cx, y: cy + outer),
            controlPoint1: NSPoint(x: cx - inner, y: cy + inner),
            controlPoint2: NSPoint(x: cx - inner, y: cy + inner)
        )
        spark.close()
        accentColor.setFill()
        spark.fill()
    }

    /// Draws the central 4-point AI spark with Gemini-style 4-color luminous gradient.
    static func drawGeminiSpark(cx: CGFloat, cy: CGFloat, outer: CGFloat, inner: CGFloat) {
        let spark = NSBezierPath()
        spark.move(to: NSPoint(x: cx, y: cy + outer))
        spark.curve(
            to: NSPoint(x: cx + outer, y: cy),
            controlPoint1: NSPoint(x: cx + inner, y: cy + inner),
            controlPoint2: NSPoint(x: cx + inner, y: cy + inner)
        )
        spark.curve(
            to: NSPoint(x: cx, y: cy - outer),
            controlPoint1: NSPoint(x: cx + inner, y: cy - inner),
            controlPoint2: NSPoint(x: cx + inner, y: cy - inner)
        )
        spark.curve(
            to: NSPoint(x: cx - outer, y: cy),
            controlPoint1: NSPoint(x: cx - inner, y: cy - inner),
            controlPoint2: NSPoint(x: cx - inner, y: cy - inner)
        )
        spark.curve(
            to: NSPoint(x: cx, y: cy + outer),
            controlPoint1: NSPoint(x: cx - inner, y: cy + inner),
            controlPoint2: NSPoint(x: cx - inner, y: cy + inner)
        )
        spark.close()

        NSGraphicsContext.saveGraphicsState()
        spark.addClip()

        NSColor(srgbRed: 0.26, green: 0.52, blue: 0.96, alpha: 1.0).setFill()
        NSRect(x: cx - outer, y: cy - outer, width: outer * 2, height: outer * 2).fill()

        let blobs: [(CGFloat, CGFloat, NSColor, CGFloat)] = [
            (0.0,   0.95, NSColor(srgbRed: 0.95, green: 0.27, blue: 0.24, alpha: 1.0), 1.15), // Red (top)
            (-0.92, 0.20, NSColor(srgbRed: 0.99, green: 0.76, blue: 0.08, alpha: 1.0), 1.05), // Yellow (left)
            (-0.30,-0.92, NSColor(srgbRed: 0.20, green: 0.72, blue: 0.36, alpha: 1.0), 1.05), // Green (bottom)
            (0.90, -0.15, NSColor(srgbRed: 0.26, green: 0.54, blue: 1.00, alpha: 1.0), 1.15), // Blue (right)
        ]
        for (dx, dy, col, radMul) in blobs {
            let pt = NSPoint(x: cx + outer * dx, y: cy + outer * dy)
            if let g = NSGradient(colorsAndLocations: (col, 0.0), (col.withAlphaComponent(0.0), 1.0)) {
                g.draw(fromCenter: pt, radius: 0, toCenter: pt, radius: outer * radMul, options: [])
            }
        }
        if let sheen = NSGradient(colorsAndLocations:
            (NSColor.white.withAlphaComponent(0.28), 0.0),
            (NSColor.white.withAlphaComponent(0.0), 1.0)
        ) {
            sheen.draw(fromCenter: NSPoint(x: cx, y: cy), radius: 0, toCenter: NSPoint(x: cx, y: cy), radius: outer * 0.50, options: [])
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    static func menuBarImage(isDarkMenuBar: Bool) -> NSImage {
        let trackColor = isDarkMenuBar
            ? NSColor(srgbRed: 0.96, green: 0.97, blue: 1.00, alpha: 1.0)
            : NSColor(srgbRed: 0.14, green: 0.16, blue: 0.22, alpha: 1.0)
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let cx = insetRect.midX
            let cy = insetRect.midY
            let size = min(insetRect.width, insetRect.height)
            let r = size * 0.41
            let strokeW = max(1.5, size * 0.105)

            let arc1 = NSBezierPath()
            arc1.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: 28, endAngle: 158, clockwise: false)
            arc1.lineWidth = strokeW
            arc1.lineCapStyle = .round
            trackColor.withAlphaComponent(0.92).setStroke()
            arc1.stroke()

            let arc2 = NSBezierPath()
            arc2.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: 208, endAngle: 338, clockwise: false)
            arc2.lineWidth = strokeW
            arc2.lineCapStyle = .round
            trackColor.withAlphaComponent(isDarkMenuBar ? 0.55 : 0.48).setStroke()
            arc2.stroke()

            drawGeminiSpark(cx: cx, cy: cy, outer: size * 0.29, inner: size * 0.088)
            return true
        }
        img.isTemplate = false
        return img
    }
}

final class LogoView: NSView {
    var accentColor: NSColor = Theme.textMuted {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        BrandLogo.draw(in: bounds, trackColor: Theme.textPrimary, accentColor: accentColor)
    }
}

// Crisp minimal monochrome vector glyph silhouettes matching official desktop logo shapes
final class ToolGlyphView: NSView {
    var tool: String = "agy"
    var glyphColor: NSColor = Theme.sky

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let w = bounds.width
        let h = bounds.height
        glyphColor.setStroke()
        glyphColor.setFill()

        if tool.lowercased() == "codex" {
            // Precision 6-scallop Codex cloud rosette (balanced core + smooth symmetric lobes)
            // faithfully mirroring official `icon-codex-dark-color.png` with crisp cutout `>_`
            let cx = w * 0.50
            let cy = h * 0.50
            let s = min(w, h)

            let cloud = NSBezierPath()
            // Solid center core ensures zero interior pinholes
            let coreR = s * 0.28
            cloud.appendOval(in: NSRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))

            // 6 harmonious cloud lobes around the perimeter (slightly tilted ~12 deg like official Codex)
            let lobeSpecs: [(Double, CGFloat, CGFloat)] = [
                (96,  0.22, 0.27), // top crown (slightly fuller)
                (38,  0.23, 0.24), // top-right
                (-18, 0.24, 0.23), // lower-right
                (-78, 0.22, 0.25), // bottom
                (-142, 0.23, 0.24),// lower-left
                (156, 0.23, 0.24), // upper-left
            ]
            for (deg, distMul, radMul) in lobeSpecs {
                let rad = deg * Double.pi / 180.0
                let lx = cx + s * distMul * CGFloat(cos(rad))
                let ly = cy + s * distMul * CGFloat(sin(rad))
                let lr = s * radMul
                cloud.appendOval(in: NSRect(x: lx - lr, y: ly - lr, width: lr * 2, height: lr * 2))
            }
            glyphColor.setFill()
            cloud.fill()

            Theme.panelTint.setStroke()

            let chevron = NSBezierPath()
            chevron.move(to: NSPoint(x: w * 0.29, y: h * 0.67))
            chevron.line(to: NSPoint(x: w * 0.44, y: h * 0.50))
            chevron.line(to: NSPoint(x: w * 0.29, y: h * 0.33))
            chevron.lineWidth = max(1.35, s * 0.105)
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            chevron.stroke()

            let underscore = NSBezierPath()
            underscore.move(to: NSPoint(x: w * 0.52, y: h * 0.36))
            underscore.line(to: NSPoint(x: w * 0.72, y: h * 0.36))
            underscore.lineWidth = max(1.35, s * 0.105)
            underscore.lineCapStyle = .round
            underscore.stroke()
        } else {
            // Iconic Antigravity tapered organic filled arch "A" (thick rounded crest + slender flared legs)
            let shape = NSBezierPath()
            // Start at outer bottom-left tip
            shape.move(to: NSPoint(x: w * 0.08, y: h * 0.14))
            // Outer left curve rising smoothly to top apex
            shape.curve(
                to: NSPoint(x: w * 0.50, y: h * 0.91),
                controlPoint1: NSPoint(x: w * 0.23, y: h * 0.25),
                controlPoint2: NSPoint(x: w * 0.30, y: h * 0.91)
            )
            // Outer right curve sweeping down to bottom-right tip
            shape.curve(
                to: NSPoint(x: w * 0.92, y: h * 0.14),
                controlPoint1: NSPoint(x: w * 0.70, y: h * 0.91),
                controlPoint2: NSPoint(x: w * 0.77, y: h * 0.25)
            )
            // Tiny rounded right foot tip
            shape.curve(
                to: NSPoint(x: w * 0.80, y: h * 0.12),
                controlPoint1: NSPoint(x: w * 0.93, y: h * 0.09),
                controlPoint2: NSPoint(x: w * 0.85, y: h * 0.08)
            )
            // Inner right curve rising to lower arched bridge (creates signature thick upper crest!)
            shape.curve(
                to: NSPoint(x: w * 0.50, y: h * 0.44),
                controlPoint1: NSPoint(x: w * 0.68, y: h * 0.26),
                controlPoint2: NSPoint(x: w * 0.62, y: h * 0.44)
            )
            // Inner left curve descending to bottom-left foot
            shape.curve(
                to: NSPoint(x: w * 0.20, y: h * 0.12),
                controlPoint1: NSPoint(x: w * 0.38, y: h * 0.44),
                controlPoint2: NSPoint(x: w * 0.32, y: h * 0.26)
            )
            // Tiny rounded left foot tip back to start
            shape.curve(
                to: NSPoint(x: w * 0.08, y: h * 0.14),
                controlPoint1: NSPoint(x: w * 0.15, y: h * 0.08),
                controlPoint2: NSPoint(x: w * 0.07, y: h * 0.09)
            )
            shape.close()
            shape.fill()
        }
    }
}

// MARK: - Subtle Hover Icon+Text Button

// 1× 小尺寸下，系统符号会独立取整宽高。按像素网格绘制会话操作图标。
private enum ActionGlyph: String {
    case open = "arrow.up.forward.app"
    case switchWindow = "macwindow.on.rectangle"
    case memo = "square.and.pencil"
    case dismiss = "xmark"
    case confirm = "checkmark"

    func image(color: NSColor, full: Bool) -> NSImage {
        let width: CGFloat = self == .switchWindow ? 14 : self == .dismiss ? 10 : 12
        let height: CGFloat = self == .dismiss || self == .confirm ? 10 : 12
        // 完整卡片的按钮高 25 pt，画布下方多留一行，使图标与文字按同一方向取整。
        return NSImage(size: NSSize(width: width, height: height + (full ? 1 : 0)), flipped: true) {
            _ in
            color.setStroke()
            func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat = 1.1) {
                let path = NSBezierPath()
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.lineWidth = width
                for (i, p) in points.enumerated() {
                    let pt = NSPoint(x: p.0, y: p.1)
                    if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
                }
                path.stroke()
            }
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
                let p = NSBezierPath(
                    roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
                p.lineWidth = 1
                p.stroke()
            }
            switch self {
            case .dismiss:
                line([(1, 1), (9, 9)], 1.26)
                line([(1, 9), (9, 1)], 1.26)
            case .confirm:
                line([(1, 5), (4, 8.5), (10.5, 1.5)], 1.3)
            case .open:
                box(0.5, 0.5, 11, 11, 2.5)
                line([(3.5, 8.5), (8.5, 3.5)])
                line([(4.5, 3.5), (8.5, 3.5), (8.5, 7.5)])
            case .memo:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: 6.5, y: 1.5))
                p.line(to: NSPoint(x: 2.5, y: 1.5))
                p.curve(
                    to: NSPoint(x: 0.5, y: 3.5), controlPoint1: NSPoint(x: 1.2, y: 1.5),
                    controlPoint2: NSPoint(x: 0.5, y: 2.2))
                p.line(to: NSPoint(x: 0.5, y: 9.5))
                p.curve(
                    to: NSPoint(x: 2.5, y: 11.5), controlPoint1: NSPoint(x: 0.5, y: 10.8),
                    controlPoint2: NSPoint(x: 1.2, y: 11.5))
                p.line(to: NSPoint(x: 8.5, y: 11.5))
                p.curve(
                    to: NSPoint(x: 10.5, y: 9.5), controlPoint1: NSPoint(x: 9.8, y: 11.5),
                    controlPoint2: NSPoint(x: 10.5, y: 10.8))
                p.line(to: NSPoint(x: 10.5, y: 5.5))
                p.lineWidth = 1
                p.lineCapStyle = .round
                p.stroke()
                line([(4.5, 7.5), (9.5, 2.5)], 1.45)
                line([(10.9, 1.1), (11.1, 0.9)], 1.35)
            case .switchWindow:
                box(3.5, 3.5, 10, 8, 1.5)
                let p = NSBezierPath()
                p.move(to: NSPoint(x: 1.5, y: 8.5))
                p.curve(
                    to: NSPoint(x: 0.5, y: 7), controlPoint1: NSPoint(x: 0.7, y: 8.5),
                    controlPoint2: NSPoint(x: 0.5, y: 7.9))
                p.line(to: NSPoint(x: 0.5, y: 2))
                p.curve(
                    to: NSPoint(x: 2, y: 0.5), controlPoint1: NSPoint(x: 0.5, y: 1),
                    controlPoint2: NSPoint(x: 1, y: 0.5))
                p.line(to: NSPoint(x: 9, y: 0.5))
                p.curve(
                    to: NSPoint(x: 10.5, y: 1.5), controlPoint1: NSPoint(x: 9.9, y: 0.5),
                    controlPoint2: NSPoint(x: 10.5, y: 0.7))
                p.lineWidth = 1
                p.lineCapStyle = .round
                p.stroke()
            }
            return true
        }
    }
}

private final class StandaloneSymbolButton: HoverActionButton {
    // 只校准 2× 的原生独立符号，保留按钮背景、焦点和完整点击区域。
    override func draw(_ dirtyRect: NSRect) {
        guard window?.backingScaleFactor == 2 else {
            super.draw(dirtyRect)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: isFlipped ? -0.5 : 0.5)
        super.draw(dirtyRect)
    }
}

class HoverActionButton: NSButton {
    var task: TaskItem?
    var baseBgColor: NSColor = .clear {
        didSet { updateBackground() }
    }
    private var hovered = false
    private var actionIcon: (symbol: NSImage, glyph: ActionGlyph, color: NSColor)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateActionIcon()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateActionIcon()
    }

    private func updateActionIcon() {
        guard let actionIcon, let window else { return }
        // 只替换图像，保留按键尺寸、焦点和悬停状态。以窗口实际所在屏幕为准。
        if window.backingScaleFactor == 1 {
            image = actionIcon.glyph.image(color: actionIcon.color, full: frame.height == 25)
        } else if image !== actionIcon.symbol {
            image = actionIcon.symbol
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
        updateActionIcon()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = hovered ? Theme.hover : baseBgColor
            layer?.backgroundColor = color.cgColor
        }
    }
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func commonInit() {
        isBordered = false
        setButtonType(.momentaryChange)
        refusesFirstResponder = true
        wantsLayer = true
        layer?.cornerRadius = 5
        imagePosition = .imageLeading
        imageHugsTitle = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        hovered = true
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateBackground()
    }

    static func make(
        title: String,
        symbol: String,
        color: NSColor,
        fontSize: CGFloat = 11,
        weight: NSFont.Weight = .regular,
        symbolPointSize: CGFloat = 10.5,
        target: AnyObject?,
        action: Selector,
        enabled: Bool = true
    ) -> HoverActionButton {
        let lift = title.isEmpty && (symbol == ActionGlyph.memo.rawValue || symbol == "arrow.trianglehead.2.clockwise")
        let btn = lift ? StandaloneSymbolButton(frame: .zero) : HoverActionButton(frame: .zero)
        btn.target = target
        btn.action = action
        btn.isEnabled = enabled

        let fg = enabled ? color : Theme.textDisabled
        // 图标和标题之间沿用 AppKit 的紧凑间距，标题前不插入空格。
        btn.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: weight),
                .foregroundColor: fg,
            ]
        )

        if !symbol.isEmpty, let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: weight)
                .applying(.init(paletteColors: [fg]))
            btn.image = sym.withSymbolConfiguration(cfg)
            if let native = btn.image, let glyph = ActionGlyph(rawValue: symbol) {
                btn.actionIcon = (native, glyph, fg)
            }
        }

        if title.isEmpty { btn.imagePosition = .imageOnly }
        btn.sizeToFit()
        btn.frame.size.width = ceil(btn.frame.width) + 10
        btn.frame.size.height = 25
        btn.layer?.cornerRadius = 12.5
        return btn
    }
}

// MARK: - 数据来源和本轮操作

enum BoardSection: Int, CaseIterable {
    case attention, replies, running

    var title: String {
        switch self {
        case .attention: return "待我处理"
        case .replies: return "未读回复"
        case .running: return "执行中"
        }
    }

    init?(_ task: TaskItem) {
        guard !task.archived else { return nil }
        switch task.status {
        case "waiting_decision", "blocked", "ready_review": self = .attention
        case "reply" where task.unread: self = .replies
        case "running": self = .running
        default: return nil
        }
    }
}

struct BoardSections {
    let items: [BoardSection: [TaskItem]]

    init(_ state: BoardState) {
        let sorted = state.tasks.values.sorted { lhs, rhs in
            let lhsPriority = StatusInfo.priority(lhs.status)
            let rhsPriority = StatusInfo.priority(rhs.status)
            if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }
        var groups: [BoardSection: [TaskItem]] = [:]
        for task in sorted {
            guard let section = BoardSection(task) else { continue }
            groups[section, default: []].append(task)
        }
        items = groups
    }

    subscript(section: BoardSection) -> [TaskItem] { items[section] ?? [] }

    // 分组内已按阻塞、待拍板、待验收排序，只从实际可见的会话取色。
    func color(for section: BoardSection, signal: Bool = false) -> NSColor {
        guard let first = self[section].first else { return Theme.textMuted }
        return StatusInfo.color(first.status, signal: signal)
    }

    var accent: NSColor {
        guard let first = BoardSection.allCases.first(where: { !self[$0].isEmpty }) else {
            return Theme.idle
        }
        return color(for: first, signal: true)
    }
}

enum ActionKind: String, Encodable {
    case dismiss, memo
}

struct BoardAction: Encodable {
    let id: String
    let turnKey: String
    let revision: String
    let action: ActionKind
    let text: String?

    init?(_ task: TaskItem, kind: ActionKind, text: String?) {
        guard let turnKey = task.turnKey, !turnKey.isEmpty,
              let revision = task.revision, !revision.isEmpty else { return nil }
        id = task.id
        self.turnKey = turnKey
        self.revision = revision
        action = kind
        self.text = text
    }
}

struct StateStamp: Equatable {
    let modified: Date?
    let inode: UInt64?
    let size: UInt64?

    init?(_ url: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        modified = attrs[.modificationDate] as? Date
        inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        size = (attrs[.size] as? NSNumber)?.uint64Value
    }
}

struct BoardBridge {
    let directory: URL
    private let queue = DispatchQueue(label: "local.aiboard.python", qos: .utility)

    static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ai-board", isDirectory: true)
    }

    static var liveDirectory: URL {
        if let value = ProcessInfo.processInfo.environment["AI_BOARD_DIR"], !value.isEmpty {
            return URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
        }
        return defaultDirectory
    }

    var stateURL: URL { directory.appendingPathComponent("state.json") }

    func load() throws -> BoardState {
        let bytes = try Data(contentsOf: stateURL)
        return try JSONDecoder().decode(BoardState.self, from: bytes)
    }

    func run(_ command: String, data: Data? = nil) async -> Int32 {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: execute(command, data: data))
            }
        }
    }

    private func execute(_ command: String, data: Data?) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        // 正式应用只执行签名包内的脚本，控制器测试使用独立的临时目录。
        #if BOARD_TEST
        let script = directory.appendingPathComponent("src/board.py")
        #else
        guard let script = Bundle.main.url(forResource: "board", withExtension: "py", subdirectory: "src") else {
            return 2
        }
        #endif
        process.arguments = ["-B", "-E", "-s", script.path, command]
        var env = ProcessInfo.processInfo.environment
        env["AI_BOARD_DIR"] = directory.path
        process.environment = env
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let input = data.map { _ in Pipe() }
        process.standardInput = input ?? FileHandle.nullDevice

        do {
            try process.run()
            if let input, let data {
                do {
                    try input.fileHandleForWriting.write(contentsOf: data)
                } catch {
                    try? input.fileHandleForWriting.close()
                    process.waitUntilExit()
                    return 2
                }
                try? input.fileHandleForWriting.close()
            }
            process.waitUntilExit()
            return process.terminationReason == .exit ? process.terminationStatus : 2
        } catch {
            return 2
        }
    }
}

// MARK: - 悬浮窗

final class HUDPanel: NSPanel {
    var allowKeyFocus = false
    override var canBecomeKey: Bool { allowKeyFocus }
    override var canBecomeMain: Bool { false }
}

final class DraggablePillView: NSView {
    var onTap: (() -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?
    private var dragStartScreen: NSPoint = .zero
    private var windowStartOrigin: NSPoint = .zero
    private var didDrag = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var candidate: NSView? = hit
        while let view = candidate, view !== self {
            if view is NSButton { return view }
            candidate = view.superview
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        dragStartScreen = NSEvent.mouseLocation
        windowStartOrigin = window?.frame.origin ?? .zero
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartScreen.x
        let dy = current.y - dragStartScreen.y
        if hypot(dx, dy) > 4 { didDrag = true }
        if didDrag, let window {
            let origin = NSPoint(x: windowStartOrigin.x + dx, y: windowStartOrigin.y + dy)
            window.setFrameOrigin(origin)
            onDragMoved?(origin)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag { onTap?() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onTap else { return false }
        onTap()
        return true
    }
}

// CALayer 保存的是固定 CGColor。外观变化时只重算图层颜色，保留滚动位置和输入焦点。
class SurfaceView: NSView {
    private var fill: NSColor = .clear
    private var border: NSColor?

    func style(fill: NSColor, radius: CGFloat, border: NSColor? = nil) {
        wantsLayer = true
        self.fill = fill
        self.border = border
        layer?.cornerRadius = radius
        layer?.borderWidth = border == nil ? 0 : 0.5
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = border?.cgColor
        }
    }
}

class FlippedView: SurfaceView {
    override var isFlipped: Bool { true }
}

// SF Symbols 在不同倍率下的内边距可能相差一个物理像素。
// 保存初始坐标，跨屏时只移动图标，避免在 1× 屏幕上插值模糊。
private final class BoardSymbolView: NSImageView {
    private var initialY: CGFloat?
    var offset: (standard: CGFloat, retina: CGFloat) = (0, 0)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        alignSymbol()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        alignSymbol()
    }

    private func alignSymbol() {
        guard let window, let superview else { return }
        let y = initialY ?? frame.minY
        initialY = y
        let delta = window.backingScaleFactor == 1 ? offset.standard : offset.retina
        frame.origin.y = y + (superview.isFlipped ? delta : -delta)
    }
}

final class TaskCardView: FlippedView {
    // 0.5 pt 分隔线会让相邻卡片交替落在半像素上。保留布局原值，往返切屏不累计偏移。
    private var layoutY: CGFloat?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        alignRow()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        alignRow()
    }

    private func alignRow() {
        guard let window else { return }
        let y = layoutY ?? frame.minY
        layoutY = y
        let aligned = window.backingScaleFactor == 1 ? y.rounded() : y
        if frame.minY != aligned { setFrameOrigin(NSPoint(x: frame.minX, y: aligned)) }
    }
}

@MainActor
final class BoardAppController: NSObject, NSApplicationDelegate, NSTextFieldDelegate, NSMenuDelegate {
    private let bridge: BoardBridge
    private let snapshotMode: Bool
    private var statusItem: NSStatusItem?
    private var appearanceObservation: NSKeyValueObservation?
    private var lastMenuDark: Bool?
    private var panel: HUDPanel!
    private let tint = SurfaceView()
    private var visualEffect: NSVisualEffectView!
    private var contentContainer: NSView!
    private weak var currentScrollView: NSScrollView?
    private weak var pulseTargetView: NSView?
    private var sectionOffsets: [BoardSection: CGFloat] = [:]
    private var savedScrollY: CGFloat = 0

    private var state = BoardState(version: 1, updatedAt: 0, tasks: [:], syncErrors: nil)
    private var sections = BoardSections(BoardState(version: 1, updatedAt: 0, tasks: [:], syncErrors: nil))
    private static let idleMessages = ["喝杯咖啡吧", "摸鱼时间到", "风平浪静", "清空啦！", "AI 偷懒中"]
    private var idleMessage = BoardAppController.idleMessages.randomElement()!
    private var stateStamp: StateStamp?
    private var hasSnapshot = false
    private var stateReadFailed = false
    private var syncCommandFailed = false
    private var actionFailure: String?
    private var pendingActionIds: Set<String> = []
    private var syncInProgress = false
    private var isExpanded = false
    private var editingTask: TaskItem?
    private weak var memoField: NSTextField?

    private var anchorTopRight = NSPoint.zero
    private let posXKey = "AIBoard.AnchorTopRight.X"
    private let posYKey = "AIBoard.AnchorTopRight.Y"
    private var pollTimer: Timer?
    private var syncTimer: Timer?

    init(directory: URL, snapshotMode: Bool = false) {
        bridge = BoardBridge(directory: directory)
        self.snapshotMode = snapshotMode
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPanel()
        loadAnchorPosition()
        isExpanded = CommandLine.arguments.contains("--expanded")
        reloadState(force: true, redraw: true)
        panel.orderFrontRegardless()
        runSync()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reloadState() }
        }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runSync() }
        }
    }

    private func reloadState(force: Bool = false, redraw: Bool = false) {
        guard !snapshotMode else { return }
        let stamp = StateStamp(bridge.stateURL)
        guard force || stamp != stateStamp else { return }
        let hadReadError = stateReadFailed
        let previousTasks = state.tasks
        let previousErrors = state.syncErrors
        do {
            let loaded = try bridge.load()
            stateStamp = stamp
            stateReadFailed = false
            hasSnapshot = true
            state = loaded
        } catch {
            stateStamp = stamp
            stateReadFailed = true
        }
        let tasksChanged = previousTasks != state.tasks
        var shouldPulse = false
        if tasksChanged {
            let updated = BoardSections(state)
            let oldAlerts = sections[.attention] + sections[.replies]
            let oldKeys = Set(oldAlerts.map(alertKey))
            shouldPulse = (updated[.attention] + updated[.replies]).contains { !oldKeys.contains(alertKey($0)) }
            // 仅在最后一张可见卡片移出时换一句，刷新、切换外观和展开收起都沿用原句。
            if !sections.items.isEmpty && updated.items.isEmpty {
                let previous = idleMessage
                idleMessage = Self.idleMessages.filter { $0 != previous }.randomElement() ?? previous
            }
            sections = updated
        }
        if redraw || tasksChanged || previousErrors != state.syncErrors || hadReadError != stateReadFailed {
            refreshView()
        }
        if shouldPulse && !isExpanded { pulse() }
    }

    private func alertKey(_ task: TaskItem) -> [String] {
        [task.id, task.turnKey ?? "", task.status]
    }

    private func runSync() {
        guard !snapshotMode, !syncInProgress else { return }
        syncInProgress = true
        Task {
            let result = await bridge.run("sync")
            syncInProgress = false
            let changed = syncCommandFailed != (result != 0)
            syncCommandFailed = result != 0
            reloadState(force: true, redraw: changed)
        }
    }

    private func requestAction(_ kind: ActionKind, task: TaskItem, text: String? = nil) {
        guard !snapshotMode, !pendingActionIds.contains(task.id) else { return }
        guard let action = BoardAction(task, kind: kind, text: text),
              let payload = try? JSONEncoder().encode(action) else {
            actionFailure = "这张卡片尚未同步完成，请先同步。"
            refreshView()
            return
        }
        actionFailure = nil
        pendingActionIds.insert(task.id)
        refreshView()
        Task {
            let result = await bridge.run("action", data: payload)
            pendingActionIds.remove(task.id)
            if result == 3 {
                actionFailure = "卡片已更新，请查看当前内容后重试。"
            } else if result != 0 {
                actionFailure = "未能保存操作，请重试。"
            }
            reloadState(force: true, redraw: true)
        }
    }

    private var sourceErrors: String? {
        guard let errors = state.syncErrors, !errors.isEmpty else { return nil }
        let reasons = ["数据库正在切换", "数据库文件暂不可用", "无权读取数据库", "无法打开数据库",
                       "数据库结构不匹配", "数据库繁忙", "数据库格式异常", "数据库读取失败"]
        let messages = errors.keys.sorted().map { key -> String in
            let name: String
            switch key.lowercased() {
            case "codex": name = "Codex"
            case "agy", "antigravity": name = "AGY"
            default: return "来源同步异常"
            }
            // 不展示底层异常原文。兼容旧快照的单条日志错误和通用错误。
            let detail = errors[key] ?? ""
            for reason in reasons where detail == "\(name) \(reason)，已保留上次状态" {
                return "\(name) \(reason)"
            }
            if let count = detail.split(separator: " ").dropFirst(2).first.flatMap({ Int($0) }),
               count > 0, detail == "\(name) 有 \(count) 个会话暂未同步，已保留上次状态" {
                return "\(name) 有 \(count) 个会话暂未同步"
            }
            return "\(name) 同步异常"
        }
        return messages.joined(separator: " · ")
    }

    private var syncIssue: String? {
        if stateReadFailed {
            return hasSnapshot ? "无法读取最新看板，显示上次同步内容。" : "暂无法读取看板，等待同步。"
        }
        if syncCommandFailed { return "同步失败，显示上次同步内容。" }
        return sourceErrors
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            updateStatusBarIcon(button)
            button.toolTip = "AI 看板"
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] button, _ in
                Task { @MainActor in self?.updateStatusBarIcon(button) }
            }
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
    }

    private func updateStatusBarIcon(_ button: NSStatusBarButton) {
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // 设置图标本身也可能触发 effectiveAppearance 通知。仅在深浅模式切换时换图。
        guard lastMenuDark != isDark else { return }
        lastMenuDark = isDark
        button.image = BrandLogo.menuBarImage(isDarkMenuBar: isDark)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for section in BoardSection.allCases {
            addMenuItem(menu, "\(section.title)  \(sections[section].count)", action: nil)
        }
        if let issue = syncIssue ?? actionFailure {
            addMenuItem(menu, issue, symbol: "exclamationmark.circle", action: nil)
        }
        menu.addItem(.separator())
        addMenuItem(
            menu, panel.isVisible ? "隐藏悬浮窗" : "显示悬浮窗",
            symbol: panel.isVisible ? "eye.slash" : "eye", action: #selector(toggleVisible)
        )
        addMenuItem(
            menu, syncInProgress ? "正在同步…" : "立即同步双端状态",
            symbol: "arrow.clockwise", action: syncInProgress ? nil : #selector(manualSync)
        )
        addMenuItem(menu, "悬浮窗归位", symbol: "arrow.up.right.square", action: #selector(resetPosition))
        if bridge.directory.standardizedFileURL == BoardBridge.defaultDirectory.standardizedFileURL {
            let login = addMenuItem(menu, "登录时自动启动", action: #selector(toggleLaunchAtLogin))
            login.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
        }
        menu.addItem(.separator())
        addMenuItem(menu, "退出 AI 看板", action: #selector(quit), key: "q")
    }

    @discardableResult
    private func addMenuItem(
        _ menu: NSMenu, _ title: String, symbol: String? = nil, action: Selector?,
        key: String = ""
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = action != nil
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(item)
        return item
    }

    private func setupPanel() {
        let initial = NSRect(x: 0, y: 0, width: 200, height: 40)
        panel = HUDPanel(
            contentRect: initial, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false

        visualEffect = NSVisualEffectView(frame: initial)
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.masksToBounds = true

        tint.frame = initial
        tint.autoresizingMask = [.width, .height]
        visualEffect.addSubview(tint)

        contentContainer = NSView(frame: initial)
        contentContainer.autoresizingMask = [.width, .height]
        visualEffect.addSubview(contentContainer)
        panel.contentView = visualEffect
    }

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/io.github.puqinsi.aiboard.plist")
    }

    private var anchorScreen: NSScreen? {
        NSScreen.screens.first { $0.visibleFrame.contains(anchorTopRight) } ?? NSScreen.main
    }

    private func defaultAnchor() -> NSPoint {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.maxX - 18, y: visible.maxY - 14)
    }

    private func loadAnchorPosition() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: posXKey) != nil, defaults.object(forKey: posYKey) != nil {
            anchorTopRight = NSPoint(x: defaults.double(forKey: posXKey), y: defaults.double(forKey: posYKey))
        } else {
            anchorTopRight = defaultAnchor()
        }
    }

    private func recordAnchor(_ point: NSPoint) {
        guard !snapshotMode else { return }
        anchorTopRight = point
        UserDefaults.standard.set(point.x, forKey: posXKey)
        UserDefaults.standard.set(point.y, forKey: posYKey)
    }

    private var panelRadius: CGFloat { isExpanded ? 19 : 20 }

    private func applyFrame(_ size: NSSize) {
        var origin = NSPoint.zero
        if !snapshotMode, let screen = anchorScreen?.visibleFrame {
            origin = NSPoint(
                x: min(max(anchorTopRight.x - size.width, screen.minX + 8), screen.maxX - size.width - 8),
                y: min(max(anchorTopRight.y - size.height, screen.minY + 8), screen.maxY - size.height - 8)
            )
        }
        let frame = NSRect(origin: origin, size: size)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        visualEffect.frame = NSRect(origin: .zero, size: size)
        tint.frame = visualEffect.bounds
        contentContainer.frame = visualEffect.bounds

        // behindWindow 的模糊由窗口系统合成，单独裁剪 CALayer 仍会在四角留下矩形背景。
        let radius = panelRadius
        if visualEffect.maskImage?.size != size || visualEffect.layer?.cornerRadius != radius {
            visualEffect.layer?.cornerRadius = radius
            visualEffect.maskImage = NSImage(size: size, flipped: false) { rect in
                NSColor.white.setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                return true
            }
            panel.invalidateShadow()
        }
    }

    private func connectDrag(_ view: DraggablePillView) {
        view.onDragMoved = { [weak self] origin in
            guard let self else { return }
            recordAnchor(NSPoint(x: origin.x + panel.frame.width, y: origin.y + panel.frame.height))
        }
    }

    private func refreshView() {
        if editingTask == nil { render() }
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let scroll = currentScrollView {
            savedScrollY = scroll.contentView.bounds.origin.y
        }
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        currentScrollView = nil
        pulseTargetView = nil
        sectionOffsets.removeAll()

        tint.style(fill: Theme.panelTint, radius: panelRadius, border: Theme.hairline)
        if isExpanded {
            renderExpanded()
        } else {
            savedScrollY = 0
            renderCollapsed()
        }
    }

    private func renderCollapsed() {
        let height: CGFloat = 40
        var x: CGFloat = 14
        let pill = DraggablePillView()
        pill.onTap = { [weak self] in
            self?.isExpanded = true
            self?.render()
        }
        connectDrag(pill)

        let mark = logo(size: 18)
        centerVertically(mark, x: x, in: height, parent: pill, offset: sections.items.isEmpty ? 0.5 : 0)
        pulseTargetView = mark
        x = mark.frame.maxX + 11

        var descriptions: [String] = []
        let visible = BoardSection.allCases.filter { !sections[$0].isEmpty }
        for section in visible {
            let count = sections[section].count
            if !descriptions.isEmpty {
                let divider = box(width: 0.5, height: 16, fill: Theme.hairline)
                centerVertically(divider, x: x, in: height, parent: pill)
                x = divider.frame.maxX + 11
            }
            descriptions.append("\(count) \(section.title)")
            let glyph = icon(sectionSymbol(section), color: sections.color(for: section, signal: true), size: 11)
            glyph.offset = (-1, section == .replies ? 0 : -0.5)
            centerVertically(glyph, x: x, in: height, parent: pill)
            let number = numberLabel(String(count), size: 14.5, color: Theme.textPrimary)
            centerVertically(number, x: glyph.frame.maxX + 2, in: height, parent: pill)
            x = number.frame.maxX - 2
            if visible.count == 1 {
                let label = fittedLabel(section.title, size: 11.5, weight: .regular, color: sections.color(for: section))
                centerVertically(label, x: x + 2, in: height, parent: pill)
                x = label.frame.maxX - 2
            }
            x += 11
        }
        if descriptions.isEmpty {
            let text = hasSnapshot && syncIssue == nil ? idleMessage : "等待同步"
            descriptions.append(text)
            let label = fittedLabel(text, size: 12.5, weight: .medium, color: Theme.textSecondary)
            centerVertically(label, x: x, in: height, parent: pill)
            x = label.frame.maxX + 11
        }
        pill.toolTip = descriptions.joined(separator: "，")
        if syncIssue != nil || actionFailure != nil {
            let warning = icon("exclamationmark.circle", color: syncIssue == nil ? Theme.signalAmber : Theme.signalRed, size: 11)
            warning.toolTip = syncIssue ?? actionFailure
            warning.offset = (0, -0.5)
            centerVertically(warning, x: x, in: height, parent: pill)
            x = warning.frame.maxX + 7
        }
        let chevron = icon("chevron.down", color: Theme.textMuted, size: 9)
        centerVertically(chevron, x: x, in: height, parent: pill)
        let size = NSSize(width: ceil(chevron.frame.maxX + 14), height: height)
        pill.frame = NSRect(origin: .zero, size: size)
        pill.setAccessibilityElement(true)
        pill.setAccessibilityRole(.button)
        pill.setAccessibilityLabel((["展开 AI 看板"] + descriptions).joined(separator: "，"))
        contentContainer.addSubview(pill)
        applyFrame(size)
    }

    private func renderExpanded() {
        let screen = snapshotMode ? nil : anchorScreen?.visibleFrame
        let width = min(420, (screen?.width ?? 436) - 16)
        let headerH: CGFloat = 91
        let pad: CGFloat = 16
        let cardWidth = width - 2 * pad
        let doc = FlippedView()
        var y: CGFloat = 0

        for (issue, color) in [(syncIssue, Theme.statusRed), (actionFailure, Theme.statusAmber)] {
            guard let issue else { continue }
            let warning = warningBanner(issue, width: cardWidth, color: color)
            place(warning, x: pad, y: y + 6, in: doc)
            y = warning.frame.maxY + 4
        }

        var hasRows = false
        for section in BoardSection.allCases where !sections[section].isEmpty {
            sectionOffsets[section] = y
            let running = section == .running
            let grouped = running && hasRows
            for (index, task) in sections[section].enumerated() {
                if hasRows {
                    let inset: CGFloat = running && index > 0 ? 25 : 0
                    let line = box(width: cardWidth - inset, height: 0.5, fill: Theme.hairline)
                    place(line, x: pad + inset, y: y, in: doc)
                    y = line.frame.maxY
                }
                if running && index == 0 {
                    if grouped {
                        let heading = sectionHeading(section)
                        place(heading, x: pad + 2, y: y + 12, in: doc)
                        y = heading.frame.maxY + 1
                    } else {
                        y += 6
                    }
                }
                let card = running ? compactCard(task, width: cardWidth) : fullCard(task, width: cardWidth)
                place(card, x: pad, y: y, in: doc)
                y = card.frame.maxY
                hasRows = true
            }
            if running { y += grouped ? 3 : 6 }
        }

        if sections.items.isEmpty {
            let message = hasSnapshot ? "没有待处理事项或执行中的会话" : "正在等待双端状态"
            let label = fittedLabel(message, size: 12, weight: .medium, color: Theme.textMuted)
            place(label, x: (width - label.frame.width) / 2, y: y + (75 - label.frame.height) / 2, in: doc)
            y += 75
        }

        doc.frame = NSRect(x: 0, y: 0, width: width, height: ceil(y + 9))
        let bodyH = min(doc.frame.height, min(510, (screen?.height ?? 640) - headerH - 16))
        applyFrame(NSSize(width: width, height: headerH + bodyH))

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: bodyH))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        contentContainer.addSubview(scroll)
        currentScrollView = scroll
        scrollTo(savedScrollY)

        let header = expandedHeader(width: width, height: headerH)
        place(header, x: 0, y: bodyH, in: contentContainer)
    }

    private func expandedHeader(width: CGFloat, height: CGFloat) -> NSView {
        let header = DraggablePillView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        connectDrag(header)
        place(logo(size: 18), x: 17, y: 57.5, in: header)
        let title = fittedLabel("AI 看板", size: 14, weight: .medium, color: Theme.textPrimary)
        place(title, x: 41, y: 67 - title.frame.height / 2, in: header)

        let refresh = NSImage(systemSymbolName: "arrow.trianglehead.2.clockwise", accessibilityDescription: nil) == nil
            ? "arrow.clockwise" : "arrow.trianglehead.2.clockwise"
        func control(_ symbol: String, _ label: String, _ action: Selector, x: CGFloat) {
            let button = HoverActionButton.make(
                title: "", symbol: symbol, color: Theme.textSecondary, weight: .semibold,
                symbolPointSize: 11.5, target: self, action: action
            )
            button.frame.size = NSSize(width: 25, height: 25)
            button.baseBgColor = Theme.control
            button.toolTip = label
            button.setAccessibilityLabel(label)
            place(button, x: x, y: 54, in: header)
        }
        control("chevron.up", "收起", #selector(collapseView), x: width - 42)
        control(refresh, "立即同步双端状态", #selector(manualSync), x: width - 75)

        let bar = box(width: width - 32, height: 36, fill: Theme.strip, radius: 11)
        place(bar, x: 16, y: 6, in: header)
        let tileWidth = (bar.frame.width - 1) / 3
        for (index, section) in BoardSection.allCases.enumerated() {
            let count = sections[section].count
            let button = HoverActionButton.make(
                title: "", symbol: "", color: Theme.textSecondary,
                target: self, action: #selector(jumpToSection(_:)), enabled: count > 0
            )
            button.tag = section.rawValue
            button.frame.size = NSSize(width: tileWidth, height: 36)
            button.layer?.cornerRadius = 11
            button.setAccessibilityLabel("\(section.title) \(count)")
            let color = sections.color(for: section)
            let label = fittedLabel(section.title, size: 11.5, weight: .regular, color: color)
            let glyph = icon(sectionSymbol(section), color: sections.color(for: section, signal: true), size: 11.5)
            if count == 0 { glyph.alphaValue = 0.65 }
            let number = numberLabel(String(count), size: 15.5, color: count > 0 ? Theme.textPrimary : Theme.textMuted)
            // 文本框两侧各有内边距，图文位置对齐到半点。
            let left = (tileWidth - glyph.frame.width - label.frame.width - number.frame.width - 3.5).rounded() / 2
            // 铃铛的可见中心比气泡、闪电高 1 pt。
            glyph.offset = section == .attention ? (1, 0.5) : (0, -0.5)
            centerVertically(glyph, x: left, in: 36, parent: button)
            centerVertically(label, x: glyph.frame.maxX + 0.5, in: 36, parent: button, offset: -0.5)
            centerVertically(number, x: label.frame.maxX + 3, in: 36, parent: button)
            let x = CGFloat(index) * (tileWidth + 0.5)
            if index > 0 {
                place(box(width: 0.5, height: 17, fill: Theme.hairline), x: x - 0.5, y: 9.5, in: bar)
            }
            place(button, x: x, y: 0, in: bar)
        }
        return header
    }

    private func sectionSymbol(_ section: BoardSection) -> String {
        switch section {
        case .attention: return "bell.fill"
        case .replies: return "bubble.left.fill"
        case .running: return "bolt.fill"
        }
    }

    private func sectionHeading(_ section: BoardSection) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 20))
        let color = sections.color(for: section)
        centerVertically(icon(sectionSymbol(section), color: sections.color(for: section, signal: true), size: 10.5), x: 0, in: 20, parent: view)
        let label = fittedLabel(section.title, size: 11.5, weight: .medium, color: color)
        centerVertically(label, x: 15, in: 20, parent: view, offset: 0.5)
        return view
    }

    private func warningBanner(_ message: String, width: CGFloat, color: NSColor) -> NSView {
        let label = wrappingLabel(message, width: width - 39, size: 11.4, color: color, lines: 2)
        let height = max(33, label.frame.height + 14)
        let view = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.style(fill: color.withAlphaComponent(0.09), radius: 8, border: color.withAlphaComponent(0.17))
        centerVertically(icon("exclamationmark.circle", color: color, size: 11), x: 10, in: height, parent: view)
        centerVertically(label, x: 28, in: height, parent: view, offset: 0.5)
        return view
    }

    private func fullCard(_ task: TaskItem, width: CGFloat) -> NSView {
        let card = TaskCardView()
        let cardPad: CGFloat = 2
        let contentWidth = width - cardPad * 2
        let glyph = toolGlyph(task.tool)
        place(glyph, x: cardPad, y: 15, in: card)
        let source = fittedLabel(StatusInfo.toolStyle(task.tool).name, size: 11.5,
                                 weight: .regular, color: Theme.textSecondary)
        place(source, x: glyph.frame.maxX + 4, y: 22.5 - source.frame.height / 2, in: card)
        let dot = box(width: 2.5, height: 2.5, fill: Theme.textMuted.withAlphaComponent(0.48), radius: 1.25)
        place(dot, x: source.frame.maxX + 5, y: 21, in: card)
        let status = fittedLabel(StatusInfo.label(task.status), size: 11.5,
                                 weight: .regular, color: StatusInfo.color(task.status))
        place(status, x: dot.frame.maxX + 5, y: 22.5 - status.frame.height / 2, in: card)
        var contextX = status.frame.maxX + 4
        if ["L2", "L3"].contains(task.riskLevel) {
            let risk = riskTag(task.riskLevel)
            place(risk, x: contextX, y: 15, in: card)
            contextX = risk.frame.maxX + 6
        }

        var right = width - cardPad
        let time = fittedLabel(StatusInfo.displayTime(task.updatedAt), size: 11, weight: .regular, color: Theme.textMuted)
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        time.sizeToFit()
        place(time, x: right - time.frame.width + 2, y: 22.5 - time.frame.height / 2, in: card)
        right = time.frame.minX - 9
        if task.unread && task.status != "reply" {
            let dot = box(width: 6, height: 6, fill: Theme.signalBlue, radius: 3)
            dot.toolTip = "未读"
            dot.setAccessibilityElement(true)
            dot.setAccessibilityLabel("未读")
            place(dot, x: right - 6, y: 19.5, in: card)
            right = dot.frame.minX - 9
        }

        let context = [task.workspaceLabel, task.branch]
            .filter { !$0.isEmpty && $0 != "独立对话" }.joined(separator: " · ")
        if !context.isEmpty, right - contextX > 35 {
            let label = fittedLabel(context, size: 10.4, weight: .regular, color: Theme.textMuted)
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = context
            label.frame.size.width = min(label.frame.width, right - contextX)
            place(label, x: contextX, y: 22.5 - label.frame.height / 2, in: card)
        }

        let title = wrappingLabel(task.title, width: width, size: 14, weight: .medium, lines: 2)
        place(title, x: 0, y: 38, in: card)
        var y = title.frame.maxY + 4
        if let focus = focusContent(task) {
            let detail = wrappingLabel(focus, width: width, size: 12.5, weight: .light, color: Theme.textSecondary, lines: 2)
            if let next = meaningful([task.nextStep], excluding: [focus, task.title]) {
                detail.toolTip = focus + "\n下一步 · " + next
                detail.setAccessibilityHelp(next)
            }
            place(detail, x: 0, y: y, in: card)
            y = detail.frame.maxY + 4
        }
        y = appendMemo(task, x: cardPad, y: y, width: contentWidth, in: card)
        let open = placeActions(task, in: card, width: width, pad: cardPad, y: y + 6, compact: false)
        card.frame = NSRect(x: 0, y: 0, width: width, height: open.frame.maxY + 14)
        return card
    }

    private func compactCard(_ task: TaskItem, width: CGFloat) -> NSView {
        let card = TaskCardView()
        let glyph = toolGlyph(task.tool)
        place(glyph, x: 2, y: 12.5, in: card)
        let open = placeActions(task, in: card, width: width, pad: 2, y: 8, compact: true)
        let titleX = glyph.frame.maxX + 6
        let title = wrappingLabel(
            task.title, width: max(20, open.frame.minX - titleX - 8), size: 12.5, weight: .regular, lines: 1
        )
        place(title, x: titleX, y: (40 - title.frame.height) / 2 - 0.5, in: card)
        let y = appendMemo(task, x: titleX, y: 36, width: width - titleX - 2, in: card)
        card.frame = NSRect(x: 0, y: 0, width: width, height: y + 4)
        return card
    }

    private func focusContent(_ task: TaskItem) -> String? {
        let values: [String]
        switch task.status {
        case "waiting_decision": values = [task.decision, task.summary]
        case "blocked": values = [task.verification, task.decision, task.summary]
        case "ready_review": values = [task.decision, task.verification, task.completed, task.summary]
        default: values = [task.summary, task.completed]
        }
        return meaningful(values + [task.nextStep], excluding: [task.title])
    }

    private func meaningful(_ values: [String], excluding: [String]) -> String? {
        values.lazy.map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
            .first { StatusInfo.isMeaningfulDecision($0) && !excluding.contains($0) && !["已闭环", "已闭环。"].contains($0) }
    }

    private func appendMemo(_ task: TaskItem, x: CGFloat, y: CGFloat, width: CGFloat, in card: TaskCardView) -> CGFloat {
        if editingTask?.id == task.id {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 25))
            field.stringValue = editingTask?.pinNote ?? ""
            field.placeholderString = "回车保存 · 留空清除 · Esc 取消"
            field.font = .systemFont(ofSize: 11.5)
            field.bezelStyle = .roundedBezel
            field.delegate = self
            field.setAccessibilityLabel("本地备忘")
            memoField = field
            place(field, x: x, y: y + 2, in: card)
            return field.frame.maxY + 4
        }
        guard !task.pinNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return y }
        let note = wrappingLabel(task.pinNote, width: width - 18, size: 11.5, color: Theme.textMuted, lines: 2)
        let glyph = icon("note.text", color: Theme.textMuted, size: 10)
        // 始终对齐备忘首行，换行时不随整段文字下移。
        glyph.offset = (0, 0.5)
        place(glyph, x: x + 1, y: y, in: card)
        place(note, x: x + 18, y: y, in: card)
        return note.frame.maxY + 5
    }

    private func placeActions(_ task: TaskItem, in card: TaskCardView, width: CGFloat,
                              pad: CGFloat, y: CGFloat, compact: Bool) -> HoverActionButton {
        let isCodex = task.tool.lowercased() == "codex"
        let title = isCodex ? "打开会话" : "切到 AGY"
        let open = HoverActionButton.make(
            title: title, symbol: isCodex ? "arrow.up.forward.app" : "macwindow.on.rectangle",
            color: Theme.textPrimary, symbolPointSize: 11, target: self, action: #selector(openTask(_:))
        )
        open.task = task
        open.frame.size = NSSize(width: 80, height: compact ? 24 : 25)
        open.layer?.cornerRadius = open.frame.height / 2
        open.baseBgColor = Theme.control
        open.setAccessibilityLabel(title)

        let pending = pendingActionIds.contains(task.id)
        let ready = !pending && BoardAction(task, kind: .memo, text: nil) != nil
        let review = task.status == "ready_review"
        let dismissTitle = review ? "本轮已处理" : "忽略本轮"
        let memoTitle = task.pinNote.isEmpty ? "添加备忘" : "编辑备忘"
        // SF Symbols 的可见高度各异，分别匹配 11 pt 中文标签的垂直中心。
        let dismiss = HoverActionButton.make(
            title: compact ? "" : dismissTitle, symbol: review ? "checkmark" : "xmark",
            color: Theme.textMuted, symbolPointSize: 11.5, target: self, action: #selector(dismissTurn(_:)), enabled: ready
        )
        let memo = HoverActionButton.make(
            title: compact ? "" : "备忘", symbol: pending ? "hourglass" : "square.and.pencil",
            color: Theme.textMuted, symbolPointSize: 10.5,
            target: self, action: #selector(editMemo(_:)), enabled: ready
        )
        for (button, name) in [(memo, memoTitle), (dismiss, dismissTitle)] {
            button.task = task
            if compact {
                button.layer?.cornerRadius = 12
                button.frame.size = NSSize(width: 24, height: 24)
            }
            button.toolTip = ready ? name : (pending ? "正在保存" : "等待本轮同步完成")
            button.setAccessibilityLabel(name)
        }
        dismiss.setAccessibilityHelp("只从看板移出本轮，下一轮仍会显示")
        let gap: CGFloat = compact ? 8 : 10
        let iconY = y + (open.frame.height - memo.frame.height) / 2
        place(dismiss, x: width - (compact ? pad : 0) - dismiss.frame.width, y: iconY, in: card)
        place(memo, x: dismiss.frame.minX - gap - memo.frame.width, y: iconY, in: card)
        place(open, x: compact ? memo.frame.minX - gap - open.frame.width : pad, y: y, in: card)
        return open
    }

    // MARK: - 界面元件

    private func box(width: CGFloat, height: CGFloat, fill: NSColor, radius: CGFloat = 0) -> NSView {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.style(fill: fill, radius: radius)
        return view
    }

    private func logo(size: CGFloat) -> LogoView {
        let view = LogoView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.accentColor = syncIssue == nil ? sections.accent : Theme.signalRed
        view.wantsLayer = true
        return view
    }

    private func icon(_ name: String, color: NSColor, size: CGFloat) -> BoardSymbolView {
        let view = BoardSymbolView(frame: NSRect(x: 0, y: 0, width: ceil(size + 3), height: ceil(size + 3)))
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(.init(paletteColors: [color]))
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        view.contentTintColor = color
        return view
    }

    private func place(_ child: NSView, x: CGFloat, y: CGFloat, in parent: NSView) {
        child.frame.origin = NSPoint(x: x, y: y)
        parent.addSubview(child)
    }

    // offset 为相对可见中心的光学校正量，正值始终向下，兼容两种 AppKit 坐标系。
    private func centerVertically(
        _ child: NSView, x: CGFloat, in height: CGFloat, parent: NSView, offset: CGFloat = 0
    ) {
        let y = floor((height - child.frame.height) / 2) + (parent.isFlipped ? offset : -offset)
        place(child, x: x, y: y, in: parent)
    }

    private func fittedLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.refusesFirstResponder = true
        label.sizeToFit()
        return label
    }

    private func wrappingLabel(
        _ text: String, width: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
        color: NSColor = Theme.textPrimary, lines: Int
    ) -> NSTextField {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
        label.isSelectable = false
        label.refusesFirstResponder = true
        label.maximumNumberOfLines = lines
        label.cell?.truncatesLastVisibleLine = true
        label.preferredMaxLayoutWidth = width
        label.toolTip = text
        let measured = label.sizeThatFits(NSSize(width: width, height: 100))
        label.frame = NSRect(x: 0, y: 0, width: width, height: ceil(measured.height))
        return label
    }

    private func numberLabel(_ text: String, size: CGFloat, color: NSColor) -> NSTextField {
        let label = fittedLabel(text, size: size, weight: .semibold, color: color)
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let rounded = font.fontDescriptor.withDesign(.rounded)
        label.font = rounded.flatMap { NSFont(descriptor: $0, size: size) } ?? font
        label.sizeToFit()
        return label
    }

    private func toolGlyph(_ tool: String) -> ToolGlyphView {
        let appearance = StatusInfo.toolStyle(tool)
        let glyph = ToolGlyphView(frame: NSRect(x: 0, y: 0, width: 15, height: 15))
        glyph.tool = tool
        glyph.glyphColor = appearance.fg
        glyph.toolTip = appearance.name
        glyph.setAccessibilityElement(true)
        glyph.setAccessibilityRole(.image)
        glyph.setAccessibilityLabel(appearance.name)
        return glyph
    }

    private func riskTag(_ level: String) -> NSView {
        let high = level == "L3"
        let label = numberLabel(level, size: 10, color: high ? Theme.coral : Theme.textMuted)
        let tag = box(width: 6 + label.frame.width, height: 15,
                      fill: high ? Theme.coral.withAlphaComponent(0.12) : Theme.control, radius: 7.5)
        centerVertically(label, x: 3, in: 15, parent: tag)
        return tag
    }

    private func scrollTo(_ position: CGFloat) {
        guard let scroll = currentScrollView, let document = scroll.documentView else { return }
        let end = max(0, document.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, position), end)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func pulse() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = pulseTargetView?.layer else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1.0
        animation.toValue = 0.35
        animation.duration = 0.42
        animation.autoreverses = true
        animation.repeatCount = 2
        layer.add(animation, forKey: "gentlePulse")
    }

    // MARK: - 操作和备忘编辑

    @objc private func collapseView() {
        finishMemoEditing()
        isExpanded = false
        render()
    }

    @objc private func jumpToSection(_ sender: NSButton) {
        guard let section = BoardSection(rawValue: sender.tag), let offset = sectionOffsets[section] else { return }
        scrollTo(offset)
    }

    @objc private func openTask(_ sender: HoverActionButton) {
        guard !snapshotMode, let task = sender.task else { return }
        let workspace = NSWorkspace.shared
        let opened: Bool
        if task.tool.lowercased() == "codex" {
            if let id = UUID(uuidString: task.conversationId),
               let url = URL(string: "codex://threads/\(id.uuidString.lowercased())") {
                opened = workspace.open(url)
            } else {
                opened = false
            }
        } else {
            let bundleId = "com.google.antigravity"
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first {
                opened = app.activate()
            } else {
                let url = workspace.urlForApplication(withBundleIdentifier: bundleId)
                    ?? URL(fileURLWithPath: "/Applications/Antigravity.app")
                opened = workspace.open(url)
            }
        }
        if opened {
            actionFailure = nil
            collapseView()
        } else {
            actionFailure = task.tool.lowercased() == "codex" ? "无法打开这条 Codex 会话。" : "无法切到 AGY。"
            refreshView()
        }
    }

    @objc private func editMemo(_ button: HoverActionButton) {
        guard let task = button.task, editingTask?.id != task.id else { return }
        finishMemoEditing()
        editingTask = task
        render()
        guard let field = memoField else {
            finishMemoEditing()
            return
        }
        field.scrollToVisible(field.bounds.insetBy(dx: -8, dy: -8))
        panel.allowKeyFocus = true
        panel.makeKey()
        panel.makeFirstResponder(field)
    }

    @objc private func dismissTurn(_ button: HoverActionButton) {
        guard let task = button.task else { return }
        requestAction(.dismiss, task: task)
    }

    private func finishMemoEditing() {
        guard editingTask != nil else { return }
        editingTask = nil
        memoField?.delegate = nil
        memoField = nil
        panel.makeFirstResponder(nil)
        panel.resignKey()
        panel.allowKeyFocus = false
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === memoField, let task = editingTask else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            finishMemoEditing()
            requestAction(.memo, task: task, text: text)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            finishMemoEditing()
            render()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === memoField else { return }
        // 延后重绘，让同一次鼠标事件的按钮操作能够完成。
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self, let field, field === memoField else { return }
            finishMemoEditing()
            render()
        }
    }

    @objc private func manualSync() {
        actionFailure = nil
        refreshView()
        runSync()
    }

    @objc private func toggleVisible() {
        if panel.isVisible {
            finishMemoEditing()
            render()
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    @objc private func resetPosition() {
        recordAnchor(defaultAnchor())
        refreshView()
    }

    @objc private func toggleLaunchAtLogin() {
        let url = launchAgentURL
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            } else {
                guard let executable = Bundle.main.executableURL?.path else { throw CocoaError(.fileNoSuchFile) }
                let values: [String: Any] = [
                    "Label": "io.github.puqinsi.aiboard", "ProgramArguments": [executable],
                    "RunAtLoad": true, "KeepAlive": false,
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
        } catch {
            actionFailure = "未能更新登录启动设置。"
            refreshView()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 隔离快照

    func takeSnapshots(in directory: URL, cycleDisplays: Bool) throws {
        state = try bridge.load()
        hasSnapshot = true
        sections = BoardSections(state)
        setupPanel()
        for (appearance, suffix) in [(NSAppearance.Name.darkAqua, ""), (.aqua, "-light")] {
            panel.appearance = NSAppearance(named: appearance)
            for expanded in [false, true] {
                isExpanded = expanded
                render()
                let name = (expanded ? "expanded" : "collapsed") + suffix + ".png"
                try writeSnapshot(to: directory.appendingPathComponent(name))
            }
            // 保留展开后的同一窗口和按钮，跨屏时不重新 render，以覆盖真实的倍率切换回调。
            if cycleDisplays, let low = NSScreen.screens.first(where: { $0.backingScaleFactor == 1 }),
                let high = NSScreen.screens.first(where: { $0.backingScaleFactor == 2 }) {
                let origin = panel.frame.origin
                defer { panel.setFrameOrigin(origin) }
                for (index, screen) in [low, high, low, high].enumerated() {
                    let center = screen.visibleFrame
                    panel.setFrameOrigin(NSPoint(x: floor(center.midX - panel.frame.width / 2),
                                                 y: floor(center.midY - panel.frame.height / 2)))
                    guard panel.screen == screen, panel.backingScaleFactor == screen.backingScaleFactor else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    let name = "move-\(index)-\(Int(panel.backingScaleFactor))x" + suffix + ".png"
                    try writeSnapshot(to: directory.appendingPathComponent(name))
                    print("快照", name)
                }
            }
        }
    }

    private func writeSnapshot(to url: URL) throws {
        visualEffect.layoutSubtreeIfNeeded()
        let bounds = visualEffect.bounds
        guard let rep = visualEffect.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        visualEffect.cacheDisplay(in: bounds, to: rep)
        // 快照保留真实透明度，避免不透明画布掩盖边角问题。
        guard let encoded = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // AppKit 可能写入显示屏 ICC、EXIF 等信息。保留原始像素，避免颜色转换影响边缘。
        var png = Data(encoded.prefix(8))
        var offset = 8
        while offset + 12 <= encoded.count {
            let length = encoded[offset..<(offset + 4)].reduce(0) { $0 * 256 + Int($1) }
            let end = offset + length + 12
            guard end <= encoded.count else { throw CocoaError(.fileWriteUnknown) }
            let type = String(decoding: encoded[(offset + 4)..<(offset + 8)], as: UTF8.self)
            switch type {
            case "cICP":
                // 只接受固定的 Display P3 标记，不携带显示器校准数据或标识。
                if encoded[(offset + 8)..<(end - 4)].elementsEqual([12, 13, 0, 1]) {
                    png.append(encoded[offset..<end])
                }
            case "IHDR", "IDAT", "IEND":
                png.append(encoded[offset..<end])
            default:
                // 遇到调色板等其他必需块时拒绝导出，避免静默丢失像素信息。
                guard encoded[offset + 4] & 0x20 != 0 else { throw CocoaError(.fileWriteUnknown) }
            }
            offset = end
        }
        guard offset == encoded.count, png.suffix(8).starts(with: "IEND".utf8) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: url, options: .atomic)
    }
}

// MARK: - 入口

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let args = CommandLine.arguments
    if let index = args.firstIndex(of: "--snapshot") {
        app.setActivationPolicy(.prohibited)
        guard args.indices.contains(index + 1), !args[index + 1].hasPrefix("--") else {
            fputs("用法：AIBoard --snapshot <fixture-dir>\n", stderr)
            exit(2)
        }
        let directory = URL(fileURLWithPath: args[index + 1], isDirectory: true).resolvingSymlinksInPath()
        let live = BoardBridge.defaultDirectory.resolvingSymlinksInPath().path
        guard directory.path != live, !directory.path.hasPrefix(live + "/") else {
            fputs("快照目录必须与已安装看板目录隔离。\n", stderr)
            exit(2)
        }
        do {
            let controller = BoardAppController(directory: directory, snapshotMode: true)
            try controller.takeSnapshots(in: directory, cycleDisplays: args.contains("--cycle-displays"))
        } catch {
            fputs("无法生成快照：\(error.localizedDescription)\n", stderr)
            exit(2)
        }
    } else {
        signal(SIGPIPE, SIG_IGN)
        app.setActivationPolicy(.accessory)
        let controller = BoardAppController(directory: BoardBridge.liveDirectory)
        app.delegate = controller
        app.run()
    }
}
