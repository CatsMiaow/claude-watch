// The building blocks of the panel: colors, text, click targets and the small drawn views.
import AppKit

func themed(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
    NSColor(name: nil) { appearance in
        let (r, g, b) = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
}

extension Phase {
    /// The colors of the Claude Code CLI themes (light, dark).
    var color: NSColor {
        switch self {
        case .busy: themed((215, 119, 87), (215, 119, 87))
        case .waiting: themed((150, 108, 30), (255, 193, 7))
        case .idle: themed((44, 122, 57), (78, 186, 101))
        case .failed: themed((171, 43, 63), (255, 107, 128))
        case .stopped: .secondaryLabelColor
        }
    }
}
let spinFrames = ["·", "✢", "✳", "✶", "✻", "✽", "✻", "✶", "✳", "✢"]

/// The panel follows the Claude Code CLI theme ("theme" in ~/.claude/settings.json), not macOS; unknown values follow macOS.
func cliAppearance() -> NSAppearance? {
    guard let data = FileManager.default.contents(atPath: NSHomeDirectory() + "/.claude/settings.json"),
          let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let theme = settings["theme"] as? String else { return nil }
    if theme.hasPrefix("light") { return NSAppearance(named: .aqua) }
    if theme.hasPrefix("dark") { return NSAppearance(named: .darkAqua) }
    return nil
}

/// Tail-truncates with our own "…": AppKit takes the ellipsis from the Korean fallback font, which draws it mid-height.
func truncated(_ s: String, font: NSFont, width: CGFloat) -> String {
    func w(_ t: String) -> CGFloat { (t as NSString).size(withAttributes: [.font: font]).width }
    guard w(s) > width else { return s }
    var chars = Array(s)
    while !chars.isEmpty && w(String(chars) + "…") > width { chars.removeLast() }
    return String(chars).trimmingCharacters(in: .whitespaces) + "…"
}

func label(_ s: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, color: NSColor = .labelColor,
           mono: Bool = false, maxWidth: CGFloat? = nil) -> NSTextField {
    let f = NSTextField(labelWithString: s)
    f.font = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    f.textColor = color
    f.lineBreakMode = .byTruncatingTail
    if let maxWidth {
        f.stringValue = truncated(s, font: f.font!, width: maxWidth - 6)  // 6: the field's own text inset
        if f.stringValue != s { f.toolTip = s }
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth).isActive = true
    }
    return f
}

func symbol(_ name: String, color: NSColor, size: CGFloat) -> NSImageView {
    let v = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .regular)) ?? NSImage())
    v.contentTintColor = color
    return v
}

func hstack(_ views: [NSView], spacing: CGFloat = 4) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .horizontal
    s.alignment = .centerY
    s.spacing = spacing
    return s
}

/// The panel's content view. `fills` paints the window background, which a snapshot has no window to provide.
final class Backdrop: NSView {
    var fills = false
    override func draw(_ r: NSRect) {
        guard fills else { return }
        NSColor.windowBackgroundColor.setFill()
        r.fill()
    }
}

/// The hovered row survives a rebuild of the list, so a name under the cursor stays highlighted.
var hoveredKey: String?

/// Wraps a cell so one click anywhere on it runs `action`, even while the panel is not the key window.
/// Hovering tints `label` with the accent color.
final class ClickTarget: NSView {
    let action: () -> Void
    let key: String
    let label: NSTextField
    let normal: NSColor
    init(_ content: NSView, label: NSTextField, key: String, tip: String, action: @escaping () -> Void) {
        self.action = action
        self.key = key
        self.label = label
        normal = label.textColor ?? .labelColor
        super.init(frame: .zero)
        toolTip = tip
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        // activeAlways, because the app never becomes the active one
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        if hoveredKey == key {
            options.insert(.assumeInside)  // so leaving after a rebuild still sends mouseExited
            label.textColor = .controlAccentColor
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self))
    }
    override func mouseEntered(with event: NSEvent) {
        hoveredKey = key
        label.textColor = .controlAccentColor
    }
    override func mouseExited(with event: NSEvent) {
        if hoveredKey == key { hoveredKey = nil }
        label.textColor = normal
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The label inside must not take the click.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }  // the panel moves by its background; a name click is not a drag
    override func mouseDown(with event: NSEvent) { action() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// VS Code focuses the window that already has this folder open instead of opening a second one.
func openInVSCode(_ path: String) {
    if run("/usr/bin/open", ["-a", "Visual Studio Code", path]) == nil { NSSound.beep() }
}

func openTip(_ path: String, remote: Bool) -> String {
    String(localized: "Open in VS Code: \(path)") + (remote ? "\n" + String(localized: "Remote Control is on") : "")
}

/// A session name copies itself on click: it is the address another session's SendMessage takes.
/// The name turns green for a second to confirm, then back to the hover or normal color.
func copyTarget(_ content: NSView, label name: NSTextField, text: String, key: String) -> NSView {
    guard !text.isEmpty else { return content }
    let key = "copy|" + key, normal = name.textColor ?? .labelColor
    return ClickTarget(content, label: name, key: key, tip: String(localized: "Copy name: \(text)")) { [weak name] in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        name?.textColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            name?.textColor = hoveredKey == key ? .controlAccentColor : normal
        }
    }
}

/// Text with a rounded background, used for the "bg" tag.
final class Chip: NSTextField {
    override var intrinsicContentSize: NSSize {
        let text = super.intrinsicContentSize
        return NSSize(width: text.width + 10, height: text.height + 2)
    }
    override func draw(_ r: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        super.draw(r)
    }
}

/// Rounded tree line joining a line to the group's first line. `below` is for the session name under that line, which the tree line only passes.
final class LinkView: NSView {
    let last, below: Bool
    init(_ link: Link, below: Bool = false) { last = link == .elbow; self.below = below; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 16, height: rowHeight) }
    override func draw(_ r: NSRect) {
        // the stub meets the lowercase body of the name, which sits ~1.5pt below the line box centre
        let x: CGFloat = 6.5, mid = (bounds.height / 2).rounded() - 1, radius: CGFloat = 5
        let p = NSBezierPath()
        p.lineWidth = 1.2
        p.lineCapStyle = .butt  // each line draws its own piece; round ends overlapped at row edges into bright dots
        if below && last { return }
        p.move(to: NSPoint(x: x, y: bounds.height))
        p.line(to: NSPoint(x: x, y: mid + radius))
        if !below {
            p.curve(to: NSPoint(x: x + radius, y: mid), controlPoint1: NSPoint(x: x, y: mid), controlPoint2: NSPoint(x: x, y: mid))
            p.line(to: NSPoint(x: x + 9, y: mid))
        }
        if !last { p.move(to: NSPoint(x: x, y: mid + radius)); p.line(to: NSPoint(x: x, y: 0)) }
        NSColor.tertiaryLabelColor.setStroke()
        p.stroke()
    }
}

/// Fixed-size glyph, so spinning only redraws it instead of re-laying out the grid.
final class Glyph: NSView {
    var text: String { didSet { needsDisplay = true } }
    let color: NSColor
    init(_ text: String, color: NSColor) { self.text = text; self.color = color; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 16, height: 16) }
    override func draw(_ r: NSRect) {
        let font = NSFont.systemFont(ofSize: 13, weight: .bold)
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let size = s.size()
        s.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}

/// Yellow from 70%, red from 90%.
func usageColor(_ percent: Int) -> NSColor { (percent >= 90 ? Phase.failed : percent >= 70 ? .waiting : .idle).color }

func usageTip(_ usage: Usage, now: Date) -> String {
    // the language of the panel, which can differ from the system's
    let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    let left = DateComponentsFormatter()
    left.calendar?.locale = locale
    left.unitsStyle = .full
    // two units by hand, because maximumUnitCount rounds up
    left.allowedUnits = usage.resetsAt.timeIntervalSince(now) < 86400 ? [.hour, .minute] : [.day, .hour]
    let at = DateFormatter()
    at.locale = locale
    at.setLocalizedDateFormatFromTemplate("EEEEMMMMdHHmm")
    let reset = at.string(from: usage.resetsAt)
    let timeLeft = left.string(from: now, to: usage.resetsAt) ?? ""
    at.dateFormat = "HH:mm:ss"
    let readAt = at.string(from: usage.readAt)
    return String(localized: "Weekly usage \(usage.percent)%, resets in \(timeLeft) (\(reset))") + "\n"
        + String(localized: "The tick on the bar is how far the week has gone. Read at \(readAt)")
}

/// The weekly limit as a bar, with a tick at how much of the week has passed: a fill beyond the tick runs out early.
final class UsageBar: NSView {
    var usage: Usage? { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: 44, height: 12) }
    override func draw(_ r: NSRect) {
        guard let usage else { return }
        let track = NSRect(x: 0, y: bounds.midY - 2.5, width: bounds.width, height: 5)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).addClip()
        NSColor.tertiaryLabelColor.setFill()
        track.fill()
        usageColor(usage.percent).setFill()
        NSRect(x: 0, y: track.minY, width: track.width * CGFloat(usage.percent) / 100, height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.labelColor.setFill()
        let tick = ((track.width - 1.5) * usage.elapsed(at: Date()) * 2).rounded() / 2  // on a half point, so it stays sharp
        NSRect(x: tick, y: bounds.midY - 5, width: 1.5, height: 10).fill()
    }
}
