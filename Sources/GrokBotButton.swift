import AppKit
import Carbon.HIToolbox
import QuartzCore

/// Floating Grok Bot button. While the feature is on, a white circle stays near the pointer
/// and glides to a new spot after a short pause. One click posts Grok Bot's Point and Chat
/// shortcut (⌥Space by default) without taking focus from the app in front.
@MainActor
enum GrokBotSettings {
    private static let d = UserDefaults.standard

    static let defaultEnabled = true
    static let defaultDelay = 0.5

    /// On by default. Turning it off in Settings or the menu bar stays off across launches.
    static var enabled: Bool {
        get { d.object(forKey: "grok.enabled") as? Bool ?? defaultEnabled }
        set { d.set(newValue, forKey: "grok.enabled"); GrokBotButton.apply() }
    }

    static let delayChoices: [(Double, String)] = [(0.3, "0.3 s"), (0.5, "0.5 s"), (1.0, "1.0 s"), (1.5, "1.5 s")]

    static var delay: Double {
        get {
            let v = d.object(forKey: "grok.delay") as? Double ?? defaultDelay
            return delayChoices.contains(where: { $0.0 == v }) ? v : defaultDelay
        }
        set { d.set(newValue, forKey: "grok.delay") }
    }

    static let defaultShortcut = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), key: "Space")

    static var shortcut: Shortcut {
        get {
            if let data = d.data(forKey: "grok.shortcut"),
               let s = try? JSONDecoder().decode(Shortcut.self, from: data) { return s }
            return defaultShortcut
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { d.set(data, forKey: "grok.shortcut") }
        }
    }

    /// Space has no printable label in `Shortcut(event:)`, so the recorder maps it here.
    static func shortcut(from event: NSEvent) -> Shortcut? {
        if event.keyCode == UInt16(kVK_Space) {
            let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var m: UInt32 = 0
            if f.contains(.control) { m |= UInt32(controlKey) }
            if f.contains(.option) { m |= UInt32(optionKey) }
            if f.contains(.shift) { m |= UInt32(shiftKey) }
            if f.contains(.command) { m |= UInt32(cmdKey) }
            guard m != 0 else { return nil }
            return Shortcut(keyCode: UInt32(kVK_Space), modifiers: m, key: "Space")
        }
        return Shortcut(event: event)
    }

    /// Device-dependent left-modifier bits. Carbon `RegisterEventHotKey` on macOS 15+ ignores
    /// synthetic chords that only set the standard masks.
    static let deviceControl: UInt64 = 0x01  // NX_DEVICELCTLKEYMASK
    static let deviceShift: UInt64 = 0x02    // NX_DEVICELSHIFTKEYMASK
    static let deviceCommand: UInt64 = 0x08  // NX_DEVICELCMDKEYMASK
    static let deviceOption: UInt64 = 0x20   // NX_DEVICELALTKEYMASK

    static func cgFlags(_ modifiers: UInt32) -> CGEventFlags {
        var f: CGEventFlags = []
        if modifiers & UInt32(controlKey) != 0 {
            f.insert(.maskControl)
            f.insert(CGEventFlags(rawValue: deviceControl))
        }
        if modifiers & UInt32(optionKey) != 0 {
            f.insert(.maskAlternate)
            f.insert(CGEventFlags(rawValue: deviceOption))
        }
        if modifiers & UInt32(shiftKey) != 0 {
            f.insert(.maskShift)
            f.insert(CGEventFlags(rawValue: deviceShift))
        }
        if modifiers & UInt32(cmdKey) != 0 {
            f.insert(.maskCommand)
            f.insert(CGEventFlags(rawValue: deviceCommand))
        }
        return f
    }
}

/// Follow state. Kept separate from the panel so `--grok-button-selftest` can step it.
struct GrokBotMachine: Equatable {
    enum Phase: String { case hidden, shown, waiting, suppressed, busy }

    var phase: Phase = .hidden
    var hovering = false

    /// Visible while shown or waiting: pointer moves leave the button where it is.
    var staysVisible: Bool { phase == .shown || phase == .waiting }

    mutating func enable() {
        hovering = false
        phase = .shown
    }

    mutating func moved(onButton: Bool, towardButton: Bool) {
        hovering = onButton
        if phase == .suppressed {
            hovering = false
            phase = .waiting
            return
        }
        if phase == .busy || phase == .hidden { return }
        if phase == .shown && (onButton || towardButton) { return }
        hovering = onButton
        phase = .waiting
    }

    /// Glint capture, recording, popup, editor, picker, or onboarding.
    mutating func busy() {
        hovering = false
        if phase != .suppressed { phase = .busy }
    }

    mutating func releaseBusy() {
        if phase == .busy { phase = .waiting }
    }

    mutating func idleReady() {
        if phase == .waiting { phase = .shown }
    }

    mutating func click() {
        hovering = false
        phase = .suppressed
    }

    mutating func reappear() {
        if phase == .suppressed { phase = .waiting }
    }

    mutating func disable() {
        hovering = false
        phase = .hidden
    }
}

@MainActor
enum GrokBotButton {
    static let size: CGFloat = 57
    static let pad: CGFloat = 16
    static let panelSize: CGFloat = 89
    static let offset: CGFloat = 30
    static let halo: CGFloat = 12
    static let glideDuration: TimeInterval = 0.18
    static let reappearAfter: TimeInterval = 0.8

    private static var panel: GrokBotPanel?
    private static var machine = GrokBotMachine()
    private static var monitors: [Any] = []
    private static var tick: Timer?
    private static var idleWork: DispatchWorkItem?
    private static var reappearWork: DispatchWorkItem?
    private static var lastMouse = NSEvent.mouseLocation
    private static var lastMove = Date.distantPast
    private static var showDistance: CGFloat = 0
    private static var glintHolding = false
    /// True from mouseDown on the button until mouseUp, so a click is never treated as busy.
    static var isClickingButton = false

    static var isVisible: Bool { panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0.05 }

    static func restore() { apply() }

    static func apply() {
        if GrokBotSettings.enabled { start() } else { stop() }
    }

    static func start() {
        ensurePanel()
        if monitors.isEmpty { installMonitors() }
        if tick == nil {
            tick = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated { pulse() }
            }
        }
        lastMouse = NSEvent.mouseLocation
        lastMove = Date()
        if glintBusy {
            machine.busy()
            hide(animated: false)
        } else {
            machine.enable()
            reveal(at: lastMouse, fade: true)
        }
    }

    static func stop() {
        idleWork?.cancel(); idleWork = nil
        reappearWork?.cancel(); reappearWork = nil
        tick?.invalidate(); tick = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        machine.disable()
        hide(animated: false)
        panel?.orderOut(nil)
    }

    /// Places the visible 57 pt circle ~30 pt below-right of the cursor, flipping and clamping
    /// so the circle stays inside `visible` and never covers the pointer.
    static func circleFrame(cursor: NSPoint, visible: NSRect, size: CGFloat = 57, offset: CGFloat = 30) -> NSRect {
        let candidates = [
            NSPoint(x: cursor.x + offset, y: cursor.y - offset - size),             // below-right
            NSPoint(x: cursor.x - offset - size, y: cursor.y - offset - size),      // below-left
            NSPoint(x: cursor.x + offset, y: cursor.y + offset),                    // above-right
            NSPoint(x: cursor.x - offset - size, y: cursor.y + offset),             // above-left
        ]
        func rect(_ o: NSPoint) -> NSRect { NSRect(origin: o, size: NSSize(width: size, height: size)) }
        func fits(_ o: NSPoint) -> Bool {
            let r = rect(o)
            return visible.contains(r) && !r.insetBy(dx: -3, dy: -3).contains(cursor)
        }
        if let o = candidates.first(where: fits) { return rect(o) }
        var o = candidates[0]
        o.x = min(max(o.x, visible.minX), visible.maxX - size)
        o.y = min(max(o.y, visible.minY), visible.maxY - size)
        var r = rect(o)
        if r.insetBy(dx: -4, dy: -4).contains(cursor) {
            if cursor.x - visible.minX >= size + offset {
                o.x = cursor.x - offset - size
            } else if visible.maxY - cursor.y >= size + offset {
                o.y = cursor.y + offset
            } else if visible.maxX - cursor.x >= size + offset {
                o.x = cursor.x + offset
            } else {
                o.y = cursor.y - offset - size
            }
            o.x = min(max(o.x, visible.minX), visible.maxX - size)
            o.y = min(max(o.y, visible.minY), visible.maxY - size)
            r = rect(o)
        }
        return r
    }

    /// 89×89 panel centered on the visible circle, with 16 pt of transparent padding for
    /// hover scale and the custom drop shadow.
    static func panelFrame(for circle: NSRect, pad: CGFloat = 16) -> NSRect {
        circle.insetBy(dx: -pad, dy: -pad)
    }

    static func frame(cursor: NSPoint, visible: NSRect, size: CGFloat = 57, offset: CGFloat = 30) -> NSRect {
        panelFrame(for: circleFrame(cursor: cursor, visible: visible, size: size, offset: offset))
    }

    static func hitsCircle(_ point: NSPoint, circle: NSRect) -> Bool {
        hypot(point.x - circle.midX, point.y - circle.midY) <= circle.width / 2
    }

    /// Modifier `flagsChanged` events around the main key's down/up. Built separately so the
    /// test can check the sequence without posting it. Modifier keys must stay `flagsChanged`;
    /// Carbon hotkeys on macOS 15+ also need the device-dependent left-modifier bits.
    static func events(for shortcut: Shortcut) -> [CGEvent] {
        let src = CGEventSource(stateID: .combinedSessionState)
        var held: UInt32 = 0
        var out: [CGEvent] = []
        func flags(_ carbon: UInt32) -> CGEventFlags { GrokBotSettings.cgFlags(carbon) }
        func appendKey(key: CGKeyCode, down: Bool, modifiers: UInt32) {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { return }
            e.type = down ? .keyDown : .keyUp
            e.flags = flags(modifiers)
            out.append(e)
        }
        func appendModifier(key: CGKeyCode, modifiers: UInt32) {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true) else { return }
            e.type = .flagsChanged
            e.flags = flags(modifiers)
            out.append(e)
        }
        let mods: [(UInt32, CGKeyCode)] = [
            (UInt32(controlKey), CGKeyCode(kVK_Control)),
            (UInt32(optionKey), CGKeyCode(kVK_Option)),
            (UInt32(shiftKey), CGKeyCode(kVK_Shift)),
            (UInt32(cmdKey), CGKeyCode(kVK_Command)),
        ]
        for (bit, code) in mods where shortcut.modifiers & bit != 0 {
            held |= bit
            appendModifier(key: code, modifiers: held)
        }
        appendKey(key: CGKeyCode(shortcut.keyCode), down: true, modifiers: held)
        appendKey(key: CGKeyCode(shortcut.keyCode), down: false, modifiers: held)
        for (bit, code) in mods.reversed() where shortcut.modifiers & bit != 0 {
            held &= ~bit
            appendModifier(key: code, modifiers: held)
        }
        return out
    }

    static func trigger() {
        Diag.log("grok: trigger() trusted=\(Access.trusted) shortcut=\(GrokBotSettings.shortcut.display)")
        machine.click()
        hide(animated: true)
        idleWork?.cancel(); idleWork = nil
        scheduleReappear()
        // Let the mouse click finish before the global shortcut fires.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            MainActor.assumeIsolated { postShortcut() }
        }
    }

    /// `--grok-button-trigger-test`: post the configured shortcut once and log every event.
    static func runTriggerTest() {
        UserDefaults.standard.set(true, forKey: "debug.log")
        Diag.log("grok: trigger-test start trusted=\(Access.trusted) shortcut=\(GrokBotSettings.shortcut.display)")
        postShortcut {
            Diag.log("grok: trigger-test done")
            NSApp.terminate(nil)
        }
    }

    private static func postShortcut(then done: (() -> Void)? = nil) {
        Diag.log("grok: Access.trusted=\(Access.trusted)")
        guard Access.ensure("Grok Bot button") else {
            Diag.log("grok: Accessibility missing, shortcut not posted")
            done?()
            return
        }
        let shortcut = GrokBotSettings.shortcut
        let sequence = events(for: shortcut)
        Diag.log("grok: posting \(shortcut.display) events=\(sequence.count) tap=cgSessionEventTap")
        post(sequence, index: 0, then: done)
    }

    /// Posts one event to the session tap, then waits ~18 ms before the next.
    private static func post(_ sequence: [CGEvent], index: Int, then done: (() -> Void)? = nil) {
        guard index < sequence.count else {
            Diag.log("grok: shortcut posted tap=cgSessionEventTap")
            done?()
            return
        }
        let e = sequence[index]
        Diag.log("grok: post type=\(e.type.rawValue) key=\(e.getIntegerValueField(.keyboardEventKeycode)) flags=\(e.flags.rawValue) tap=cgSessionEventTap")
        e.post(tap: .cgSessionEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.018) {
            MainActor.assumeIsolated { post(sequence, index: index + 1, then: done) }
        }
    }

    // MARK: Follow

    private static func pulse() {
        guard GrokBotSettings.enabled else { return }
        let mouse = NSEvent.mouseLocation
        let moved = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 1.2
        if moved {
            lastMouse = mouse
            lastMove = Date()
            handleMove(mouse)
        }
        // A click on the button holds the mouse button down; never hide or treat that as busy.
        if isClickingButton || pointerOnButton(mouse) { return }
        if glintBusy {
            if !glintHolding {
                glintHolding = true
                machine.busy()
                hide(animated: true)
                idleWork?.cancel(); idleWork = nil
            }
        } else if glintHolding {
            glintHolding = false
            machine.releaseBusy()
            scheduleIdle()
        } else if machine.phase == .waiting, Date().timeIntervalSince(lastMove) >= GrokBotSettings.delay {
            glide(at: mouse)
        }
    }

    private static func handleMove(_ mouse: NSPoint) {
        if isClickingButton || pointerOnButton(mouse) { return }
        if glintBusy {
            machine.busy()
            hide(animated: true)
            idleWork?.cancel(); idleWork = nil
            return
        }
        let onButton = pointerOnButton(mouse)
        let toward = pointerTowardButton(mouse)
        machine.moved(onButton: onButton, towardButton: toward)
        if machine.phase == .shown {
            idleWork?.cancel(); idleWork = nil
            return
        }
        if machine.phase == .waiting { scheduleIdle() }
    }

    private static func scheduleIdle() {
        idleWork?.cancel()
        let delay = GrokBotSettings.delay
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard GrokBotSettings.enabled, machine.phase == .waiting, !glintBusy else { return }
                glide(at: NSEvent.mouseLocation)
            }
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func scheduleReappear() {
        reappearWork?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard GrokBotSettings.enabled, machine.phase == .suppressed, !glintBusy else { return }
                machine.reappear()
                glide(at: NSEvent.mouseLocation)
            }
        }
        reappearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + reappearAfter, execute: work)
    }

    /// First show, or return after a hide. Places the button immediately near the cursor.
    private static func reveal(at mouse: NSPoint, fade: Bool) {
        guard GrokBotSettings.enabled, !glintBusy else { return }
        if machine.phase == .waiting { machine.idleReady() }
        if machine.phase == .hidden { machine.enable() }
        guard machine.phase == .shown || machine.phase == .waiting else { return }
        machine.idleReady()
        ensurePanel()
        guard let p = panel, let screen = screen(for: mouse) else { return }
        let circle = circleFrame(cursor: mouse, visible: screen.visibleFrame)
        let f = panelFrame(for: circle)
        showDistance = hypot(mouse.x - circle.midX, mouse.y - circle.midY)
        p.setFrame(f, display: true)
        (p.contentView as? GrokBotButtonView)?.refreshTip()
        p.orderFrontRegardless()
        if fade {
            p.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().alphaValue = 1
            }
        } else {
            p.alphaValue = 1
        }
        machine.enable()
    }

    /// After a pause, glide from the current frame to the new target beside the cursor.
    private static func glide(at mouse: NSPoint) {
        guard GrokBotSettings.enabled, !glintBusy else { return }
        machine.idleReady()
        guard machine.phase == .shown else { return }
        ensurePanel()
        guard let p = panel, let screen = screen(for: mouse) else { return }
        let circle = circleFrame(cursor: mouse, visible: screen.visibleFrame)
        let f = panelFrame(for: circle)
        showDistance = hypot(mouse.x - circle.midX, mouse.y - circle.midY)
        (p.contentView as? GrokBotButtonView)?.refreshTip()
        if !p.isVisible || p.alphaValue < 0.05 {
            reveal(at: mouse, fade: true)
            return
        }
        if p.frame.equalTo(f) { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = glideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().setFrame(f, display: true)
        }
    }

    private static func hide(animated: Bool) {
        if isClickingButton { return }
        guard let p = panel, p.isVisible else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.1
                p.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if !GrokBotButton.machine.staysVisible { p.orderOut(nil) }
                }
            })
        } else {
            p.alphaValue = 0
            p.orderOut(nil)
        }
    }

    private static func circleOnScreen() -> NSRect? {
        guard let p = panel, p.isVisible else { return nil }
        return p.frame.insetBy(dx: pad, dy: pad)
    }

    private static func pointerOnButton(_ mouse: NSPoint) -> Bool {
        guard machine.staysVisible, let circle = circleOnScreen() else { return false }
        return hitsCircle(mouse, circle: circle)
    }

    private static func pointerTowardButton(_ mouse: NSPoint) -> Bool {
        guard machine.staysVisible, let circle = circleOnScreen() else { return false }
        let d = hypot(mouse.x - circle.midX, mouse.y - circle.midY)
        return d <= showDistance + 8
    }

    static var glintBusy: Bool {
        SelectionSession.active != nil
            || ScrollSession.active != nil
            || ActionRing.isOpen
            || AppController.shared.isRecording
            || EditorWindow.isOpen
            || Onboarding.isShowing
            || NSApp.windows.contains { $0 is OverlayWindow && $0.isVisible }
    }

    private static func screen(for p: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    private static func ensurePanel() {
        if panel != nil { return }
        let p = GrokBotPanel(contentRect: NSRect(x: 0, y: 0, width: panelSize, height: panelSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: panelSize, height: panelSize))
        p.alphaValue = 0
        panel = p
    }

    private static func installMonitors() {
        let move: (NSEvent) -> Void = { _ in
            MainActor.assumeIsolated {
                lastMouse = NSEvent.mouseLocation
                lastMove = Date()
                handleMove(lastMouse)
            }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: move) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in move(e); return e }) { monitors.append(l) }
    }
}

private final class GrokBotPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class GrokBotButtonView: NSView {
    private var hovering = false
    private var pressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        hitsCircle(convert(point, from: superview)) ? self : nil
    }

    private var circleRect: NSRect {
        bounds.insetBy(dx: GrokBotButton.pad, dy: GrokBotButton.pad)
    }

    private func hitsCircle(_ p: NSPoint) -> Bool {
        GrokBotButton.hitsCircle(p, circle: circleRect)
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: circleRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    func refreshTip() {
        toolTip = "Point and Chat  \(GrokBotSettings.shortcut.display)"
    }

    override func draw(_ dirtyRect: NSRect) {
        var circle = circleRect
        if hovering {
            let grow = circle.width * 0.06
            circle = circle.insetBy(dx: -grow / 2, dy: -grow / 2)
        }
        let path = NSBezierPath(ovalIn: circle)

        // Soft drop shadow, drawn inside the padded view so it never clips.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        NSColor.black.withAlphaComponent(0.18).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let pearl = NSColor(srgbRed: 0xEE / 255, green: 0xF0 / 255, blue: 0xF4 / 255, alpha: 1)
        let shade = NSColor(srgbRed: 0xD4 / 255, green: 0xD8 / 255, blue: 0xE0 / 255, alpha: 1)
        if let gradient = NSGradient(colorsAndLocations: (.white, 0), (pearl, 0.55), (shade, 1)) {
            gradient.draw(in: path, relativeCenterPosition: NSPoint(x: -0.42, y: 0.42))
        }
        // Specular highlight near the top-left.
        let spec = NSRect(x: circle.minX + circle.width * 0.16, y: circle.minY + circle.height * 0.56,
                          width: circle.width * 0.38, height: circle.height * 0.26)
        if let shine = NSGradient(colors: [NSColor.white.withAlphaComponent(0.95), NSColor.white.withAlphaComponent(0)]) {
            shine.draw(in: NSBezierPath(ovalIn: spec), relativeCenterPosition: .zero)
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.setFill()
        let pillW: CGFloat = 6.6, pillH: CGFloat = 21.75, gap: CGFloat = 6.3
        let total = pillW * 2 + gap
        let x0 = bounds.midX - total / 2
        let y0 = bounds.midY - pillH / 2
        NSBezierPath(roundedRect: NSRect(x: x0, y: y0, width: pillW, height: pillH), xRadius: pillW / 2, yRadius: pillW / 2).fill()
        NSBezierPath(roundedRect: NSRect(x: x0 + pillW + gap, y: y0, width: pillW, height: pillH), xRadius: pillW / 2, yRadius: pillW / 2).fill()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        pressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        GrokBotButton.isClickingButton = true
        Diag.log("grok: mouseDown trusted=\(Access.trusted)")
    }

    override func mouseUp(with event: NSEvent) {
        let inside = hitsCircle(convert(event.locationInWindow, from: nil))
        pressed = false
        GrokBotButton.isClickingButton = false
        Diag.log("grok: mouseUp inside=\(inside) trusted=\(Access.trusted)")
        if inside { GrokBotButton.trigger() }
    }
}

/// `--grok-button-selftest`: defaults, keystroke synthesis (without posting), 57 pt placement,
/// persistent visibility, glide-on-idle, Glint-busy hide, and click suppress/reappear.
@MainActor
enum GrokBotSelfTest {
    static func run() {
        GrokBotButton.stop()
        let log = { (s: String) in ScrollTest.log("grok-button-selftest " + s) }
        let s = GrokBotSettings.defaultShortcut
        log("default shortcut=\(s.display) keyCode=\(s.keyCode) option=\(s.modifiers & UInt32(optionKey) != 0) shift=\(s.modifiers & UInt32(shiftKey) != 0) cmd=\(s.modifiers & UInt32(cmdKey) != 0) ctrl=\(s.modifiers & UInt32(controlKey) != 0)")
        log("defaults enabled=\(GrokBotSettings.defaultEnabled) delay=\(GrokBotSettings.defaultDelay) size=\(Int(GrokBotButton.size)) panel=\(Int(GrokBotButton.panelSize)) choices=\(GrokBotSettings.delayChoices.map { $0.1 }.joined(separator: ","))")
        let savedEnabled = UserDefaults.standard.object(forKey: "grok.enabled")
        let savedDelay = UserDefaults.standard.object(forKey: "grok.delay")
        UserDefaults.standard.removeObject(forKey: "grok.enabled")
        UserDefaults.standard.removeObject(forKey: "grok.delay")
        log("unset enabled=\(GrokBotSettings.enabled) delay=\(GrokBotSettings.delay)")
        if let savedEnabled { UserDefaults.standard.set(savedEnabled, forKey: "grok.enabled") }
        if let savedDelay { UserDefaults.standard.set(savedDelay, forKey: "grok.delay") }

        let e = GrokBotButton.events(for: s)
        let desc = e.map { "key=\($0.getIntegerValueField(.keyboardEventKeycode)) type=\($0.type.rawValue) flags=\($0.flags.rawValue) opt=\($0.flags.contains(.maskAlternate)) deviceOpt=\(($0.flags.rawValue & GrokBotSettings.deviceOption) != 0)" }
        log("events \(desc)")
        let keys = e.map { Int($0.getIntegerValueField(.keyboardEventKeycode)) }
        let optionBits = GrokBotSettings.deviceOption
        let sequenceOK = e.count == 4
            && keys == [kVK_Option, kVK_Space, kVK_Space, kVK_Option]
            && e[0].type == .flagsChanged
            && e[1].type == .keyDown
            && e[2].type == .keyUp
            && e[3].type == .flagsChanged
            && e[0].flags.contains(.maskAlternate) && (e[0].flags.rawValue & optionBits) != 0
            && e[1].flags.contains(.maskAlternate) && (e[1].flags.rawValue & optionBits) != 0
            && e[2].flags.contains(.maskAlternate) && (e[2].flags.rawValue & optionBits) != 0
            && !e[3].flags.contains(.maskAlternate) && (e[3].flags.rawValue & optionBits) == 0
        log("event sequence flagsChanged-keyDown-keyUp-flagsChanged deviceOption=0x20 ok=\(sequenceOK)")
        // Other modifiers keep their own device bits when present.
        let chord = Shortcut(keyCode: UInt32(kVK_Space),
                             modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey), key: "Space")
        let chordEvents = GrokBotButton.events(for: chord)
        let chordFlags = GrokBotSettings.cgFlags(chord.modifiers)
        let chordOK = chordEvents.count == 10
            && chordEvents.prefix(4).allSatisfy { $0.type == .flagsChanged }
            && chordEvents[4].type == .keyDown && chordEvents[5].type == .keyUp
            && chordEvents.suffix(4).allSatisfy { $0.type == .flagsChanged }
            && (chordFlags.rawValue & GrokBotSettings.deviceControl) != 0
            && (chordFlags.rawValue & GrokBotSettings.deviceShift) != 0
            && (chordFlags.rawValue & GrokBotSettings.deviceCommand) != 0
            && (chordFlags.rawValue & GrokBotSettings.deviceOption) != 0
            && chordEvents[4].flags.rawValue == chordFlags.rawValue
            && chordEvents.last?.flags.rawValue == 0
        log("chord device bits ctrl=0x1 shift=0x2 cmd=0x8 opt=0x20 ok=\(chordOK)")

        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = GrokBotButton.size
        let offset = GrokBotButton.offset
        func check(_ name: String, _ cursor: NSPoint) {
            let circle = GrokBotButton.circleFrame(cursor: cursor, visible: visible)
            let panel = GrokBotButton.panelFrame(for: circle)
            let inside = visible.contains(circle)
            let covers = circle.insetBy(dx: -1, dy: -1).contains(cursor)
            let padded = panel.width == GrokBotButton.panelSize && panel.height == GrokBotButton.panelSize
                && abs(panel.midX - circle.midX) < 0.1 && abs(panel.midY - circle.midY) < 0.1
            log("place \(name) cursor=\(Int(cursor.x)),\(Int(cursor.y)) circle=\(Int(circle.minX)),\(Int(circle.minY)) \(Int(circle.width))x\(Int(circle.height)) panel=\(Int(panel.width))x\(Int(panel.height)) inside=\(inside) coversPointer=\(covers) padded=\(padded)")
        }
        let mid = NSPoint(x: 720, y: 450)
        let midCircle = GrokBotButton.circleFrame(cursor: mid, visible: visible)
        let midPanel = GrokBotButton.panelFrame(for: midCircle)
        let expect = NSRect(x: mid.x + offset, y: mid.y - offset - size, width: size, height: size)
        log("place center preferred dx=\(Int(midCircle.minX - mid.x)) dyTop=\(Int(mid.y - midCircle.maxY)) size=\(Int(midCircle.width)) panel=\(Int(midPanel.width))x\(Int(midPanel.height)) match=\(midCircle.equalTo(expect))")
        let hitCenter = GrokBotButton.hitsCircle(NSPoint(x: midCircle.midX, y: midCircle.midY), circle: midCircle)
        let hitPad = GrokBotButton.hitsCircle(NSPoint(x: midPanel.minX + 2, y: midPanel.minY + 2), circle: midCircle)
        log("hitTest center=\(hitCenter) paddingCorner=\(hitPad)")
        check("center", mid)
        check("left", NSPoint(x: 2, y: 450))
        check("right", NSPoint(x: 1438, y: 450))
        check("bottom", NSPoint(x: 720, y: 2))
        check("top", NSPoint(x: 720, y: 898))
        check("bottomLeft", NSPoint(x: 2, y: 2))
        check("bottomRight", NSPoint(x: 1438, y: 2))
        check("topLeft", NSPoint(x: 2, y: 898))
        check("topRight", NSPoint(x: 1438, y: 898))

        var m = GrokBotMachine()
        log("state start=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.enable()
        log("state launch=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.moved(onButton: false, towardButton: false)
        log("state after move=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.idleReady()
        log("state after idle glide=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.moved(onButton: true, towardButton: true)
        log("state hover button=\(m.phase.rawValue) hovering=\(m.hovering) visible=\(m.staysVisible)")
        m.moved(onButton: false, towardButton: true)
        log("state toward button=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.busy()
        log("state glint busy=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.releaseBusy()
        log("state after busy=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.idleReady()
        log("state shown again=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.click()
        log("state after click=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.idleReady()
        log("state idle while suppressed=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.moved(onButton: false, towardButton: false)
        log("state after next move=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.idleReady()
        log("state reappear after pause=\(m.phase.rawValue) visible=\(m.staysVisible)")
        m.click()
        m.reappear()
        log("state reappear after moment=\(m.phase.rawValue) visible=\(m.staysVisible)")
        NSApp.terminate(nil)
    }
}
