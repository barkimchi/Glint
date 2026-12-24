import AppKit
import Carbon.HIToolbox

/// Floating Grok Bot button. After the pointer pauses, a small white circle appears just off the
/// cursor; one click posts Grok Bot's Point and Chat shortcut (⌥Space by default) without taking
/// focus from the app in front.
@MainActor
enum GrokBotSettings {
    private static let d = UserDefaults.standard

    /// Off until turned on: the button follows the pointer, so it stays opt-in like Trackpad.
    static var enabled: Bool {
        get { d.object(forKey: "grok.enabled") as? Bool ?? false }
        set { d.set(newValue, forKey: "grok.enabled"); GrokBotButton.apply() }
    }

    static let delayChoices: [(Double, String)] = [(1.0, "1.0 s"), (1.5, "1.5 s"), (2.0, "2.0 s"), (3.0, "3.0 s")]

    static var delay: Double {
        get {
            let v = d.object(forKey: "grok.delay") as? Double ?? 1.5
            return delayChoices.contains(where: { $0.0 == v }) ? v : 1.5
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

    static func cgFlags(_ modifiers: UInt32) -> CGEventFlags {
        var f: CGEventFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.maskControl) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.maskAlternate) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.maskShift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.maskCommand) }
        return f
    }
}

/// Idle-follow state. Kept separate from the panel so `--grok-button-selftest` can step it.
struct GrokBotMachine: Equatable {
    enum Phase: String { case hidden, waiting, shown, suppressed, held }

    var phase: Phase = .hidden
    var hovering = false

    mutating func moved(onButton: Bool, towardButton: Bool) {
        hovering = onButton
        if phase == .suppressed {
            hovering = false
            phase = .waiting
            return
        }
        if phase == .held { return }
        if phase == .shown && (onButton || towardButton) { return }
        hovering = onButton
        phase = .waiting
    }

    /// Drag, scroll, typing, or a Glint capture / popup / editor flow.
    mutating func hold() {
        hovering = false
        if phase != .suppressed { phase = .held }
    }

    mutating func releaseHold() {
        if phase == .held { phase = .waiting }
    }

    mutating func idleReady() {
        if phase == .waiting { phase = .shown }
    }

    mutating func click() {
        hovering = false
        phase = .suppressed
    }

    mutating func disable() {
        hovering = false
        phase = .hidden
    }
}

@MainActor
enum GrokBotButton {
    static let size: CGFloat = 38
    static let offset: CGFloat = 30
    static let halo: CGFloat = 10

    private static var panel: GrokBotPanel?
    private static var machine = GrokBotMachine()
    private static var monitors: [Any] = []
    private static var tick: Timer?
    private static var idleWork: DispatchWorkItem?
    private static var lastMouse = NSEvent.mouseLocation
    private static var lastMove = Date.distantPast
    private static var lastKey = Date.distantPast
    private static var showDistance: CGFloat = 0
    private static var holding = false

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
        machine.disable()
        hide(animated: false)
    }

    static func stop() {
        idleWork?.cancel(); idleWork = nil
        tick?.invalidate(); tick = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        machine.disable()
        hide(animated: false)
        panel?.orderOut(nil)
    }

    /// Places the button ~30 pt below-right of the cursor, flipping and clamping so it stays
    /// inside `visible` and never covers the pointer.
    static func frame(cursor: NSPoint, visible: NSRect, size: CGFloat = 38, offset: CGFloat = 30) -> NSRect {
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

    /// The keystroke, built separately so the test can check it without sending it.
    static func events(for shortcut: Shortcut) -> [CGEvent] {
        let src = CGEventSource(stateID: .hidSystemState)
        let key = CGKeyCode(shortcut.keyCode)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false) else { return [] }
        let flags = GrokBotSettings.cgFlags(shortcut.modifiers)
        down.flags = flags
        up.flags = flags
        return [down, up]
    }

    static func trigger() {
        machine.click()
        hide(animated: true)
        idleWork?.cancel(); idleWork = nil
        guard Access.ensure("Grok Bot button") else { return }
        Diag.log("grok: posting \(GrokBotSettings.shortcut.display)")
        for e in events(for: GrokBotSettings.shortcut) { e.post(tap: .cghidEventTap) }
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
        let busy = glintBusy || NSEvent.pressedMouseButtons != 0
            || Date().timeIntervalSince(lastKey) < 0.45
        if busy {
            if !holding { holding = true; machine.hold(); hide(animated: true); idleWork?.cancel(); idleWork = nil }
        } else if holding {
            holding = false
            machine.releaseHold()
            scheduleIdle()
        } else if machine.phase == .waiting, Date().timeIntervalSince(lastMove) >= GrokBotSettings.delay {
            reveal(at: mouse)
        }
    }

    private static func handleMove(_ mouse: NSPoint) {
        let onButton = pointerOnButton(mouse)
        let toward = pointerTowardButton(mouse)
        let before = machine.phase
        machine.moved(onButton: onButton, towardButton: toward)
        if machine.phase == .shown {
            idleWork?.cancel(); idleWork = nil
            return
        }
        if before == .shown || isVisible { hide(animated: true) }
        if machine.phase == .waiting { scheduleIdle() }
    }

    private static func scheduleIdle() {
        idleWork?.cancel()
        let delay = GrokBotSettings.delay
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard GrokBotSettings.enabled, machine.phase == .waiting, !holding, !glintBusy else { return }
                reveal(at: NSEvent.mouseLocation)
            }
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func reveal(at mouse: NSPoint) {
        guard GrokBotSettings.enabled, !holding, !glintBusy else { return }
        machine.idleReady()
        guard machine.phase == .shown else { return }
        ensurePanel()
        guard let p = panel, let screen = screen(for: mouse) else { return }
        let f = frame(cursor: mouse, visible: screen.visibleFrame)
        showDistance = hypot(mouse.x - f.midX, mouse.y - f.midY)
        p.setFrame(f, display: true)
        (p.contentView as? GrokBotButtonView)?.refreshTip()
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            p.animator().alphaValue = 1
        }
    }

    private static func hide(animated: Bool) {
        guard let p = panel, p.isVisible else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.1
                p.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if GrokBotButton.machine.phase != .shown { p.orderOut(nil) }
                }
            })
        } else {
            p.alphaValue = 0
            p.orderOut(nil)
        }
    }

    private static func pointerOnButton(_ mouse: NSPoint) -> Bool {
        guard let p = panel, p.isVisible, machine.phase == .shown else { return false }
        return NSMouseInRect(mouse, p.frame.insetBy(dx: -halo, dy: -halo), false)
    }

    private static func pointerTowardButton(_ mouse: NSPoint) -> Bool {
        guard let p = panel, p.isVisible, machine.phase == .shown else { return false }
        let d = hypot(mouse.x - p.frame.midX, mouse.y - p.frame.midY)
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
        let p = GrokBotPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        p.alphaValue = 0
        panel = p
    }

    private static func installMonitors() {
        let move: (NSEvent) -> Void = { _ in
            MainActor.assumeIsolated { handleMove(NSEvent.mouseLocation); lastMouse = NSEvent.mouseLocation; lastMove = Date() }
        }
        let down: (NSEvent) -> Void = { e in
            MainActor.assumeIsolated {
                if let p = panel, e.window === p || pointerOnButton(NSEvent.mouseLocation) { return }
                machine.hold(); holding = true
                hide(animated: true)
                idleWork?.cancel(); idleWork = nil
            }
        }
        let key: (NSEvent) -> Void = { _ in
            MainActor.assumeIsolated {
                lastKey = Date()
                machine.hold(); holding = true
                hide(animated: true)
                idleWork?.cancel(); idleWork = nil
            }
        }
        let scroll: (NSEvent) -> Void = { _ in
            MainActor.assumeIsolated {
                lastMove = Date()
                machine.hold(); holding = true
                hide(animated: true)
                idleWork?.cancel(); idleWork = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    MainActor.assumeIsolated {
                        if holding, NSEvent.pressedMouseButtons == 0, Date().timeIntervalSince(lastKey) >= 0.45, !glintBusy {
                            holding = false
                            machine.releaseHold()
                            scheduleIdle()
                        }
                    }
                }
            }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: move) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in move(e); return e }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: down) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { e in down(e); return e }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: scroll) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { e in scroll(e); return e }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: key) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in key(e); return e }) { monitors.append(l) }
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

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    func refreshTip() {
        toolTip = "Point and Chat  \(GrokBotSettings.shortcut.display)"
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = hovering ? 0.5 : 1
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
        (hovering ? NSColor(white: 0.96, alpha: 1) : NSColor.white).setFill()
        circle.fill()
        NSColor.black.withAlphaComponent(hovering ? 0.14 : 0.08).setStroke()
        circle.lineWidth = 1
        circle.stroke()

        NSColor.black.setFill()
        let pillW: CGFloat = 4.4, pillH: CGFloat = 14.5, gap: CGFloat = 4.2
        let total = pillW * 2 + gap
        let x0 = bounds.midX - total / 2
        let y0 = bounds.midY - pillH / 2
        NSBezierPath(roundedRect: NSRect(x: x0, y: y0, width: pillW, height: pillH), xRadius: pillW / 2, yRadius: pillW / 2).fill()
        NSBezierPath(roundedRect: NSRect(x: x0 + pillW + gap, y: y0, width: pillW, height: pillH), xRadius: pillW / 2, yRadius: pillW / 2).fill()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            layer?.setAffineTransform(CGAffineTransform(scaleX: 1.06, y: 1.06))
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        pressed = false
        needsDisplay = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            layer?.setAffineTransform(.identity)
        }
    }

    override func mouseDown(with event: NSEvent) { pressed = true }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { GrokBotButton.trigger() }
    }
}

/// `--grok-button-selftest`: default shortcut, keystroke synthesis (without posting), placement
/// clamping, and the idle state machine.
@MainActor
enum GrokBotSelfTest {
    static func run() {
        GrokBotButton.stop()
        let log = { (s: String) in ScrollTest.log("grok-button-selftest " + s) }
        let s = GrokBotSettings.defaultShortcut
        log("default shortcut=\(s.display) keyCode=\(s.keyCode) option=\(s.modifiers & UInt32(optionKey) != 0) shift=\(s.modifiers & UInt32(shiftKey) != 0) cmd=\(s.modifiers & UInt32(cmdKey) != 0) ctrl=\(s.modifiers & UInt32(controlKey) != 0)")
        let e = GrokBotButton.events(for: s)
        let desc = e.map { "key=\($0.getIntegerValueField(.keyboardEventKeycode)) down=\($0.type == .keyDown) opt=\($0.flags.contains(.maskAlternate)) shift=\($0.flags.contains(.maskShift)) cmd=\($0.flags.contains(.maskCommand)) ctrl=\($0.flags.contains(.maskControl))" }
        log("events \(desc)")

        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = GrokBotButton.size
        let offset = GrokBotButton.offset
        func check(_ name: String, _ cursor: NSPoint) {
            let f = GrokBotButton.frame(cursor: cursor, visible: visible)
            let inside = visible.contains(f)
            let covers = f.insetBy(dx: -1, dy: -1).contains(cursor)
            log("place \(name) cursor=\(Int(cursor.x)),\(Int(cursor.y)) frame=\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) inside=\(inside) coversPointer=\(covers)")
        }
        let mid = NSPoint(x: 720, y: 450)
        let midFrame = GrokBotButton.frame(cursor: mid, visible: visible)
        let expect = NSRect(x: mid.x + offset, y: mid.y - offset - size, width: size, height: size)
        log("place center preferred dx=\(Int(midFrame.minX - mid.x)) dyTop=\(Int(mid.y - midFrame.maxY)) match=\(midFrame.equalTo(expect))")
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
        log("state start=\(m.phase.rawValue)")
        m.moved(onButton: false, towardButton: false)
        log("state after move=\(m.phase.rawValue)")
        m.idleReady()
        log("state after idle=\(m.phase.rawValue)")
        m.moved(onButton: true, towardButton: true)
        log("state hover button=\(m.phase.rawValue) hovering=\(m.hovering)")
        m.moved(onButton: false, towardButton: true)
        log("state toward button=\(m.phase.rawValue)")
        m.hold()
        log("state after drag/type=\(m.phase.rawValue)")
        m.releaseHold()
        log("state after hold release=\(m.phase.rawValue)")
        m.idleReady()
        log("state shown again=\(m.phase.rawValue)")
        m.click()
        log("state after click=\(m.phase.rawValue)")
        m.idleReady()
        log("state idle while suppressed=\(m.phase.rawValue)")
        m.moved(onButton: false, towardButton: false)
        log("state after next move=\(m.phase.rawValue)")
        NSApp.terminate(nil)
    }
}
