import AppKit

/// One line beside Sooty that takes one click.
struct SootyNote {
    var symbol: String
    var text: String
    /// How long it stays when it's left alone.
    var stays: TimeInterval
    /// What a click does, and what the note says next, if anything. A note without one only says something.
    var click: (@MainActor () -> SootyNote?)?
    /// Called when nobody clicked it for as long as it stays.
    var ranOut: @MainActor () -> Void = {}

    /// Between Sooty's edge and the note.
    static let gap: CGFloat = 8

    /// Where the note goes: right of Sooty and level with it, left when there's no room there, above or below when
    /// neither side has it, and always inside `visible`.
    static func frame(_ size: NSSize, beside circle: NSRect, in visible: NSRect) -> NSRect {
        var o = NSPoint(x: circle.maxX + gap, y: circle.midY - size.height / 2)
        if o.x + size.width > visible.maxX {
            o.x = circle.minX - gap - size.width
            if o.x < visible.minX {
                o = NSPoint(x: circle.midX - size.width / 2, y: circle.maxY + gap)
                if o.y + size.height > visible.maxY { o.y = circle.minY - gap - size.height }
            }
        }
        o.x = min(max(o.x, visible.minX), visible.maxX - size.width)
        o.y = min(max(o.y, visible.minY), visible.maxY - size.height)
        return NSRect(origin: o, size: size)
    }
}

/// The offer that follows a screenshot, while it waits for the reading and for Sooty.
struct SootyOffer {
    /// Nothing is offered later than this after the shot, or after the reading when that took longer.
    static let within: TimeInterval = 3
    /// How long the reading may take. In a new version of Glint macOS first gets its reader ready, which can take most
    /// of a minute.
    static let patience: TimeInterval = 90
    /// A picture is mostly words with this many words, and its lines covering this share of it.
    static let words = 10, share: CGFloat = 0.1

    private var ticket = 0
    private var waiting: (since: TimeInterval, text: String?, read: TimeInterval)?
    var isWaiting: Bool { waiting != nil }

    /// A screenshot was taken, and the one before is forgotten. The reading is handed in with what this gives back.
    mutating func shot(at now: TimeInterval) -> Int {
        ticket += 1
        waiting = (now, nil, now)
        return ticket
    }

    /// The text to offer, or nil when there's nothing to offer for that picture.
    mutating func read(_ ticket: Int, text: String?, at now: TimeInterval) {
        guard ticket == self.ticket, waiting != nil else { return }
        if let text { waiting?.text = text; waiting?.read = now } else { waiting = nil }
    }

    /// The text, once, when it has been read and Sooty is `ready` to say so.
    mutating func take(at now: TimeInterval, ready: Bool) -> String? {
        guard let w = waiting else { return nil }
        if w.text == nil ? now - w.since > Self.patience : now - w.read > Self.within { waiting = nil; return nil }
        guard ready, let text = w.text else { return nil }
        waiting = nil
        return text
    }

    mutating func drop() { waiting = nil }

    /// A sliver under 40 points tall isn't read at all.
    static func tallEnough(pixels: Int, scale: CGFloat) -> Bool { CGFloat(pixels) / scale >= 40 }

    static func mostlyWords(_ lines: [OCR.Line]) -> Bool {
        lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count } >= words
            && lines.reduce(0) { $0 + $1.box.width * $1.box.height } >= share
    }
}

/// Draws the note: a symbol and a few words on a rounded card, with room around it for the shadow.
@MainActor
final class SootyNoteView: NSView {
    static let pad: CGFloat = 12
    var note: SootyNote
    var onClick: () -> Void = {}
    /// The card itself.
    let pill: NSSize

    private static let font: NSFont = {
        let plain = NSFont.systemFont(ofSize: 13, weight: .semibold)
        return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? plain
    }()
    private static let icon: CGFloat = 15, left: CGFloat = 10, between: CGFloat = 7, right: CGFloat = 14, height: CGFloat = 32

    init(_ note: SootyNote) {
        self.note = note
        let words = (note.text as NSString).size(withAttributes: [.font: Self.font]).width.rounded(.up)
        pill = NSSize(width: Self.left + Self.icon + Self.between + words + Self.right, height: Self.height)
        super.init(frame: NSRect(x: 0, y: 0, width: pill.width + Self.pad * 2, height: pill.height + Self.pad * 2))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(note.text)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var card: NSRect { bounds.insetBy(dx: Self.pad, dy: Self.pad) }

    override func draw(_ dirty: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        let back = dark ? color(0x352d27) : .white, ink = dark ? color(0xf5eee4) : color(0x2b2420)
        let card = card, shape = NSBezierPath(roundedRect: card, xRadius: 15, yRadius: 15)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: dark ? 0.5 : 0.22)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        back.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        let line = NSBezierPath(roundedRect: card.insetBy(dx: -0.5, dy: -0.5), xRadius: 15.5, yRadius: 15.5)
        (dark ? NSColor(white: 1, alpha: 0.24) : NSColor(white: 0, alpha: 0.12)).setStroke()
        line.stroke()
        let look = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [ink]))
        if let symbol = NSImage(systemSymbolName: note.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look) {
            let k = min(1, Self.icon / max(symbol.size.width, symbol.size.height))
            let size = NSSize(width: symbol.size.width * k, height: symbol.size.height * k)
            symbol.draw(in: NSRect(x: card.minX + Self.left + (Self.icon - size.width) / 2, y: card.midY - size.height / 2,
                                   width: size.width, height: size.height))
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: ink]
        let tall = (note.text as NSString).size(withAttributes: attributes).height
        (note.text as NSString).draw(at: NSPoint(x: card.minX + Self.left + Self.icon + Self.between, y: card.midY - tall / 2),
                                     withAttributes: attributes)
    }

    // MARK: The click

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        card.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if card.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: card, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self))
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(card, cursor: .pointingHand) }
}

/// The note's own window. Like Sooty's, it never takes the keyboard and never brings Glint to the front.
final class SootyNotePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    convenience init(_ view: SootyNoteView) {
        self.init(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = view
    }
}

/// Takes a hint: with this many offers in a row left alone, Sooty offers nothing more until tomorrow, and says
/// nothing about it. Saved with the button's settings, so a restart doesn't forget.
@MainActor
enum SootyHint {
    static let enough = 2
    private static let count = "sooty.ignored", day = "sooty.quietOn"

    /// An offer stayed as long as it does and nobody took it.
    static func leftAlone(at now: Date) {
        guard !quiet(at: now) else { return }
        let left = GrokBotSettings.d.integer(forKey: count) + 1
        GrokBotSettings.d.set(left, forKey: count)
        if left >= enough { GrokBotSettings.d.set(now, forKey: day) }
    }

    /// One was taken, so the count starts over.
    static func taken() {
        GrokBotSettings.d.removeObject(forKey: count)
        GrokBotSettings.d.removeObject(forKey: day)
    }

    /// Only on the day it went quiet. Any other day, later or with the clock set back, starts from zero.
    static func quiet(at now: Date) -> Bool {
        guard let since = GrokBotSettings.d.object(forKey: day) as? Date else { return false }
        if Calendar.current.isDate(since, inSameDayAs: now) { return true }
        taken()
        return false
    }
}
