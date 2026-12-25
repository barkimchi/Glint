import AppKit
import Carbon.HIToolbox
import QuartzCore

/// Floating Grok Bot button. While the feature is on, a white circle stays near the pointer
/// and glides to a new spot after a short pause. One click posts Grok Bot's Point and Chat
/// shortcut (⌥Space by default) without taking focus from the app in front.
@MainActor
enum GrokBotSettings {
    /// Where the button's settings live. The self-test swaps in a throwaway suite.
    static var d = UserDefaults.standard

    static let grokBotBundleID = "com.anysphere.sand"

    static func isInstalled(_ bundleID: String = grokBotBundleID) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// Without Grok Bot the button has nothing to open, so it starts off. Looked up once per launch,
    /// because `enabled` is read 20 times a second.
    static var defaultEnabled = isInstalled()
    static let defaultDelay = 0.5
    static let defaultMovement = GrokBotMovement.following

    /// On by default when Grok Bot is installed. A choice made in Settings or the menu bar sticks.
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

    static var movement: GrokBotMovement {
        get { GrokBotMovement(rawValue: d.string(forKey: "grok.movement") ?? "") ?? defaultMovement }
        set { d.set(newValue.rawValue, forKey: "grok.movement"); GrokBotButton.movementChanged() }
    }

    static var color: SootyColor {
        get { SootyColor(rawValue: d.string(forKey: "grok.color") ?? "") ?? defaultColor }
        set { d.set(newValue.rawValue, forKey: "grok.color"); GrokBotButton.colorChanged() }
    }

    static let defaultColor = SootyColor.amber

    static var pinnedOrigin: NSPoint? {
        get {
            guard d.object(forKey: "grok.pinnedX") != nil, d.object(forKey: "grok.pinnedY") != nil else { return nil }
            return NSPoint(x: d.double(forKey: "grok.pinnedX"), y: d.double(forKey: "grok.pinnedY"))
        }
        set {
            if let p = newValue {
                d.set(Double(p.x), forKey: "grok.pinnedX")
                d.set(Double(p.y), forKey: "grok.pinnedY")
            } else {
                d.removeObject(forKey: "grok.pinnedX")
                d.removeObject(forKey: "grok.pinnedY")
            }
        }
    }

    static let defaultShortcut = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), key: "Space")

    enum ShortcutSource: String {
        case grokBotConfig = "grok-bot-config"
        case custom
        case fallback = "default"
    }

    static var hasManualShortcut: Bool { d.data(forKey: "grok.shortcut") != nil }

    static var shortcut: Shortcut {
        get { resolvedShortcut().shortcut }
        set {
            if let data = try? JSONEncoder().encode(newValue) { d.set(data, forKey: "grok.shortcut") }
        }
    }

    static func clearManualShortcut() {
        d.removeObject(forKey: "grok.shortcut")
    }

    /// Manual override if stored; otherwise Grok Bot's live Point and Chat shortcut; otherwise ⌥Space.
    static func resolvedShortcut() -> (shortcut: Shortcut, source: ShortcutSource) {
        if let data = d.data(forKey: "grok.shortcut"),
           let s = try? JSONDecoder().decode(Shortcut.self, from: data) {
            return (s, .custom)
        }
        if let live = shortcutFromGrokBotConfig() { return (live, .grokBotConfig) }
        return (defaultShortcut, .fallback)
    }

    static var spotlightSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Grok Bot/spotlight-settings.json")
    }

    static func shortcutFromGrokBotConfig(at url: URL? = nil) -> Shortcut? {
        let url = url ?? spotlightSettingsURL
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["shortcut"] as? String else { return nil }
        return parseAccelerator(raw)
    }

    /// Parses an Electron accelerator such as `Alt+Shift+Space` into a Glint shortcut.
    static func parseAccelerator(_ raw: String) -> Shortcut? {
        let parts = raw.split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        var modifiers: UInt32 = 0
        var keyToken: String?
        for part in parts {
            switch part.lowercased() {
            case "alt", "option": modifiers |= UInt32(optionKey)
            case "shift": modifiers |= UInt32(shiftKey)
            case "command", "cmd", "commandorcontrol", "cmdorctrl", "super", "meta":
                modifiers |= UInt32(cmdKey)
            case "control", "ctrl": modifiers |= UInt32(controlKey)
            default:
                if keyToken != nil { return nil }
                keyToken = part
            }
        }
        guard let keyToken, let mapped = keyCode(for: keyToken) else { return nil }
        return Shortcut(keyCode: mapped.code, modifiers: modifiers, key: mapped.label)
    }

    private static func keyCode(for token: String) -> (code: UInt32, label: String)? {
        switch token.lowercased() {
        case "space": return (UInt32(kVK_Space), "Space")
        case "return", "enter": return (UInt32(kVK_Return), "Return")
        case "tab": return (UInt32(kVK_Tab), "Tab")
        case "escape", "esc": return (UInt32(kVK_Escape), "Esc")
        default: break
        }
        let ansi: [String: (Int, String)] = [
            "a": (kVK_ANSI_A, "A"), "b": (kVK_ANSI_B, "B"), "c": (kVK_ANSI_C, "C"), "d": (kVK_ANSI_D, "D"),
            "e": (kVK_ANSI_E, "E"), "f": (kVK_ANSI_F, "F"), "g": (kVK_ANSI_G, "G"), "h": (kVK_ANSI_H, "H"),
            "i": (kVK_ANSI_I, "I"), "j": (kVK_ANSI_J, "J"), "k": (kVK_ANSI_K, "K"), "l": (kVK_ANSI_L, "L"),
            "m": (kVK_ANSI_M, "M"), "n": (kVK_ANSI_N, "N"), "o": (kVK_ANSI_O, "O"), "p": (kVK_ANSI_P, "P"),
            "q": (kVK_ANSI_Q, "Q"), "r": (kVK_ANSI_R, "R"), "s": (kVK_ANSI_S, "S"), "t": (kVK_ANSI_T, "T"),
            "u": (kVK_ANSI_U, "U"), "v": (kVK_ANSI_V, "V"), "w": (kVK_ANSI_W, "W"), "x": (kVK_ANSI_X, "X"),
            "y": (kVK_ANSI_Y, "Y"), "z": (kVK_ANSI_Z, "Z"),
            "0": (kVK_ANSI_0, "0"), "1": (kVK_ANSI_1, "1"), "2": (kVK_ANSI_2, "2"), "3": (kVK_ANSI_3, "3"),
            "4": (kVK_ANSI_4, "4"), "5": (kVK_ANSI_5, "5"), "6": (kVK_ANSI_6, "6"), "7": (kVK_ANSI_7, "7"),
            "8": (kVK_ANSI_8, "8"), "9": (kVK_ANSI_9, "9"),
            "-": (kVK_ANSI_Minus, "-"), "=": (kVK_ANSI_Equal, "="),
            "[": (kVK_ANSI_LeftBracket, "["), "]": (kVK_ANSI_RightBracket, "]"),
            "\\": (kVK_ANSI_Backslash, "\\"), ";": (kVK_ANSI_Semicolon, ";"),
            "'": (kVK_ANSI_Quote, "'"), ",": (kVK_ANSI_Comma, ","),
            ".": (kVK_ANSI_Period, "."), "/": (kVK_ANSI_Slash, "/"),
            "`": (kVK_ANSI_Grave, "`"),
        ]
        guard let hit = ansi[token.lowercased()] else { return nil }
        return (UInt32(hit.0), hit.1)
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

enum GrokBotMovement: String, CaseIterable, Identifiable {
    case following, halfway, stagnant
    var id: String { rawValue }
    var title: String {
        switch self {
        case .following: return "Following"
        case .halfway: return "Halfway"
        case .stagnant: return "Stagnant"
        }
    }
}

enum GrokBotHalf: String { case left, right }

/// Where the button last parked: display identity plus left/right half of that display.
struct GrokBotAnchor: Equatable {
    var display: String
    var half: GrokBotHalf
}

enum GrokBotFollow {
    static func half(of cursor: NSPoint, visible: NSRect) -> GrokBotHalf {
        cursor.x < visible.midX ? .left : .right
    }

    static func anchor(cursor: NSPoint, display: String, visible: NSRect) -> GrokBotAnchor {
        GrokBotAnchor(display: display, half: half(of: cursor, visible: visible))
    }

    /// Following always glides after a pause. Halfway glides only after a midline or display
    /// change. Stagnant never follows the pointer.
    static func shouldGlide(mode: GrokBotMovement, from recorded: GrokBotAnchor?, cursor: NSPoint,
                            display: String, visible: NSRect) -> Bool {
        switch mode {
        case .following: return true
        case .stagnant: return false
        case .halfway:
            guard let recorded else { return true }
            return recorded != anchor(cursor: cursor, display: display, visible: visible)
        }
    }

    static func isDrag(from start: NSPoint, to end: NSPoint, threshold: CGFloat = 4) -> Bool {
        hypot(end.x - start.x, end.y - start.y) > threshold
    }

    static let blinkMinInterval: TimeInterval = 3.5
    static let blinkMaxInterval: TimeInterval = 6.5
    static let idleBlinkDuration: TimeInterval = 0.14
    static let doubleBlinkGap: TimeInterval = 0.08
    static let doubleBlinkChance: Double = 0.18

    /// Maps a unit random value onto the idle blink window, about 3.5–6.5 s.
    static func blinkInterval(unit: Double) -> TimeInterval {
        let u = min(max(unit, 0), 1)
        return blinkMinInterval + (blinkMaxInterval - blinkMinInterval) * u
    }

    /// Blink phase: 0 open, 0.5 fully closed, 1 open again.
    static func blinkAmount(progress t: CGFloat) -> CGFloat {
        let u = min(max(t, 0), 1)
        return u < 0.5 ? u * 2 : (1 - u) * 2
    }

    static func shouldDoubleBlink(unit: Double) -> Bool {
        unit >= 0 && unit < doubleBlinkChance
    }

    /// Idle blinks run only while the button is on screen and the user is not busy with it.
    static func shouldScheduleBlink(visible: Bool, busy: Bool, dragging: Bool, clicking: Bool, menuOpen: Bool = false) -> Bool {
        visible && !busy && !dragging && !clicking && !menuOpen
    }

    /// Keeps a pinned circle origin on a visible screen. Off-screen points snap onto `fallback`.
    static func clampPinned(_ origin: NSPoint, size: CGFloat, screens: [NSRect], fallback: NSRect) -> NSPoint {
        let circle = NSRect(origin: origin, size: NSSize(width: size, height: size))
        if screens.contains(where: { $0.contains(circle) }) { return origin }
        let host = screens.first(where: { $0.intersects(circle) }) ?? fallback
        return NSPoint(x: min(max(origin.x, host.minX), host.maxX - size),
                       y: min(max(origin.y, host.minY), host.maxY - size))
    }
}

/// An eye or the mouth, as the pill to draw. `depth` is +1 at the front of the ball the face sits on.
struct GrokBotEyePose: Equatable {
    var mid: NSPoint
    var width: CGFloat
    var height: CGFloat
    var depth: CGFloat

    var rect: NSRect {
        NSRect(x: mid.x - width / 2, y: mid.y - height / 2, width: width, height: height)
    }
}

/// Damped spring used for yaw/pitch. `dt` is clamped so a pause cannot explode the integrator.
struct GrokBotSpring: Equatable {
    var value: CGFloat = 0
    var velocity: CGFloat = 0

    mutating func step(toward target: CGFloat, dt: CGFloat,
                       stiffness: CGFloat = GrokBotGlobe.springStiffness,
                       damping: CGFloat = GrokBotGlobe.springDamping) {
        let h = GrokBotGlobe.clampDt(dt)
        guard h > 0 else { return }
        let goal = target.isFinite ? target : 0
        let accel = (goal - value) * stiffness - velocity * damping
        velocity += accel * h
        value += velocity * h
        if !value.isFinite || !velocity.isFinite {
            value = goal
            velocity = 0
        }
        let limit = GrokBotGlobe.maxLook
        if value > limit {
            value = limit
            if velocity > 0 { velocity = 0 }
        } else if value < -limit {
            value = -limit
            if velocity < 0 { velocity = 0 }
        }
    }

    var isFinite: Bool { value.isFinite && velocity.isFinite }

    /// Close and slow enough that finishing the move would not be visible.
    func isSettled(at target: CGFloat) -> Bool { abs(value - target) < 0.004 && abs(velocity) < 0.02 }
}

/// How the button turns, squashes and breathes. The face sits on a ball, so a look toward the pointer turns it.
/// Kept separate so `--grok-button-selftest` can check the math.
enum GrokBotGlobe {
    static let maxLook: CGFloat = 38 * .pi / 180
    static let radius: CGFloat = 28.5
    static let maxSquash: CGFloat = 0.06
    static let breathPeriod: TimeInterval = 3.6
    static let breathBob: CGFloat = 1.6
    static let breathScale: CGFloat = 0.015
    static let springStiffness: CGFloat = 210
    static let springDamping: CGFloat = 22
    static let maxDt: CGFloat = 1 / 20
    static let lookDistance: CGFloat = 180
    static let shadowExtent: CGFloat = 13
    /// The face stops this far from the centre, just inside the body's edge.
    static let faceEdge: CGFloat = Sooty.innerRadius - 0.9

    static var reduceMotion: Bool { forcedReduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Set by the self-test.
    static var forcedReduceMotion: Bool?

    static func clampDt(_ dt: CGFloat) -> CGFloat {
        guard dt.isFinite else { return 0 }
        return min(max(dt, 0), maxDt)
    }

    /// Pointer direction mapped onto a capped yaw/pitch. Nearby motion stays small; far motion saturates.
    static func lookAngles(from center: NSPoint, to pointer: NSPoint,
                           maxAngle: CGFloat = maxLook) -> (yaw: CGFloat, pitch: CGFloat) {
        let dx = pointer.x - center.x, dy = pointer.y - center.y
        let dist = hypot(dx, dy)
        guard dist > 0.5 else { return (0, 0) }
        let mag = maxAngle * min(1, dist / lookDistance)
        return (dx / dist * mag, dy / dist * mag)
    }

    /// Puts a `width` by `height` pill on the ball at (`x`, `y`) and turns the ball by the look.
    static func project(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
                        yaw: CGFloat, pitch: CGFloat, center: NSPoint) -> GrokBotEyePose {
        let lon = asin(x / radius) + yaw, lat = asin(y / radius) + pitch
        let z = cos(lon) * cos(lat)
        let persp = (1 + 0.10 * z) / 1.10
        return GrokBotEyePose(
            mid: NSPoint(x: center.x + Sooty.faceX + radius * sin(lon) * cos(lat) * persp,
                         y: center.y + radius * sin(lat) * persp),
            width: width * max(0.22, cos(lon)) * persp,
            height: height * max(0.22, cos(lat)) * persp,
            depth: z
        )
    }

    /// Eyes and mouth after `(yaw, pitch)`. Blink squashes both eyes vertically in place.
    static func projectFace(_ face: SootyFace, yaw: CGFloat, pitch: CGFloat, center: NSPoint,
                            blink: CGFloat = 0) -> (left: GrokBotEyePose, right: GrokBotEyePose, mouth: GrokBotEyePose) {
        let look = fitLook(face, yaw: min(max(yaw, -maxLook), maxLook) * face.follow,
                           pitch: min(max(pitch, -maxLook), maxLook) * face.follow)
        var parts = place(face, yaw: look.yaw, pitch: look.pitch, center: center)
        let b = min(max(blink, 0), 1)
        parts.left.height += (closedEye - parts.left.height) * b
        parts.right.height += (closedEye - parts.right.height) * b
        return parts
    }

    static let closedEye: CGFloat = 1.6

    private static func place(_ face: SootyFace, yaw: CGFloat, pitch: CGFloat,
                              center: NSPoint) -> (left: GrokBotEyePose, right: GrokBotEyePose, mouth: GrokBotEyePose) {
        let u = Sooty.unit
        func eye(_ side: CGFloat) -> GrokBotEyePose {
            project(x: (face.eyeX + side * face.gap) * u, y: face.eyeY * u, width: face.eye * u, height: face.eye * u,
                    yaw: yaw, pitch: pitch, center: center)
        }
        return (eye(-1), eye(1), project(x: 0, y: face.mouthY * u, width: face.mouthW * u, height: face.mouthH * u,
                                         yaw: yaw, pitch: pitch, center: center))
    }

    /// Turns the look back just enough to keep the whole face on the body.
    static func fitLook(_ face: SootyFace, yaw: CGFloat, pitch: CGFloat) -> (yaw: CGFloat, pitch: CGFloat) {
        func fits(_ k: CGFloat) -> Bool {
            let parts = place(face, yaw: yaw * k, pitch: pitch * k, center: .zero)
            return [parts.left, parts.right, parts.mouth].allSatisfy { reach($0, center: .zero) <= faceEdge }
        }
        if fits(1) { return (yaw, pitch) }
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<10 {
            let mid = (low + high) / 2
            if fits(mid) { low = mid } else { high = mid }
        }
        return (yaw * low, pitch * low)
    }

    /// How far a pill's rounded outline reaches from the button's centre.
    static func reach(_ eye: GrokBotEyePose, center: NSPoint) -> CGFloat {
        let r = min(eye.width, eye.height) / 2
        return hypot(abs(eye.mid.x - center.x) + eye.width / 2 - r, abs(eye.mid.y - center.y) + eye.height / 2 - r) + r
    }

    /// Directional squash/stretch from look-spring speed and glide velocity. Hard-capped at `maxSquash`.
    static func squash(yawVelocity: CGFloat, pitchVelocity: CGFloat,
                       glideX: CGFloat = 0, glideY: CGFloat = 0) -> (x: CGFloat, y: CGFloat) {
        let turn = hypot(yawVelocity, pitchVelocity)
        let glide = hypot(glideX, glideY)
        let turnAmt = min(maxSquash, turn * 0.014)
        let glideAmt = min(maxSquash, glide * 0.00055)
        let amt = min(maxSquash, max(turnAmt, glideAmt))
        guard amt > 0.0001, !reduceMotion else { return (1, 1) }
        let dirX: CGFloat
        let dirY: CGFloat
        if glideAmt >= turnAmt {
            dirX = glideX
            dirY = glideY
        } else {
            dirX = yawVelocity
            dirY = pitchVelocity
        }
        let mag = hypot(dirX, dirY)
        let nx = mag > 0.0001 ? abs(dirX) / mag : 1
        let ny = mag > 0.0001 ? abs(dirY) / mag : 0
        let stretch = 1 + amt
        let compress = 1 - amt * 0.7
        let sx = compress + (stretch - compress) * nx
        let sy = compress + (stretch - compress) * ny
        return (clampDeform(sx), clampDeform(sy))
    }

    static func clampDeform(_ scale: CGFloat) -> CGFloat {
        min(1 + maxSquash, max(1 - maxSquash, scale))
    }

    static func idleBreath(at time: TimeInterval) -> (bob: CGFloat, scale: CGFloat) {
        if reduceMotion { return (0, 1) }
        let phase = CGFloat(sin(2 * Double.pi * time / breathPeriod))
        return (breathBob * phase, 1 + breathScale * phase)
    }

    /// Shrinks hover, breath, squash, and bob together so the circle and drop shadow stay inside the pad.
    static func fittedMotion(hover: Bool, breath: CGFloat, squashX: CGFloat, squashY: CGFloat, bob: CGFloat,
                             pad: CGFloat = 16) -> (sx: CGFloat, sy: CGFloat, bob: CGFloat) {
        let hoverScale: CGFloat = hover ? 1.06 : 1
        var sx = hoverScale * breath * clampDeform(squashX)
        var sy = hoverScale * breath * clampDeform(squashY)
        var fittedBob = bob
        let room = pad - shadowExtent - 0.4
        let extra = radius * max(0, max(sx, sy) - 1) + abs(fittedBob)
        if extra > room, extra > 0 {
            let k = room / extra
            sx = 1 + (sx - 1) * k
            sy = 1 + (sy - 1) * k
            fittedBob *= k
        }
        return (sx, sy, fittedBob)
    }
}

/// Set by the self-test: stands in for the mouse and for Glint being busy, and keeps the shortcut unsent.
struct GrokBotTestInput {
    var pointer: NSPoint
    var busy = false
}

@MainActor
enum GrokBotButton {
    static var test: GrokBotTestInput?
    private static var pointer: NSPoint { test?.pointer ?? NSEvent.mouseLocation }

    static let size: CGFloat = 57
    static let pad: CGFloat = 16
    static let panelSize: CGFloat = 89
    static let offset: CGFloat = 30
    static let halo: CGFloat = 12
    static let glideDuration: TimeInterval = 0.18
    static let reappearAfter: TimeInterval = 0.8
    /// After a click the button stays up long enough for the surprise to be seen, then hides.
    static let clickHold: TimeInterval = 0.3
    /// Back from a click, it thinks for this long.
    static let thinkFor: TimeInterval = 3

    private static var panel: GrokBotPanel?
    private static var machine = GrokBotMachine()
    private static var monitors: [Any] = []
    private static var tick: Timer?
    private static var idleWork: DispatchWorkItem?
    private static var reappearWork: DispatchWorkItem?
    private static var blinkWork: DispatchWorkItem?
    private static var lastMouse = NSPoint.zero
    private static var lastMove = Date.distantPast
    private static var showDistance: CGFloat = 0
    private static var glintHolding = false
    private static var parked: GrokBotAnchor?
    private static var thinkUntil = Date.distantPast
    private static var view: GrokBotButtonView? { panel?.contentView as? GrokBotButtonView }
    static var mood: SootyMood? { view?.mood }
    /// True from mouseDown on the button until mouseUp, so a click is never treated as busy.
    static var isClickingButton = false
    /// True while the button is being dragged, so idle blinks pause until the drop.
    static var isDraggingButton = false
    /// True while the button's right-click menu is tracking, so follow/hide stay paused.
    static var isMenuOpen = false
    /// Movement picked from the menu applies after the menu closes, so the button stays put.
    private static var applyMovementAfterMenu = false

    static var isVisible: Bool { panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0.05 }

    /// Native right-click menu for the button. Built fresh so checkmarks and the shortcut stay live.
    static func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = GrokBotContextMenu.shared
        let actions = GrokBotContextMenu.shared

        let point = NSMenuItem(title: "Point and Chat...", action: #selector(GrokBotContextMenu.pointAndChat), keyEquivalent: "")
        point.target = actions
        applyMenuShortcut(point, GrokBotSettings.shortcut)
        menu.addItem(point)

        menu.addItem(.separator())

        let movement = NSMenuItem(title: "Movement", action: nil, keyEquivalent: "")
        let movementMenu = NSMenu()
        for mode in GrokBotMovement.allCases {
            let it = NSMenuItem(title: mode.title, action: #selector(GrokBotContextMenu.setMovement(_:)), keyEquivalent: "")
            it.target = actions
            it.representedObject = mode.rawValue
            it.state = GrokBotSettings.movement == mode ? .on : .off
            movementMenu.addItem(it)
        }
        movement.submenu = movementMenu
        menu.addItem(movement)

        let color = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        let colorMenu = NSMenu()
        for choice in SootyColor.allCases {
            let it = NSMenuItem(title: choice.title, action: #selector(GrokBotContextMenu.setColor(_:)), keyEquivalent: "")
            it.target = actions
            it.representedObject = choice.rawValue
            it.image = still(choice, size: 18)
            it.state = GrokBotSettings.color == choice ? .on : .off
            colorMenu.addItem(it)
        }
        color.submenu = colorMenu

        let delay = NSMenuItem(title: "Follow Delay", action: nil, keyEquivalent: "")
        let delayMenu = NSMenu()
        for (value, label) in GrokBotSettings.delayChoices {
            let it = NSMenuItem(title: label, action: #selector(GrokBotContextMenu.setDelay(_:)), keyEquivalent: "")
            it.target = actions
            it.representedObject = value
            it.state = GrokBotSettings.delay == value ? .on : .off
            delayMenu.addItem(it)
        }
        delay.submenu = delayMenu
        menu.addItem(delay)
        menu.addItem(color)

        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open Grok Bot", action: #selector(GrokBotContextMenu.openGrokBot), keyEquivalent: "")
        open.target = actions
        menu.addItem(open)

        let settings = NSMenuItem(title: "Settings...", action: #selector(GrokBotContextMenu.openSettings), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = .command
        settings.target = actions
        menu.addItem(settings)

        let hide = NSMenuItem(title: "Hide from Desktop", action: #selector(GrokBotContextMenu.hideFromDesktop), keyEquivalent: "")
        hide.target = actions
        menu.addItem(hide)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Glint", action: #selector(GrokBotContextMenu.quit), keyEquivalent: "")
        quit.target = actions
        menu.addItem(quit)
        return menu
    }

    /// Puts the live Point and Chat shortcut on the menu item as a native key-equivalent badge.
    static func applyMenuShortcut(_ item: NSMenuItem, _ shortcut: Shortcut) {
        if shortcut.key == "Space" {
            item.keyEquivalent = " "
        } else if shortcut.key.count == 1 {
            item.keyEquivalent = shortcut.key.lowercased()
        } else {
            item.keyEquivalent = ""
        }
        item.keyEquivalentModifierMask = shortcut.menuMask
    }

    /// Reconstructs the shortcut badge shown on the Point and Chat menu item.
    static func menuShortcutBadge(_ item: NSMenuItem) -> String {
        var s = ""
        let m = item.keyEquivalentModifierMask
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        let key = item.keyEquivalent == " " ? "Space" : item.keyEquivalent.uppercased()
        return s + key
    }

    static func menuOpened() {
        isMenuOpen = true
        cancelBlink()
        idleWork?.cancel(); idleWork = nil
    }

    static func menuClosed() {
        isMenuOpen = false
        lastMouse = pointer
        lastMove = Date()
        if applyMovementAfterMenu {
            applyMovementAfterMenu = false
            movementChanged()
        }
        scheduleBlink()
    }

    static func restore() { apply() }

    static func colorChanged() { view?.color = GrokBotSettings.color }

    /// Sooty on its own, for Settings and the right-click menu.
    static func still(_ color: SootyColor, mood: SootyMood = .calm, size side: CGFloat) -> NSImage {
        let view = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: panelSize, height: panelSize))
        view.color = color
        view.setMood(mood, animated: false)
        view.rest()
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let g = NSGraphicsContext.current?.cgContext else { return false }
            let k = side / (size + 3)
            g.interpolationQuality = .high
            g.scaleBy(x: k, y: k)
            g.translateBy(x: 1.5 - pad, y: 1.5 - pad)
            view.layer?.render(in: g)
            return true
        }
    }

    static func apply() {
        if GrokBotSettings.enabled { start() } else { stop() }
    }

    static func start() {
        ensurePanel()
        if monitors.isEmpty, test == nil { installMonitors() }
        if tick == nil {
            tick = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated { pulse() }
            }
        }
        lastMouse = pointer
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
        cancelBlink()
        tick?.invalidate(); tick = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        parked = nil
        isMenuOpen = false
        applyMovementAfterMenu = false
        machine.disable()
        thinkUntil = .distantPast
        hide(animated: false)
        (panel?.contentView as? GrokBotButtonView)?.stopAnimating()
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
        // Without Grok Bot the shortcut would land in whatever app is in front.
        guard test != nil || GrokBotSettings.hasManualShortcut || GrokBotSettings.isInstalled() else {
            Toast.show("Grok Bot isn't installed")
            return
        }
        let resolved = GrokBotSettings.resolvedShortcut()
        Diag.log("grok: trigger() trusted=\(Access.trusted) shortcut=\(resolved.shortcut.display) source=\(resolved.source.rawValue)")
        cancelBlink()
        view?.setMood(.surprised)
        machine.click()
        thinkUntil = Date().addingTimeInterval(clickHold + reappearAfter + thinkFor)
        idleWork?.cancel(); idleWork = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + clickHold) {
            MainActor.assumeIsolated {
                hide(animated: true)
                scheduleReappear()
            }
        }
        // Let the mouse click finish before the global shortcut fires.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            MainActor.assumeIsolated { postShortcut() }
        }
    }

    /// `--grok-button-trigger-test`: post the configured shortcut once and log every event.
    static func runTriggerTest() {
        UserDefaults.standard.set(true, forKey: "debug.log")
        let resolved = GrokBotSettings.resolvedShortcut()
        Diag.log("grok: trigger-test start trusted=\(Access.trusted) shortcut=\(resolved.shortcut.display) source=\(resolved.source.rawValue)")
        postShortcut {
            Diag.log("grok: trigger-test done")
            NSApp.terminate(nil)
        }
    }

    private static func postShortcut(then done: (() -> Void)? = nil) {
        if test != nil { done?(); return }
        Diag.log("grok: Access.trusted=\(Access.trusted)")
        guard Access.ensure("Grok Bot button") else {
            Diag.log("grok: Accessibility missing, shortcut not posted")
            done?()
            return
        }
        let resolved = GrokBotSettings.resolvedShortcut()
        let shortcut = resolved.shortcut
        let sequence = events(for: shortcut)
        Diag.log("grok: posting \(shortcut.display) source=\(resolved.source.rawValue) events=\(sequence.count) tap=cgSessionEventTap")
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
        let mouse = pointer
        if isVisible, let circle = circleOnScreen() {
            let center = NSPoint(x: circle.midX, y: circle.midY)
            view?.look(at: mouse, center: center)
            view?.setMood(.resolve(pressed: isClickingButton || machine.phase == .suppressed, thinking: Date() < thinkUntil,
                                   distance: hypot(mouse.x - center.x, mouse.y - center.y), was: view?.mood ?? .calm))
        } else {
            (panel?.contentView as? GrokBotButtonView)?.stopAnimating()
        }
        let moved = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 1.2
        if moved {
            lastMouse = mouse
            lastMove = Date()
            handleMove(mouse)
        }
        // A click on the button holds the mouse button down; never hide or treat that as busy.
        // The context menu also keeps the button still until it closes.
        if isClickingButton || isMenuOpen || pointerOnButton(mouse) { return }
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
            machine.reappear() // Glint got busy right after a click
            comeBack(at: mouse)
        } else if machine.phase == .waiting, Date().timeIntervalSince(lastMove) >= GrokBotSettings.delay {
            glide(at: mouse)
        }
    }

    private static func handleMove(_ mouse: NSPoint) {
        if isClickingButton || isMenuOpen || pointerOnButton(mouse) { return }
        if glintBusy {
            machine.busy()
            hide(animated: true)
            idleWork?.cancel(); idleWork = nil
            return
        }
        let onButton = pointerOnButton(mouse)
        let toward = pointerTowardButton(mouse)
        if onButton || toward {
            machine.moved(onButton: onButton, towardButton: toward)
            idleWork?.cancel(); idleWork = nil
            return
        }
        guard let screen = screen(for: mouse) else { return }
        let display = displayID(screen)
        if !GrokBotFollow.shouldGlide(mode: GrokBotSettings.movement, from: parked, cursor: mouse,
                                      display: display, visible: screen.visibleFrame) {
            // Following never takes this path. Halfway stays put on the same half; stagnant never follows.
            idleWork?.cancel(); idleWork = nil
            if machine.phase == .waiting { machine.idleReady() }
            return
        }
        machine.moved(onButton: false, towardButton: false)
        if machine.phase == .waiting { scheduleIdle() }
    }

    static func movementChanged() {
        guard GrokBotSettings.enabled else { return }
        idleWork?.cancel(); idleWork = nil
        if isMenuOpen {
            applyMovementAfterMenu = true
            return
        }
        reveal(at: pointer, fade: false)
    }

    static func cancelBlinkFromView() { cancelBlink() }

    static func resumeBlinkFromView() { scheduleBlink() }

    static func drag(to mouse: NSPoint) {
        guard let p = panel else { return }
        isDraggingButton = true
        cancelBlink()
        idleWork?.cancel(); idleWork = nil
        let circle = NSRect(x: mouse.x - size / 2, y: mouse.y - size / 2, width: size, height: size)
        let screens = NSScreen.screens.map(\.visibleFrame)
        let fallback = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let origin = GrokBotFollow.clampPinned(circle.origin, size: size, screens: screens, fallback: fallback)
        p.setFrame(panelFrame(for: NSRect(origin: origin, size: NSSize(width: size, height: size))), display: true)
    }

    /// Drop the button where the drag ended. Stagnant persists the spot; Halfway re-anchors
    /// to the dropped display and half; Following stays until the next move and pause.
    @discardableResult
    static func finishDrag() -> Bool {
        guard let circle = circleOnScreen() else { return false }
        let center = NSPoint(x: circle.midX, y: circle.midY)
        if let screen = screen(for: center) { rememberPark(cursor: center, screen: screen) }
        if GrokBotSettings.movement == .stagnant { GrokBotSettings.pinnedOrigin = circle.origin }
        machine.idleReady()
        isDraggingButton = false
        scheduleBlink()
        Diag.log("grok: drag dropped mode=\(GrokBotSettings.movement.rawValue) half=\(parked?.half.rawValue ?? "-")")
        return true
    }

    private static func stagnantCircle(near mouse: NSPoint) -> NSRect {
        let screens = NSScreen.screens.map(\.visibleFrame)
        let fallback = (screen(for: mouse) ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        if let saved = GrokBotSettings.pinnedOrigin {
            let origin = GrokBotFollow.clampPinned(saved, size: size, screens: screens, fallback: fallback)
            return NSRect(origin: origin, size: NSSize(width: size, height: size))
        }
        if let screen = screen(for: mouse) {
            return circleFrame(cursor: mouse, visible: screen.visibleFrame)
        }
        return circleFrame(cursor: NSPoint(x: fallback.maxX - 40, y: fallback.minY + 40), visible: fallback)
    }

    private static func displayID(_ screen: NSScreen) -> String {
        let f = screen.frame
        return "\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))"
    }

    private static func rememberPark(cursor: NSPoint, screen: NSScreen) {
        parked = GrokBotFollow.anchor(cursor: cursor, display: displayID(screen), visible: screen.visibleFrame)
    }

    private static func scheduleIdle() {
        idleWork?.cancel()
        let delay = GrokBotSettings.delay
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard GrokBotSettings.enabled, machine.phase == .waiting, !glintBusy, !isMenuOpen else { return }
                glide(at: pointer)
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
                comeBack(at: pointer)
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
        let circle = GrokBotSettings.movement == .stagnant
            ? stagnantCircle(near: mouse)
            : circleFrame(cursor: mouse, visible: screen.visibleFrame)
        let f = panelFrame(for: circle)
        showDistance = hypot(mouse.x - circle.midX, mouse.y - circle.midY)
        p.setFrame(f, display: true)
        rememberPark(cursor: mouse, screen: screen)
        if GrokBotSettings.movement == .stagnant { GrokBotSettings.pinnedOrigin = circle.origin }
        (p.contentView as? GrokBotButtonView)?.refreshTip()
        (p.contentView as? GrokBotButtonView)?.startAnimating()
        p.orderFrontRegardless()
        machine.enable()
        if fade {
            fadeIn(p)
        } else {
            p.alphaValue = 1
            scheduleBlink()
        }
    }

    private static func fadeIn(_ p: NSPanel) {
        (p.contentView as? GrokBotButtonView)?.startAnimating()
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1
        }, completionHandler: {
            MainActor.assumeIsolated { scheduleBlink() }
        })
    }

    /// Return after a click or after Glint was busy. Where the mode keeps the button parked it fades back
    /// in on the same spot; otherwise it shows up beside the pointer.
    private static func comeBack(at mouse: NSPoint) {
        guard GrokBotSettings.enabled, !glintBusy, let p = panel, let screen = screen(for: mouse) else { return }
        let stays = parked != nil
            && !GrokBotFollow.shouldGlide(mode: GrokBotSettings.movement, from: parked, cursor: mouse,
                                          display: displayID(screen), visible: screen.visibleFrame)
        guard stays else { reveal(at: mouse, fade: true); return }
        machine.idleReady()
        if machine.phase == .shown, !isVisible { fadeIn(p) }
    }

    /// After a pause, glide from the current frame to the new target beside the cursor.
    private static func glide(at mouse: NSPoint) {
        guard GrokBotSettings.enabled, !glintBusy, !isMenuOpen else { return }
        guard let screen = screen(for: mouse) else { return }
        if GrokBotSettings.movement == .stagnant {
            machine.idleReady()
            return
        }
        if machine.phase == .waiting,
           !GrokBotFollow.shouldGlide(mode: GrokBotSettings.movement, from: parked, cursor: mouse,
                                      display: displayID(screen), visible: screen.visibleFrame) {
            machine.idleReady()
            return
        }
        machine.idleReady()
        guard machine.phase == .shown else { return }
        ensurePanel()
        guard let p = panel else { return }
        let circle = circleFrame(cursor: mouse, visible: screen.visibleFrame)
        let f = panelFrame(for: circle)
        showDistance = hypot(mouse.x - circle.midX, mouse.y - circle.midY)
        (p.contentView as? GrokBotButtonView)?.refreshTip()
        if !p.isVisible || p.alphaValue < 0.05 {
            reveal(at: mouse, fade: true)
            return
        }
        rememberPark(cursor: mouse, screen: screen)
        if p.frame.equalTo(f) { return }
        (p.contentView as? GrokBotButtonView)?.beginGlide(dx: f.midX - p.frame.midX, dy: f.midY - p.frame.midY)
        if GrokBotGlobe.reduceMotion { p.setFrame(f, display: true); return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = glideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().setFrame(f, display: true)
        }
    }

    private static func cancelBlink() {
        blinkWork?.cancel()
        blinkWork = nil
    }

    /// One-shot idle blink. Reschedules itself only while the button stays visible.
    private static func scheduleBlink() {
        cancelBlink()
        guard !GrokBotGlobe.reduceMotion, GrokBotFollow.shouldScheduleBlink(visible: isVisible, busy: glintBusy,
                                                dragging: isDraggingButton, clicking: isClickingButton,
                                                menuOpen: isMenuOpen) else { return }
        let delay = GrokBotFollow.blinkInterval(unit: Double.random(in: 0...1))
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                blinkWork = nil
                guard GrokBotFollow.shouldScheduleBlink(visible: isVisible, busy: glintBusy,
                                                        dragging: isDraggingButton, clicking: isClickingButton,
                                                        menuOpen: isMenuOpen) else { return }
                playIdleBlink()
            }
        }
        blinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func playIdleBlink() {
        let view = panel?.contentView as? GrokBotButtonView
        let duration = GrokBotFollow.idleBlinkDuration
        let doubled = GrokBotFollow.shouldDoubleBlink(unit: Double.random(in: 0...1))
        view?.blink(duration: duration)
        let wait = duration + (doubled ? GrokBotFollow.doubleBlinkGap + duration : 0)
        if doubled {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + GrokBotFollow.doubleBlinkGap) {
                MainActor.assumeIsolated {
                    guard GrokBotFollow.shouldScheduleBlink(visible: isVisible, busy: glintBusy,
                                                            dragging: isDraggingButton, clicking: isClickingButton,
                                                            menuOpen: isMenuOpen) else { return }
                    (panel?.contentView as? GrokBotButtonView)?.blink(duration: duration)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated { scheduleBlink() }
        }
    }

    private static func hide(animated: Bool) {
        if isClickingButton || isMenuOpen { return }
        cancelBlink()
        guard let p = panel, p.isVisible else { return }
        // The next time it shows up, it has moved on from the click.
        func settle() { view?.setMood(Date() < thinkUntil ? .thinking : .calm, animated: false) }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.1
                p.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if !GrokBotButton.machine.staysVisible {
                        settle()
                        (p.contentView as? GrokBotButtonView)?.stopAnimating()
                        p.orderOut(nil)
                    }
                }
            })
        } else {
            settle()
            (p.contentView as? GrokBotButtonView)?.stopAnimating()
            p.alphaValue = 0
            p.orderOut(nil)
        }
    }

    static func circleOnScreen() -> NSRect? {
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
        if let test { return test.busy }
        return SelectionSession.active != nil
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
                lastMouse = pointer
                lastMove = Date()
                handleMove(lastMouse)
            }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: move) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in move(e); return e }) { monitors.append(l) }
    }
}

/// Actions and open/close tracking for the button's right-click menu.
@MainActor
final class GrokBotContextMenu: NSObject, NSMenuDelegate {
    static let shared = GrokBotContextMenu()

    func menuWillOpen(_ menu: NSMenu) { GrokBotButton.menuOpened() }
    func menuDidClose(_ menu: NSMenu) { GrokBotButton.menuClosed() }

    @objc func pointAndChat() { GrokBotButton.trigger() }

    @objc func setMovement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = GrokBotMovement(rawValue: raw) else { return }
        GrokBotSettings.movement = mode
    }

    @objc func setColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let color = SootyColor(rawValue: raw) else { return }
        GrokBotSettings.color = color
    }

    @objc func setDelay(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? Double {
            GrokBotSettings.delay = value
        } else if let value = sender.representedObject as? NSNumber {
            GrokBotSettings.delay = value.doubleValue
        }
    }

    @objc func openGrokBot() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: GrokBotSettings.grokBotBundleID) else {
            Toast.show("Grok Bot not found")
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
    }

    @objc func openSettings() { SettingsWindow.show() }

    @objc func hideFromDesktop() { GrokBotSettings.enabled = false }

    @objc func quit() { NSApp.terminate(nil) }
}

private final class GrokBotPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class GrokBotButtonView: NSView {
    private var hovering = false
    private var pressed = false
    private var dragged = false
    private var dragStart = NSPoint.zero
    private var yaw = GrokBotSpring()
    private var pitch = GrokBotSpring()
    private var targetYaw: CGFloat = 0
    private var targetPitch: CGFloat = 0
    private var blinkAmount: CGFloat = 0
    private var blinkGeneration = 0
    private var glideX: CGFloat = 0
    private var glideY: CGFloat = 0
    private var glideUntil: CFTimeInterval = 0
    private var animTimer: Timer?
    private var lastTick: CFTimeInterval = 0
    private(set) var mood = SootyMood.calm
    /// The face as last drawn, and the one the current mood started from.
    private var face = SootyMood.calm.face
    private var fromFace = SootyMood.calm.face
    private var moodStart: CFTimeInterval = -.infinity
    var color = GrokBotSettings.color { didSet { if color != oldValue { paint() } } }
    /// Carries hover, breath, tilt and squash for the body and the face on it.
    private let bodyLayer = CALayer()
    /// Shadow and body, drawn once per color.
    private let coatLayer = CALayer()
    /// Left eye, right eye, mouth.
    private let faceLayers = [CALayer(), CALayer(), CALayer()]
    private let dotLayers = Sooty.dots.map { _ in CALayer() }
    private let strokesLayer = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let center = CGPoint(x: frame.width / 2, y: frame.height / 2)
        for (dot, spec) in zip(dotLayers, Sooty.dots) {
            dot.bounds = CGRect(x: 0, y: 0, width: spec.radius * 2, height: spec.radius * 2)
            dot.position = CGPoint(x: center.x + spec.center.x, y: center.y + spec.center.y)
            dot.cornerRadius = spec.radius
            layer?.addSublayer(dot)
        }
        strokesLayer.position = CGPoint(x: center.x + Sooty.strokesCenter.x, y: center.y + Sooty.strokesCenter.y)
        strokesLayer.path = Sooty.strokes
        strokesLayer.lineWidth = Sooty.strokeWidth
        strokesLayer.lineCap = .round
        layer?.addSublayer(strokesLayer)
        layer?.addSublayer(bodyLayer)
        bodyLayer.addSublayer(coatLayer)
        for l in [bodyLayer, coatLayer] {
            l.bounds = CGRect(origin: .zero, size: frame.size)
            l.position = center
        }
        faceLayers.forEach(bodyLayer.addSublayer)
        paint()
        place(at: CACurrentMediaTime())
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        paint()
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

    /// Runs the face and squash at 30 fps until they settle. Core Animation breathes on its own after that,
    /// so a button that sits still costs Glint nothing.
    func startAnimating() {
        guard animTimer == nil else { return }
        lastTick = CACurrentMediaTime()
        stopLoops()
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
        place(at: lastTick)
    }

    func stopAnimating() {
        animTimer?.invalidate()
        animTimer = nil
        stopLoops()
        glideX = 0
        glideY = 0
        glideUntil = 0
    }

    func beginGlide(dx: CGFloat, dy: CGFloat) {
        glideX = dx
        glideY = dy
        glideUntil = CACurrentMediaTime() + GrokBotButton.glideDuration
        startAnimating()
    }

    /// The face eases into the new mood; a surprise also hops.
    func setMood(_ new: SootyMood, animated: Bool = true, at time: CFTimeInterval = CACurrentMediaTime()) {
        if new != mood {
            fromFace = face
            mood = new
            moodStart = time
            if animated { startAnimating() }
        }
        guard !animated else { return }
        moodStart = -.infinity
        place(at: time)
    }

    private func face(at time: CFTimeInterval) -> SootyFace {
        let t = min(max((time - moodStart) / Sooty.moodDuration, 0), 1)
        return t >= 1 || GrokBotGlobe.reduceMotion ? mood.face : fromFace.mixed(with: mood.face, CGFloat(t * t * (3 - 2 * t)))
    }

    private func hop(at time: CFTimeInterval) -> CGFloat {
        guard mood == .surprised, time < moodStart + Sooty.hopDuration, !GrokBotGlobe.reduceMotion else { return 0 }
        return CGFloat(sin(Double.pi * max(0, time - moodStart) / Sooty.hopDuration)) * 8 * Sooty.unit
    }

    /// Faces straight ahead, neither breathing in nor out.
    func rest() {
        yaw = GrokBotSpring()
        pitch = GrokBotSpring()
        place(at: 0)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = GrokBotGlobe.clampDt(CGFloat(now - lastTick))
        lastTick = now
        yaw.step(toward: targetYaw, dt: dt)
        pitch.step(toward: targetPitch, dt: dt)
        if now >= glideUntil {
            glideX *= 0.72
            glideY *= 0.72
            if hypot(glideX, glideY) < 0.4 {
                glideX = 0
                glideY = 0
            }
        }
        if glideX == 0, glideY == 0, now > moodStart + Sooty.hopDuration,
           yaw.isSettled(at: targetYaw), pitch.isSettled(at: targetPitch) {
            yaw = GrokBotSpring(value: targetYaw)
            pitch = GrokBotSpring(value: targetPitch)
            animTimer?.invalidate()
            animTimer = nil
            place(at: now)
            breathe(from: now)
        } else {
            place(at: now)
        }
    }

    /// Body transform at `time`. A pure function of time, so the timer and the breath animation meet without a jump.
    private func motion(at time: CFTimeInterval) -> CATransform3D {
        let breath = GrokBotGlobe.idleBreath(at: time)
        let squash = GrokBotGlobe.squash(yawVelocity: yaw.velocity, pitchVelocity: pitch.velocity,
                                         glideX: glideX, glideY: glideY)
        let fitted = GrokBotGlobe.fittedMotion(hover: hovering, breath: breath.scale,
                                               squashX: squash.x, squashY: squash.y, bob: breath.bob + hop(at: time))
        let tilted = CATransform3DConcat(CATransform3DMakeRotation(-face.tilt * .pi / 180, 0, 0, 1),
                                         CATransform3DMakeScale(fitted.sx, fitted.sy, 1))
        return CATransform3DConcat(tilted, CATransform3DMakeTranslation(0, fitted.bob, 0))
    }

    private func place(at time: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face = face(at: time)
        bodyLayer.transform = motion(at: time)
        let parts = GrokBotGlobe.projectFace(face, yaw: yaw.value, pitch: pitch.value,
                                             center: NSPoint(x: bounds.midX, y: bounds.midY), blink: blinkAmount)
        for (layer, part) in zip(faceLayers, [parts.left, parts.right, parts.mouth]) {
            layer.bounds = CGRect(x: 0, y: 0, width: part.width, height: part.height)
            layer.position = part.mid
            layer.cornerRadius = min(part.width, part.height) / 2
        }
        for (i, dot) in dotLayers.enumerated() {
            dot.opacity = dotOpacity(i, at: time)
            dot.transform = dotScale(i, at: time)
        }
        strokesLayer.opacity = Float(face.strokes)
        let pop = 0.5 + 0.5 * face.strokes
        strokesLayer.transform = CATransform3DMakeScale(pop, pop, 1)
        CATransaction.commit()
    }

    private func dotOpacity(_ i: Int, at time: CFTimeInterval) -> Float {
        Float(face.dots * (0.45 + 0.55 * Sooty.dotLevel(i, at: time)))
    }

    private func dotScale(_ i: Int, at time: CFTimeInterval) -> CATransform3D {
        let k = 0.7 + 0.3 * Sooty.dotLevel(i, at: time)
        return CATransform3DMakeScale(k, k, 1)
    }

    /// Hands the breath and the thinking dots to Core Animation, from the frame the timer stopped on.
    private func breathe(from now: CFTimeInterval) {
        guard !GrokBotGlobe.reduceMotion else { return }
        loop(bodyLayer, "transform", period: GrokBotGlobe.breathPeriod, from: now) { NSValue(caTransform3D: self.motion(at: $0)) }
        guard mood == .thinking else { return }
        for (i, dot) in dotLayers.enumerated() {
            loop(dot, "opacity", period: Sooty.dotPeriod, from: now) { self.dotOpacity(i, at: $0) }
            loop(dot, "transform", period: Sooty.dotPeriod, from: now) { NSValue(caTransform3D: self.dotScale(i, at: $0)) }
        }
    }

    private func loop(_ layer: CALayer, _ key: String, period: TimeInterval, from now: CFTimeInterval, _ value: (TimeInterval) -> Any) {
        let steps = Int(period * 10)
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = (0...steps).map { value(period * Double($0) / Double(steps)) }
        a.duration = period
        a.repeatCount = .infinity
        a.beginTime = layer.convertTime((now / period).rounded(.down) * period, from: nil)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        layer.add(a, forKey: key)
    }

    private func stopLoops() {
        ([bodyLayer] + dotLayers).forEach { $0.removeAllAnimations() }
    }

    /// Hover grows the button a little. A resting one has no timer running, so restart its breath.
    private func setHovering(_ on: Bool) {
        hovering = on
        guard animTimer == nil, window?.isVisible == true else { return }
        startAnimating()
    }

    /// Renders the shadow and the body at the screen's scale, and colors the rest to match.
    private func paint() {
        let scale = window?.backingScaleFactor ?? 2
        let color = color
        let image = NSImage(size: bounds.size, flipped: false) { rect in
            guard let g = NSGraphicsContext.current?.cgContext else { return false }
            g.translateBy(x: rect.midX, y: rect.midY)
            // Soft drop shadow, drawn inside the padded view so it never clips.
            g.saveGState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(white: 0, alpha: 0.24)
            shadow.shadowBlurRadius = 9
            shadow.shadowOffset = NSSize(width: 0, height: -2.5)
            shadow.set()
            g.addPath(Sooty.outline)
            g.setFillColor(color.body.cgColor)
            g.fillPath()
            g.restoreGState()
            g.addPath(Sooty.outline)
            g.setStrokeColor(color.rim.cgColor)
            g.setLineWidth(1)
            g.strokePath()
            return true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        coatLayer.contentsScale = scale
        coatLayer.contents = image.layerContents(forContentsScale: scale)
        faceLayers.forEach { $0.backgroundColor = color.face.cgColor }
        dotLayers.forEach { $0.backgroundColor = color.marks.cgColor }
        strokesLayer.strokeColor = color.marks.cgColor
        CATransaction.commit()
    }

    func look(at pointer: NSPoint, center: NSPoint) {
        let angles = GrokBotGlobe.lookAngles(from: center, to: pointer)
        targetYaw = angles.yaw
        targetPitch = angles.pitch
        if !yaw.isSettled(at: targetYaw) || !pitch.isSettled(at: targetPitch) { startAnimating() }
    }

    func blink(duration: TimeInterval) {
        blinkGeneration += 1
        let generation = blinkGeneration
        let steps = 10
        for i in 0...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration * Double(i) / Double(steps)) { [weak self] in
                guard let self, self.blinkGeneration == generation else { return }
                self.blinkAmount = GrokBotFollow.blinkAmount(progress: CGFloat(i) / CGFloat(steps))
                self.place(at: CACurrentMediaTime())
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        pressed = false
        setHovering(false)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        dragged = false
        dragStart = NSEvent.mouseLocation
        GrokBotButton.isClickingButton = true
        GrokBotButton.cancelBlinkFromView()
        setMood(.surprised)
        Diag.log("grok: mouseDown trusted=\(Access.trusted)")
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        if GrokBotFollow.isDrag(from: dragStart, to: now) { dragged = true }
        if dragged { GrokBotButton.drag(to: now) }
    }

    override func mouseUp(with event: NSEvent) {
        let inside = hitsCircle(convert(event.locationInWindow, from: nil))
        pressed = false
        GrokBotButton.isClickingButton = false
        Diag.log("grok: mouseUp inside=\(inside) dragged=\(dragged) trusted=\(Access.trusted)")
        if dragged {
            GrokBotButton.finishDrag()
            dragged = false
            return
        }
        if inside { GrokBotButton.trigger() }
        else { GrokBotButton.resumeBlinkFromView() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard hitsCircle(p) else { return nil }
        return GrokBotButton.makeContextMenu()
    }

    override func rightMouseDown(with event: NSEvent) {
        // Open the menu only on the visible circle. Do not click, blink, or start a drag.
        guard let menu = menu(for: event) else { return }
        GrokBotButton.menuOpened()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        GrokBotButton.menuClosed()
    }
}

/// `--grok-button-selftest`: defaults, keystroke synthesis (without posting), 57 pt placement,
/// persistent visibility, glide-on-idle, Glint-busy hide, click suppress/reappear,
/// 3D eye projection, spring settle, squash clamp, and idle breath bounds.
@MainActor
enum GrokBotSelfTest {
    private static let suite = "com.barkimchi.glint.grok-selftest"

    static func run() {
        let log = { (s: String) in ScrollTest.log("grok-button-selftest " + s) }
        UserDefaults.standard.removePersistentDomain(forName: suite)
        GrokBotSettings.d = UserDefaults(suiteName: suite)!
        let s = GrokBotSettings.defaultShortcut
        log("default shortcut=\(s.display) keyCode=\(s.keyCode) option=\(s.modifiers & UInt32(optionKey) != 0) shift=\(s.modifiers & UInt32(shiftKey) != 0) cmd=\(s.modifiers & UInt32(cmdKey) != 0) ctrl=\(s.modifiers & UInt32(controlKey) != 0)")
        func parseOK(_ raw: String, key: Int, mods: UInt32, label: String) -> Bool {
            guard let p = GrokBotSettings.parseAccelerator(raw) else { return false }
            return Int(p.keyCode) == key && p.modifiers == mods && p.key == label
        }
        let alt = UInt32(optionKey), shift = UInt32(shiftKey), cmd = UInt32(cmdKey), ctrl = UInt32(controlKey)
        log("parse Alt+Space ok=\(parseOK("Alt+Space", key: kVK_Space, mods: alt, label: "Space"))")
        log("parse Alt+Shift+Space ok=\(parseOK("Alt+Shift+Space", key: kVK_Space, mods: alt | shift, label: "Space"))")
        log("parse Command+Shift+Space ok=\(parseOK("Command+Shift+Space", key: kVK_Space, mods: cmd | shift, label: "Space"))")
        log("parse CommandOrControl+Shift+Space ok=\(parseOK("CommandOrControl+Shift+Space", key: kVK_Space, mods: cmd | shift, label: "Space"))")
        log("parse Control+Shift+Space ok=\(parseOK("Control+Shift+Space", key: kVK_Space, mods: ctrl | shift, label: "Space"))")
        log("parse Command+Shift+G ok=\(parseOK("Command+Shift+G", key: kVK_ANSI_G, mods: cmd | shift, label: "G"))")
        log("parse invalid nil=\(GrokBotSettings.parseAccelerator("Alt+Shift") == nil && GrokBotSettings.parseAccelerator("") == nil && GrokBotSettings.parseAccelerator("NotAKey") == nil)")
        if let altShift = GrokBotSettings.parseAccelerator("Alt+Shift+Space") {
            let chord = GrokBotButton.events(for: altShift)
            let bits = GrokBotSettings.deviceOption | GrokBotSettings.deviceShift
            let chordOK = chord.count == 6
                && chord[0].type == .flagsChanged && chord[1].type == .flagsChanged
                && chord[2].type == .keyDown && chord[3].type == .keyUp
                && chord[4].type == .flagsChanged && chord[5].type == .flagsChanged
                && (chord[2].flags.rawValue & bits) == bits
                && (chord[3].flags.rawValue & bits) == bits
                && chord[2].flags.contains(.maskAlternate) && chord[2].flags.contains(.maskShift)
                && chord.last?.flags.rawValue == 0
            log("parse Alt+Shift+Space chord flagsChanged+deviceBits ok=\(chordOK) events=\(chord.count)")
        } else {
            log("parse Alt+Shift+Space chord flagsChanged+deviceBits ok=false events=0")
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("glint-grok-spotlight-settings.json")
        try? #"{"version":1,"isEnabled":true,"shortcut":"Alt+Shift+Space","startsVoiceCall":false,"showsMenuBarItem":true}"#
            .write(to: tmp, atomically: true, encoding: .utf8)
        let fromFile = GrokBotSettings.shortcutFromGrokBotConfig(at: tmp)
        log("config Alt+Shift+Space ok=\(fromFile?.display == "⌥⇧Space" && fromFile?.keyCode == UInt32(kVK_Space))")
        try? FileManager.default.removeItem(at: tmp)
        log("missing config nil=\(GrokBotSettings.shortcutFromGrokBotConfig(at: tmp) == nil)")
        let installed = GrokBotSettings.defaultEnabled
        GrokBotSettings.defaultEnabled = false
        let offWithout = !GrokBotSettings.enabled
        GrokBotSettings.defaultEnabled = true
        let onWith = GrokBotSettings.enabled
        GrokBotSettings.defaultEnabled = installed
        log("default follows Grok Bot ok=\(offWithout && onWith && !GrokBotSettings.isInstalled("com.barkimchi.not-an-app")) installed=\(installed)")
        log("defaults enabled=\(GrokBotSettings.defaultEnabled) delay=\(GrokBotSettings.defaultDelay) size=\(Int(GrokBotButton.size)) panel=\(Int(GrokBotButton.panelSize)) choices=\(GrokBotSettings.delayChoices.map { $0.1 }.joined(separator: ","))")
        log("unset enabled=\(GrokBotSettings.enabled) delay=\(GrokBotSettings.delay)")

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

        let visibleFollow = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let leftCursor = NSPoint(x: 200, y: 450)
        let leftLater = NSPoint(x: 400, y: 500)
        let rightCursor = NSPoint(x: 1000, y: 450)
        let parkedLeft = GrokBotFollow.anchor(cursor: leftCursor, display: "main", visible: visibleFollow)
        let sameHalf = !GrokBotFollow.shouldGlide(mode: .halfway, from: parkedLeft, cursor: leftLater, display: "main", visible: visibleFollow)
        let leftCircle = GrokBotButton.circleFrame(cursor: leftCursor, visible: visibleFollow)
        let stayCircle = sameHalf ? leftCircle : GrokBotButton.circleFrame(cursor: leftLater, visible: visibleFollow)
        log("halfway same-half parked=\(sameHalf) stayed=\(stayCircle.equalTo(leftCircle)) half=\(parkedLeft.half.rawValue)")
        let crossed = GrokBotFollow.shouldGlide(mode: .halfway, from: parkedLeft, cursor: rightCursor, display: "main", visible: visibleFollow)
        let rightCircle = GrokBotButton.circleFrame(cursor: rightCursor, visible: visibleFollow)
        let afterCross = GrokBotFollow.anchor(cursor: rightCursor, display: "main", visible: visibleFollow)
        log("halfway cross glide=\(crossed) moved=\(!rightCircle.equalTo(leftCircle)) half=\(afterCross.half.rawValue)")
        let switched = GrokBotFollow.shouldGlide(mode: .halfway, from: parkedLeft, cursor: leftLater, display: "other", visible: visibleFollow)
        log("halfway display-switch glide=\(switched)")
        let followingSame = GrokBotFollow.shouldGlide(mode: .following, from: parkedLeft, cursor: leftLater, display: "main", visible: visibleFollow)
        log("following same-half glide=\(followingSame)")
        let stagnantMove = GrokBotFollow.shouldGlide(mode: .stagnant, from: parkedLeft, cursor: rightCursor, display: "other", visible: visibleFollow)
        log("stagnant ignores move=\(!stagnantMove)")
        log("drag click=\(!GrokBotFollow.isDrag(from: .zero, to: NSPoint(x: 3, y: 0))) drag=\(GrokBotFollow.isDrag(from: .zero, to: NSPoint(x: 5, y: 0)))")
        let screens = [visibleFollow]
        let clamped = GrokBotFollow.clampPinned(NSPoint(x: 2000, y: -40), size: GrokBotButton.size, screens: screens, fallback: visibleFollow)
        let clampedCircle = NSRect(origin: clamped, size: NSSize(width: GrokBotButton.size, height: GrokBotButton.size))
        log("stagnant clamp inside=\(visibleFollow.contains(clampedCircle))")
        // Halfway drag: drop on the right half, re-anchor there, and do not treat the drag as a click.
        let drop = NSPoint(x: 1100, y: 400)
        let dropAnchor = GrokBotFollow.anchor(cursor: drop, display: "main", visible: visibleFollow)
        let dragNotClick = GrokBotFollow.isDrag(from: NSPoint(x: 200, y: 450), to: drop)
        log("halfway drag reanchor half=\(dropAnchor.half.rawValue) updated=\(dropAnchor.half == .right && dropAnchor != parkedLeft) shortcut=\(!dragNotClick)")
        let blinkOpen = GrokBotFollow.blinkAmount(progress: 0)
        let blinkClosed = GrokBotFollow.blinkAmount(progress: 0.5)
        let blinkReopen = GrokBotFollow.blinkAmount(progress: 1)
        let blinkMin = GrokBotFollow.blinkInterval(unit: 0)
        let blinkMax = GrokBotFollow.blinkInterval(unit: 1)
        let blinkMid = GrokBotFollow.blinkInterval(unit: 0.5)
        let blinkIdle = GrokBotFollow.shouldScheduleBlink(visible: true, busy: false, dragging: false, clicking: false)
        let blinkHidden = !GrokBotFollow.shouldScheduleBlink(visible: false, busy: false, dragging: false, clicking: false)
        let blinkPaused = !GrokBotFollow.shouldScheduleBlink(visible: true, busy: true, dragging: false, clicking: false)
            && !GrokBotFollow.shouldScheduleBlink(visible: true, busy: false, dragging: true, clicking: false)
            && !GrokBotFollow.shouldScheduleBlink(visible: true, busy: false, dragging: false, clicking: true)
            && !GrokBotFollow.shouldScheduleBlink(visible: true, busy: false, dragging: false, clicking: false, menuOpen: true)
        log("blink open=\(blinkOpen == 0) closed=\(blinkClosed == 1) reopen=\(blinkReopen == 0) interval=\(blinkMin >= 3.5 && blinkMax <= 6.5 && blinkMid > blinkMin && blinkMid < blinkMax) idle=\(blinkIdle) hidden=\(blinkHidden) paused=\(blinkPaused) double=\(GrokBotFollow.shouldDoubleBlink(unit: 0.1) && !GrokBotFollow.shouldDoubleBlink(unit: 0.5)) duration=\(GrokBotFollow.idleBlinkDuration == 0.14)")

        GrokBotSettings.d.set(GrokBotMovement.halfway.rawValue, forKey: "grok.movement")
        GrokBotSettings.d.set(1.0, forKey: "grok.delay")
        let menu = GrokBotButton.makeContextMenu()
        let items = menu.items
        func title(_ i: Int) -> String { items.indices.contains(i) ? items[i].title : "<missing>" }
        func isSep(_ i: Int) -> Bool { items.indices.contains(i) && items[i].isSeparatorItem }
        let slotsOK = items.count == 11
            && title(0) == "Point and Chat..."
            && isSep(1)
            && title(2) == "Movement" && items[2].submenu != nil
            && title(3) == "Follow Delay" && items[3].submenu != nil
            && title(4) == "Color" && items[4].submenu != nil
            && isSep(5)
            && title(6) == "Open Grok Bot"
            && title(7) == "Settings..."
            && title(8) == "Hide from Desktop"
            && isSep(9)
            && title(10) == "Quit Glint"
        let movementItems = items.indices.contains(2) ? (items[2].submenu?.items ?? []) : []
        let movementTitles = movementItems.map(\.title)
        let movementOn = movementItems.filter { $0.state == .on }.map(\.title)
        let movementOK = movementTitles == ["Following", "Halfway", "Stagnant"] && movementOn == ["Halfway"]
        let delayItems = items.indices.contains(3) ? (items[3].submenu?.items ?? []) : []
        let delayTitles = delayItems.map(\.title)
        let delayOn = delayItems.filter { $0.state == .on }.map(\.title)
        let delayOK = delayTitles == GrokBotSettings.delayChoices.map(\.1) && delayOn == ["1.0 s"]
        let colorItems = items.indices.contains(4) ? (items[4].submenu?.items ?? []) : []
        let colorOK = colorItems.map(\.title) == ["Cream", "Black", "Amber", "Sky"]
            && colorItems.filter { $0.state == .on }.map(\.title) == [GrokBotSettings.defaultColor.title]
            && colorItems.allSatisfy { $0.image != nil }
        let live = GrokBotSettings.shortcut
        let point = items.first
        let badge = point.map { GrokBotButton.menuShortcutBadge($0) } ?? ""
        let shortcutOK = point?.title == "Point and Chat..." && badge == live.display
        let settingsKeyOK = items.indices.contains(7)
            && items[7].keyEquivalent == ","
            && items[7].keyEquivalentModifierMask == .command
        let menuOK = slotsOK && movementOK && delayOK && colorOK && shortcutOK && settingsKeyOK
        log("menu slots=\(items.count) titles=\(items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: "|")) slotsOK=\(slotsOK)")
        log("menu movement=\(movementTitles.joined(separator: ",")) on=\(movementOn.joined(separator: ",")) ok=\(movementOK)")
        log("menu delay=\(delayTitles.joined(separator: ",")) on=\(delayOn.joined(separator: ",")) ok=\(delayOK)")
        log("menu color=\(colorItems.map(\.title).joined(separator: ",")) ok=\(colorOK)")
        log("menu shortcut live=\(live.display) badge=\(badge) ok=\(shortcutOK) settingsComma=\(settingsKeyOK)")
        log("menu structure ok=\(menuOK)")

        let middle = NSPoint.zero, maxLook = GrokBotGlobe.maxLook
        for mood in SootyMood.allCases {
            let ahead = GrokBotGlobe.projectFace(mood.face, yaw: 0, pitch: 0, center: middle)
            let even = mood == .thinking // looks aside, so the far eye is smaller
                ? ahead.right.width < ahead.left.width
                : abs(ahead.left.mid.x + ahead.right.mid.x - 2 * Sooty.faceX) < 0.01 && abs(ahead.left.width - ahead.right.width) < 0.01
                    && abs(ahead.left.mid.y - ahead.right.mid.y) < 0.01
            // Every point on the eyes and mouth has to stay on the real outline, wherever the pointer is.
            var off = 0, worst: CGFloat = 0
            for degrees in stride(from: 0, to: 360, by: 5) {
                let a = CGFloat(degrees) * .pi / 180
                let look = GrokBotGlobe.lookAngles(from: middle, to: NSPoint(x: cos(a) * 900, y: sin(a) * 900))
                let face = GrokBotGlobe.projectFace(mood.face, yaw: look.yaw, pitch: look.pitch, center: middle)
                for part in [face.left, face.right, face.mouth] {
                    worst = max(worst, GrokBotGlobe.reach(part, center: middle))
                    let r = min(part.width, part.height) / 2
                    guard r > 0 else { continue }
                    CGPath(roundedRect: part.rect, cornerWidth: r, cornerHeight: r, transform: nil).applyWithBlock { e in
                        guard e.pointee.type != .closeSubpath else { return }
                        let count = e.pointee.type == .addCurveToPoint ? 3 : 1
                        if !Sooty.outline.contains(e.pointee.points[count - 1]) { off += 1 }
                    }
                }
            }
            log("face \(mood.rawValue) even ok=\(even) on the body at every angle ok=\(off == 0) reach=\(String(format: "%.2f", worst)) of \(Sooty.innerRadius)")
        }
        let turned = GrokBotGlobe.projectFace(SootyMood.calm.face, yaw: maxLook, pitch: 0, center: middle)
        log("face yaw+ fartherNarrower=\(turned.right.width < turned.left.width && turned.right.depth < turned.left.depth)")
        let posed = GrokBotGlobe.projectFace(SootyMood.curious.face, yaw: maxLook, pitch: 0.2, center: middle)
        let blinked = GrokBotGlobe.projectFace(SootyMood.curious.face, yaw: maxLook, pitch: 0.2, center: middle, blink: 1)
        log("face blink ok=\(blinked.left.height < 2 && blinked.right.height < 2 && blinked.left.width == posed.left.width && blinked.mouth == posed.mouth)")
        let bounds = Sooty.outline.boundingBoxOfPath
        let marks = Sooty.dots.map { hypot($0.center.x, $0.center.y) > 0 ? max($0.center.x, $0.center.y) + $0.radius : 0 }
            + [Sooty.strokes.boundingBoxOfPath.maxX + Sooty.strokesCenter.x, Sooty.strokes.boundingBoxOfPath.maxY + Sooty.strokesCenter.y].map { $0 + Sooty.strokeWidth / 2 }
        log("body fits the circle ok=\(max(bounds.width, bounds.height) <= GrokBotButton.size && bounds.width > 50) size=\(String(format: "%.1fx%.1f", bounds.width, bounds.height)) marks inside the panel ok=\(marks.max()! + 1 < GrokBotButton.panelSize / 2)")
        func mood(_ d: CGFloat, _ was: SootyMood, pressed: Bool = false, thinking: Bool = false) -> SootyMood {
            .resolve(pressed: pressed, thinking: thinking, distance: d, was: was)
        }
        let parkedAway = hypot(offset + size / 2, offset + size / 2)
        log("mood rules ok=\(mood(parkedAway, .calm) == .calm && mood(parkedAway, .curious) == .calm && mood(50, .calm) == .curious && mood(70, .calm) == .calm && mood(70, .curious) == .curious && mood(50, .calm, thinking: true) == .thinking && mood(50, .calm, pressed: true, thinking: true) == .surprised) parked=\(Int(parkedAway))")

        var yawSpring = GrokBotSpring()
        var pitchSpring = GrokBotSpring()
        let yawTarget = GrokBotGlobe.maxLook
        let pitchTarget = -GrokBotGlobe.maxLook * 0.6
        var springFinite = true
        var prevYawErr = abs(yawTarget)
        var yawSettling = true
        for i in 0..<120 {
            yawSpring.step(toward: yawTarget, dt: 1 / 60)
            pitchSpring.step(toward: pitchTarget, dt: 1 / 60)
            if !yawSpring.isFinite || !pitchSpring.isFinite { springFinite = false }
            let err = abs(yawTarget - yawSpring.value)
            if i > 8, err > prevYawErr + 0.08 { yawSettling = false }
            prevYawErr = err
        }
        yawSpring.step(toward: yawTarget, dt: 4)
        let springOK = springFinite && yawSettling
            && abs(yawSpring.value - yawTarget) < 0.03
            && abs(pitchSpring.value - pitchTarget) < 0.03
            && abs(yawSpring.velocity) < 0.2
            && yawSpring.isFinite
        log("globe spring converge=\(springOK) finite=\(springFinite) yaw=\(String(format: "%.3f", yawSpring.value)) pitch=\(String(format: "%.3f", pitchSpring.value))")

        let restSquash = GrokBotGlobe.squash(yawVelocity: 0, pitchVelocity: 0)
        let fastSquash = GrokBotGlobe.squash(yawVelocity: 40, pitchVelocity: -18, glideX: 220, glideY: -80)
        let squashClamped = abs(fastSquash.x - 1) <= GrokBotGlobe.maxSquash + 0.0001
            && abs(fastSquash.y - 1) <= GrokBotGlobe.maxSquash + 0.0001
            && abs(restSquash.x - 1) < 0.0001 && abs(restSquash.y - 1) < 0.0001
        log("globe squash clamp=\(squashClamped) sx=\(String(format: "%.3f", fastSquash.x)) sy=\(String(format: "%.3f", fastSquash.y))")

        var maxBob: CGFloat = 0
        var maxBreath: CGFloat = 0
        for i in 0..<72 {
            let breath = GrokBotGlobe.idleBreath(at: TimeInterval(i) * GrokBotGlobe.breathPeriod / 72)
            maxBob = max(maxBob, abs(breath.bob))
            maxBreath = max(maxBreath, abs(breath.scale - 1))
        }
        let breathOK = maxBob <= 2.0 + 0.001 && maxBreath <= 0.015 + 0.0001
            && GrokBotGlobe.breathPeriod >= 3 && GrokBotGlobe.breathPeriod <= 4
        log("globe breath bob=\(String(format: "%.2f", maxBob)) scale=\(String(format: "%.3f", maxBreath)) period=\(GrokBotGlobe.breathPeriod) ok=\(breathOK)")

        let fitted = GrokBotGlobe.fittedMotion(hover: true, breath: 1.015, squashX: 1.06, squashY: 0.94, bob: 1.6)
        let fittedExtent = GrokBotGlobe.radius * max(fitted.sx, fitted.sy) + abs(fitted.bob) + GrokBotGlobe.shadowExtent
        let fittedOK = fittedExtent <= GrokBotGlobe.radius + 16 - 0.3
        log("globe pad fit=\(fittedOK) extent=\(String(format: "%.2f", fittedExtent)) limit=\(String(format: "%.2f", GrokBotGlobe.radius + 16))")
        Task { @MainActor in
            await onScreen(log)
            GrokBotButton.stop()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            NSApp.terminate(nil)
        }
    }

    /// Drives the real globe with a made-up pointer: does it come back after a click and after Glint was
    /// busy, in the right place, and what does it cost while nothing moves?
    private static func onScreen(_ log: (String) -> Void) async {
        guard let area = NSScreen.main?.visibleFrame else { log("on screen ok=false (no screen)"); return }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: area.minX + area.width * x, y: area.minY + area.height * y) }
        GrokBotSettings.d.set(true, forKey: "grok.enabled")
        GrokBotSettings.d.set(0.3, forKey: "grok.delay")
        for mode in GrokBotMovement.allCases {
            GrokBotButton.stop()
            GrokBotSettings.d.set(mode.rawValue, forKey: "grok.movement")
            GrokBotSettings.pinnedOrigin = nil
            GrokBotButton.test = GrokBotTestInput(pointer: point(0.2, 0.5))
            GrokBotButton.start()
            await wait(0.4)
            let shown = GrokBotButton.isVisible, home = GrokBotButton.circleOnScreen()

            // Click, then keep working on the same half of the screen.
            GrokBotButton.trigger()
            await wait(0.4)
            let hidden = !GrokBotButton.isVisible
            GrokBotButton.test?.pointer = point(0.35, 0.6)
            await wait(1.6)
            let back = GrokBotButton.isVisible, after = GrokBotButton.circleOnScreen()
            let placed = mode == .following ? after != home : after == home
            log("on screen \(mode.rawValue) click ok=\(shown && hidden && back && placed) shown=\(shown) hidden=\(hidden) back=\(back) placed=\(placed)")

            // A Glint capture starts right after a click and ends.
            GrokBotButton.trigger()
            await wait(0.3)
            GrokBotButton.test?.busy = true
            await wait(1)
            let away = !GrokBotButton.isVisible
            GrokBotButton.test?.busy = false
            await wait(1)
            let returned = GrokBotButton.isVisible && GrokBotButton.circleOnScreen() == after
            log("on screen \(mode.rawValue) busy ok=\(away && returned) hidden=\(away) back=\(GrokBotButton.isVisible) sameSpot=\(GrokBotButton.circleOnScreen() == after)")

            // Crossing to the other half moves it, except in Stagnant.
            GrokBotButton.test?.pointer = point(0.8, 0.5)
            await wait(1)
            let crossed = GrokBotButton.circleOnScreen()
            log("on screen \(mode.rawValue) cross ok=\(GrokBotButton.isVisible && (mode == .stagnant ? crossed == after : crossed != after))")
        }
        GrokBotButton.stop()
        GrokBotSettings.d.set(GrokBotMovement.stagnant.rawValue, forKey: "grok.movement")
        GrokBotButton.test = GrokBotTestInput(pointer: point(0.2, 0.5))
        GrokBotButton.start()
        await wait(0.5)
        let first = GrokBotButton.mood
        if let c = GrokBotButton.circleOnScreen() { GrokBotButton.test?.pointer = NSPoint(x: c.midX - 40, y: c.midY) }
        await wait(0.2)
        let close = GrokBotButton.mood
        GrokBotButton.trigger()
        await wait(0.2)
        let clicked = GrokBotButton.isVisible ? GrokBotButton.mood : nil
        GrokBotButton.test?.pointer = point(0.6, 0.5)
        await wait(1.4)
        let returned = GrokBotButton.isVisible ? GrokBotButton.mood : nil
        await wait(GrokBotButton.thinkFor)
        let settled = GrokBotButton.mood
        let moods = [first, close, clicked, returned, settled].map { $0?.rawValue ?? "none" }
        log("on screen moods ok=\(moods == ["calm", "curious", "surprised", "thinking", "calm"]) \(moods.joined(separator: " > "))")

        for still in [false, true] {
            GrokBotGlobe.forcedReduceMotion = still
            GrokBotButton.stop()
            GrokBotButton.start()
            await wait(1.5)
            let start = cpuSeconds()
            await wait(4)
            let percent = (cpuSeconds() - start) / 4 * 100
            log("on screen idle cpu reduceMotion=\(still) ok=\(GrokBotButton.isVisible && percent < 1.5) percent=\(String(format: "%.2f", percent))")
        }
        GrokBotGlobe.forcedReduceMotion = nil
    }

    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
}

/// `--grok-button-demo <dir>`: the README walkthrough, one PNG per frame at 20 fps. Nothing goes on screen:
/// a scripted pointer runs over a drawn backdrop and the real view is drawn beside it.
@MainActor
enum GrokBotDemo {
    /// Two blank windows on the dark panel from the README's hero.
    private static func backdrop(_ area: NSRect) {
        func gray(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: NSColor) {
            c.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
        }
        NSGradient(starting: gray(0x2E3035), ending: gray(0x1F2024))?.draw(in: area, angle: -60)
        let windows: [NSRect] = [NSRect(x: 40, y: 56, width: 336, height: 296), NSRect(x: 400, y: 56, width: 200, height: 296)]
        let lines: [CGFloat] = [0.55, 0.9, 0.78, 0.94, 0.62, 0.84]
        for w in windows {
            bar(w.minX, w.minY, w.width, w.height, 14, gray(0x383B40))
            for i in 0..<3 {
                let x: CGFloat = w.minX + 16 + CGFloat(i) * 14
                bar(x, w.maxY - 24, 8, 8, 4, gray(0x55585E))
            }
            for (i, length) in lines.enumerated() {
                let y: CGFloat = w.maxY - 66 - CGFloat(i) * 36
                bar(w.minX + 20, y, (w.width - 40) * length, 10, 5, gray(i == 0 ? 0x6A6E75 : 0x4A4D52))
            }
        }
        bar(420, 76, 72, 24, 12, gray(0xFFB21A))
    }

    /// Every color in every mood, on light and on dark.
    private static func sheet(_ url: URL) {
        let cell: CGFloat = 120, side: CGFloat = GrokBotButton.panelSize
        let moods = SootyMood.allCases, colors = SootyColor.allCases
        let width = cell * CGFloat(moods.count) * 2, height = cell * CGFloat(colors.count)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: Int(height) * 2, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        g.imageInterpolation = .high
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width / 2, height: height).fill()
        NSColor(white: 0.1, alpha: 1).setFill(); NSRect(x: width / 2, y: 0, width: width / 2, height: height).fill()
        for (row, color) in colors.enumerated() {
            for (col, mood) in (moods + moods).enumerated() {
                let view = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: side, height: side))
                view.color = color
                view.setMood(mood, animated: false)
                view.rest()
                g.cgContext.saveGState()
                g.cgContext.translateBy(x: cell * CGFloat(col) + (cell - side) / 2, y: height - cell * CGFloat(row + 1) + (cell - side) / 2)
                view.layer?.render(in: g.cgContext)
                g.cgContext.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func run(out: String) {
        let dir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        sheet(dir.appendingPathComponent("moods.png"))
        let area = NSRect(x: 0, y: 0, width: 640, height: 400), fps = 20.0, seconds = 10.6
        let a = NSPoint(x: 120, y: 290), b = NSPoint(x: 420, y: 330), c = NSPoint(x: 250, y: 170)
        func spot(_ p: NSPoint) -> NSPoint {
            let r = GrokBotButton.circleFrame(cursor: p, visible: area)
            return NSPoint(x: r.midX, y: r.midY)
        }
        func mix(_ p: NSPoint, _ q: NSPoint, _ t: Double) -> NSPoint {
            NSPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
        }
        /// 0 before `start`, 1 after `length`, smooth in between.
        func ramp(_ t: Double, _ start: Double, _ length: Double) -> Double {
            let u = min(max((t - start) / length, 0), 1)
            return u * u * (3 - 2 * u)
        }
        let onGlobe = spot(c), click = 5.6
        let view = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: GrokBotButton.panelSize, height: GrokBotButton.panelSize))
        for f in 0..<Int(seconds * fps) {
            let t = Double(f) / fps
            var pointer = mix(a, b, ramp(t, 0.6, 0.8))
            pointer = mix(pointer, c, ramp(t, 2.7, 0.8))
            pointer = mix(pointer, onGlobe, ramp(t, 4.7, 0.5))
            pointer = mix(pointer, a, ramp(t, 7.4, 0.8))
            // Each move is followed by the half-second pause and the glide.
            let glide = GrokBotButton.glideDuration
            var globe = mix(spot(a), spot(b), ramp(t, 1.9, glide))
            globe = mix(globe, spot(c), ramp(t, 4.0, glide))
            if t > click + 0.5 { globe = mix(spot(onGlobe), spot(a), ramp(t, 8.7, glide)) }
            let gone = click + GrokBotButton.clickHold, back = gone + GrokBotButton.reappearAfter
            let alpha = t < back ? 1 - ramp(t, gone, 0.1) : ramp(t, back, 0.16)
            func blink(_ start: Double) -> CGFloat { GrokBotFollow.blinkAmount(progress: CGFloat((t - start) / 0.2)) }
            let mood = SootyMood.resolve(pressed: t >= click - 0.1 && t < back, thinking: t >= back && t < back + GrokBotButton.thinkFor,
                                         distance: hypot(pointer.x - globe.x, pointer.y - globe.y), was: view.mood)
            view.pose(pointer: pointer, center: globe, mood: mood, hovering: t > 5.05 && t < click + 0.5,
                      blink: max(blink(3.0), blink(8.2)), at: t, dt: 1 / fps)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(area.width) * 2, pixelsHigh: Int(area.height) * 2,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = area.size
            NSGraphicsContext.saveGraphicsState()
            let g = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current = g
            g.imageInterpolation = .high
            backdrop(area)
            g.cgContext.saveGState()
            g.cgContext.translateBy(x: globe.x - GrokBotButton.panelSize / 2, y: globe.y - GrokBotButton.panelSize / 2)
            g.cgContext.setAlpha(alpha)
            g.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            view.layer?.render(in: g.cgContext)
            g.cgContext.endTransparencyLayer()
            g.cgContext.restoreGState()
            let arrow = NSCursor.arrow
            arrow.image.draw(at: NSPoint(x: pointer.x - arrow.hotSpot.x, y: pointer.y - arrow.image.size.height + arrow.hotSpot.y),
                             from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent(String(format: "%03d.png", f)))
        }
        NSApp.terminate(nil)
    }
}

private extension GrokBotButtonView {
    /// One frame of the demo, on a made-up clock.
    func pose(pointer: NSPoint, center: NSPoint, mood: SootyMood, hovering: Bool, blink: CGFloat, at time: CFTimeInterval, dt: CGFloat) {
        let look = GrokBotGlobe.lookAngles(from: center, to: pointer)
        for _ in 0..<2 {
            yaw.step(toward: look.yaw, dt: dt / 2)
            pitch.step(toward: look.pitch, dt: dt / 2)
        }
        self.hovering = hovering
        blinkAmount = blink
        setMood(mood, at: time)
        place(at: time)
    }
}
