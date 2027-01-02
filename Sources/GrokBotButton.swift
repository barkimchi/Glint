import AppKit
import Carbon.HIToolbox
import QuartzCore

/// Floating Grok Bot button. While the feature is on, Sooty stays near the pointer and glides to a new
/// spot after a short pause. One click starts the chosen assistant (see Assistants.swift). For Grok Bot
/// that posts its Point and Chat shortcut (⌥Space by default) without taking focus from the app in front.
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

    /// Whether Sooty may offer the text in a screenshot. Off, no screenshot is read for it.
    static var offersText: Bool {
        get { d.object(forKey: "sooty.offersText") as? Bool ?? true }
        set { d.set(newValue, forKey: "sooty.offersText"); if !newValue { GrokBotButton.dropOffer() } }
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
        set {
            d.set(newValue.rawValue, forKey: "grok.movement")
            GrokBotButton.movementChanged()
            NotificationCenter.default.post(name: .sootyMovementChanged, object: nil)
        }
    }

    static var distance: GrokBotDistance {
        get { GrokBotDistance(rawValue: d.string(forKey: "grok.distance") ?? "") ?? .normal }
        set { d.set(newValue.rawValue, forKey: "grok.distance"); GrokBotButton.movementChanged() }
    }

    /// What a click starts. Stays saved while its app is missing; see `Assistant.effective`.
    static var assistant: Assistant {
        get { Assistant(rawValue: d.string(forKey: "grok.assistant") ?? "") ?? .grokBot }
        set { d.set(newValue.rawValue, forKey: "grok.assistant"); GrokBotButton.assistantChanged() }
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

    /// Dragging Sooty somewhere says "stay here": the spot is kept and Movement becomes Stagnant.
    /// True when that changed the setting. Sooty is already where it was dropped, so nothing is placed again.
    @discardableResult
    static func stay(at origin: NSPoint) -> Bool {
        pinnedOrigin = origin
        guard movement != .stagnant else { return false }
        d.set(GrokBotMovement.stagnant.rawValue, forKey: "grok.movement")
        NotificationCenter.default.post(name: .sootyMovementChanged, object: nil)
        return true
    }

    /// Said once, when a drag has changed Movement.
    static let stayHint = "Sooty stays here now. Right-click it to follow you again."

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
    /// `away`: gone while something fills the screen.
    enum Phase: String { case hidden, shown, waiting, suppressed, busy, away }

    var phase: Phase = .hidden
    var hovering = false

    /// Visible while shown or waiting: pointer moves leave the button where it is.
    var staysVisible: Bool { phase == .shown || phase == .waiting }

    mutating func enable() {
        hovering = false
        phase = .shown
    }

    mutating func moved(onButton: Bool, towardButton: Bool) {
        if phase == .away { return }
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
        // One that's away stays away: Glint being done doesn't empty the screen.
        if phase != .suppressed && phase != .away { phase = .busy }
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

    /// Only from where it shows: a click or Glint being busy has it out of the way already.
    mutating func leave() {
        guard staysVisible else { return }
        hovering = false
        phase = .away
    }

    mutating func back() {
        if phase == .away { phase = .waiting }
    }

    mutating func disable() {
        hovering = false
        phase = .hidden
    }
}

extension Notification.Name {
    /// Movement changed somewhere other than Settings: the right-click menu, or a drag.
    static let sootyMovementChanged = Notification.Name("GlintSootyMovementChanged")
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

/// How far the button floats from the pointer, sideways and down.
enum GrokBotDistance: String, CaseIterable, Identifiable {
    case close, normal, far, farthest
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var points: CGFloat {
        switch self {
        case .close: return 12
        case .normal: return 30
        case .far: return 60
        case .farthest: return 100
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
    /// How round its corners are, when it isn't a pill.
    var corner: CGFloat? = nil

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
        let b = min(max(blink, face.shut, 0), 1)
        parts.left.height += (closedEye - parts.left.height) * b
        parts.right.height += (closedEye - parts.right.height) * b
        return parts
    }

    static let closedEye: CGFloat = 1.6

    private static func place(_ face: SootyFace, yaw: CGFloat, pitch: CGFloat,
                              center: NSPoint) -> (left: GrokBotEyePose, right: GrokBotEyePose, mouth: GrokBotEyePose) {
        let u = Sooty.unit
        func eye(_ side: CGFloat) -> GrokBotEyePose {
            let size = face.eyes.size(face.eye)
            var e = project(x: (face.eyeX + side * face.gap) * u, y: face.eyeY * u, width: size.width * u, height: size.height * u,
                            yaw: yaw, pitch: pitch, center: center)
            e.corner = face.eyes.corner.map { $0 * u }
            return e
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
        let r = eye.corner ?? min(eye.width, eye.height) / 2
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
    var available: [Assistant] = [.grokBot]
    /// What a click would have started, and what it would have said, instead of doing either.
    var started: [Assistant] = []
    var said: [String] = []
    /// Added to the clock, so ten minutes don't take ten minutes.
    var ahead: TimeInterval = 0
    var idle: TimeInterval = 0
    /// Seconds since the last key went down.
    var sinceKey: TimeInterval = 1000
    var scene = SootyAlone.Scene.here
    /// The window the pointer holds.
    var held: NSRect?
    var calling = false
    var presentation: NSApplication.PresentationOptions = []
    /// The connected screens, to pretend one was unplugged.
    var screens: [NSRect]?
    /// What a click on a note would have copied.
    var copied: [String] = []
    /// Where the line being typed on is, and how often that was asked.
    var caret: NSRect?
    var lineAsks = 0
}

@MainActor
enum GrokBotButton {
    static var test: GrokBotTestInput?
    private static var pointer: NSPoint { test?.pointer ?? NSEvent.mouseLocation }

    static let size: CGFloat = 57
    static let pad: CGFloat = 16
    static let panelSize: CGFloat = 89
    static var offset: CGFloat { GrokBotSettings.distance.points }
    /// From the button's middle to the pointer while it rests beside it. Stagnant doesn't rest beside the pointer.
    static var restDistance: CGFloat {
        GrokBotSettings.movement == .stagnant ? .infinity : hypot(offset + size / 2, offset + size / 2)
    }
    static let halo: CGFloat = 12
    /// Sooty floats over instead of jumping: a short hop takes a bit over a third of a second, a trip
    /// across the screen 0.8.
    static func glideTime(_ distance: CGFloat) -> TimeInterval { min(0.8, 0.35 + TimeInterval(distance) / 2200) }
    static let reappearAfter: TimeInterval = 0.8
    /// After a click the button stays up long enough for the surprise to be seen, then hides.
    static let clickHold: TimeInterval = 0.3
    /// Back from a click, it thinks for this long.
    static let thinkFor: TimeInterval = 3
    /// A second click this soon belongs to a double-click, and starts nothing more.
    static let doubleClick: TimeInterval = 0.5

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
    /// Uptime, so setting the clock back can't swallow clicks.
    private static var lastStart = -TimeInterval.infinity
    /// Counts how often it was switched off, so what a click left pending doesn't reach into the next time.
    private static var runs = 0
    /// Counts the glides, so one that was cut short doesn't end the next one.
    private static var glides = 0
    /// On its way over, and letting clicks through.
    private(set) static var isGliding = false
    private static var manners = SootyManners()
    /// Somebody is typing right now. Only looked for while Sooty shows.
    static var isTyping: Bool { manners.isTyping(at: uptime) }
    /// Out of the way of somebody typing: barely there, and clicks go through it.
    static var isFaded: Bool { manners.isFaded }
    /// Doesn't jump when somebody sets the clock.
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime + (test?.ahead ?? 0) }
    /// How solid it is when it shows.
    private static var restingAlpha: CGFloat { manners.isFaded ? SootyManners.faded : 1 }
    /// How solid the panel is now, and whether clicks go through it, for the self-test.
    static var alpha: CGFloat { panel?.alphaValue ?? 0 }
    static var passesClicks: Bool { panel?.ignoresMouseEvents == true }
    private static var view: GrokBotButtonView? { panel?.contentView as? GrokBotButtonView }
    static var mood: SootyMood? { view?.mood }
    /// The face it wears, which an act can change for a second.
    static var worn: SootyMood? { view?.worn }
    static var isActing: Bool { view?.isActing == true }
    /// How far it leans right now, in points.
    static var leans: CGPoint { view?.leans ?? .zero }
    /// How far its headphones are on, 0 to 1.
    static var phones: CGFloat { view?.phones ?? 0 }
    /// The eyes as last drawn.
    static var eyes: SootyEyes? { view?.eyes }
    /// Glint took a screenshot. With the picture, Sooty may offer its text.
    static func snapped(_ img: CGImage? = nil) {
        dropOffer() // the newest screenshot is the only one on offer
        if !manners.isFaded { alone.snapped(at: clock) }
        if let img { read(img) }
    }
    private static var alone = SootyAlone()
    private static var clock: TimeInterval { Date().timeIntervalSinceReferenceDate + (test?.ahead ?? 0) }
    /// True from mouseDown on the button until mouseUp, so a click is never treated as busy.
    static var isClickingButton = false
    /// True while the button is being dragged, so idle blinks pause until the drop.
    static var isDraggingButton = false
    /// True while the button's right-click menu is tracking, so follow/hide stay paused.
    static var isMenuOpen = false
    /// Movement picked from the menu applies after the menu closes, so the button stays put.
    private static var applyMovementAfterMenu = false

    static var isVisible: Bool { panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0.05 }

    /// While it is only fading in it isn't visible yet, and what it is doing has to go on.
    static func stopsAnimating(orderedIn: Bool, staysVisible: Bool) -> Bool { !orderedIn || !staysVisible }

    /// Native right-click menu for the button. Built fresh so checkmarks and the shortcut stay live.
    static func makeContextMenu(available: [Assistant]? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = GrokBotContextMenu.shared
        let actions = GrokBotContextMenu.shared

        let available = available ?? availableAssistants
        let clickStarts = Assistant.effective(saved: GrokBotSettings.assistant, available: available)
        // The click already covers the default, so the menu lists the others. With only one there is
        // nothing to choose, and it stays here on its own.
        for assistant in available where available.count == 1 || assistant != clickStarts {
            let it = NSMenuItem(title: assistant.title, action: #selector(GrokBotContextMenu.startAssistant(_:)), keyEquivalent: "")
            it.target = actions
            it.representedObject = assistant.rawValue
            if assistant == .grokBot { applyMenuShortcut(it, GrokBotSettings.shortcut) }
            menu.addItem(it)
        }
        if !available.isEmpty { menu.addItem(.separator()) }

        if available.count > 1 {
            let click = NSMenuItem(title: "Click Starts", action: nil, keyEquivalent: "")
            let clickMenu = NSMenu()
            for assistant in available {
                let it = NSMenuItem(title: assistant.title, action: #selector(GrokBotContextMenu.setAssistant(_:)), keyEquivalent: "")
                it.target = actions
                it.representedObject = assistant.rawValue
                it.state = assistant == clickStarts ? .on : .off
                clickMenu.addItem(it)
            }
            click.submenu = clickMenu
            menu.addItem(click)
        }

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

        let distance = NSMenuItem(title: "Distance", action: nil, keyEquivalent: "")
        let distanceMenu = NSMenu()
        for choice in GrokBotDistance.allCases {
            let it = NSMenuItem(title: choice.title, action: #selector(GrokBotContextMenu.setDistance(_:)), keyEquivalent: "")
            it.target = actions
            it.representedObject = choice.rawValue
            it.state = GrokBotSettings.distance == choice ? .on : .off
            distanceMenu.addItem(it)
        }
        distance.submenu = distanceMenu
        if GrokBotSettings.movement != .stagnant { menu.addItem(distance) } // stagnant stays where it is put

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

        if available.contains(.grokBot) {
            let open = NSMenuItem(title: "Open Grok Bot", action: #selector(GrokBotContextMenu.openGrokBot), keyEquivalent: "")
            open.target = actions
            menu.addItem(open)
        }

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
        dropNote()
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

    /// All that Sooty's own window shows while it leans or is on a call, for the self-test's pictures and checks.
    static func whole(_ color: SootyColor, mood: SootyMood = .peek, lean: SootyLean? = nil, calling: Bool = false) -> NSImage {
        let view = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: panelSize, height: panelSize))
        view.color = color
        view.setMood(mood, animated: false)
        view.rest(lean, calling: calling)
        return NSImage(size: view.bounds.size, flipped: false) { _ in
            guard let g = NSGraphicsContext.current?.cgContext else { return false }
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
        if test == nil { calls.start() }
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
        runs += 1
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
        dropNote()
        offer.drop()
        calls.stop(); onCall = false; hearCall()
        thinkUntil = .distantPast
        hide(animated: false)
        manners = SootyManners()
        passThrough()
        (panel?.contentView as? GrokBotButtonView)?.stopAnimating()
        panel?.orderOut(nil)
    }

    /// Places the visible 57 pt circle below-right of the cursor, `offset` away (the Distance setting unless given), flipping and clamping
    /// so the circle stays inside `visible` and never covers the pointer.
    static func circleFrame(cursor: NSPoint, visible: NSRect, size: CGFloat = 57, offset: CGFloat? = nil) -> NSRect {
        let offset = offset ?? self.offset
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

    static func frame(cursor: NSPoint, visible: NSRect, size: CGFloat = 57, offset: CGFloat? = nil) -> NSRect {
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

    static var availableAssistants: [Assistant] { test?.available ?? Assistant.available }

    /// What a click would start now.
    static var clickStarts: Assistant? {
        Assistant.effective(saved: GrokBotSettings.assistant, available: availableAssistants)
    }

    static func assistantChanged() { view?.refreshTip() }

    static var tip: String? { view?.toolTip }

    /// Starts `picked`, or the default when nothing was picked.
    static func trigger(_ picked: Assistant? = nil) {
        guard ProcessInfo.processInfo.systemUptime - lastStart > doubleClick else { return }
        // Without its app a shortcut or an address would land somewhere else.
        guard let assistant = picked ?? clickStarts, availableAssistants.contains(assistant) else {
            let text = picked.map { "\($0.title) isn't installed" } ?? AssistantLauncher.nothingToStartHere.toast
            if test != nil { test?.said.append(text) } else { Toast.show(text) }
            return
        }
        lastStart = ProcessInfo.processInfo.systemUptime
        dropNote()
        Diag.log("grok: trigger() \(assistant.rawValue)")
        cancelBlink()
        view?.setMood(.surprised)
        machine.click()
        thinkUntil = Date().addingTimeInterval(clickHold + reappearAfter + thinkFor)
        idleWork?.cancel(); idleWork = nil
        let run = runs
        DispatchQueue.main.asyncAfter(deadline: .now() + clickHold) {
            MainActor.assumeIsolated {
                guard run == runs else { return } // switched off since, or off and on
                hide(animated: true)
                scheduleReappear()
            }
        }
        // Let the mouse click finish before anything starts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            MainActor.assumeIsolated { start(assistant) }
        }
    }

    private static func start(_ assistant: Assistant) {
        if test != nil { test?.started.append(assistant); return }
        switch assistant {
        case .grokBot: postShortcut()
        case .skydive: AssistantLauncher.openSkydive()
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

    // MARK: The note

    private static var offer = SootyOffer()
    /// The squints there had been when the screenshot on offer was taken.
    private static var squintsThen = 0
    private static var showing: (panel: SootyNotePanel, view: SootyNoteView, until: TimeInterval)?
    /// The note that shows, and its card on the screen, for the self-test.
    static var note: SootyNote? { showing?.view.note }
    static var noteFrame: NSRect? { showing.map { $0.panel.frame.insetBy(dx: SootyNoteView.pad, dy: SootyNoteView.pad) } }
    static func pressNote() { _ = showing?.view.accessibilityPerformPress() }

    static var couldOffer: Bool { GrokBotSettings.offersText && !manners.isFaded && !alone.calling && !SootyHint.quiet(at: today) }

    /// The offer that shows and one still being read, both forgotten.
    static func dropOffer() { dropNote(); offer.drop() }

    private static var today: Date { Date().addingTimeInterval(test?.ahead ?? 0) }

    /// Reads a screenshot for an offer, only if Sooty could make one.
    private static func read(_ img: CGImage) {
        guard tick != nil, couldOffer,
              SootyOffer.tallEnough(pixels: img.height, scale: Front.pointerScreen?.backingScaleFactor ?? 2) else { return }
        squintsThen = alone.squints
        let ticket = offer.shot(at: uptime)
        Task {
            let read = await OCR.read(img)
            offer.read(ticket, text: SootyOffer.mostlyWords(read.lines) ? read.text : nil, at: uptime)
        }
    }

    /// Nothing is in the way of a note.
    private static var roomForNote: Bool {
        isVisible && machine.staysVisible && !manners.isFaded && !alone.calling && !glintBusy
            && !isClickingButton && !isDraggingButton && !isMenuOpen
    }

    /// Takes the note away when it's in the way or has had its time, and shows the offer once Sooty is back and squinting.
    private static func mindNote() {
        if let showing {
            if !roomForNote { dropNote() } else if uptime >= showing.until { noteRanOut() }
        } else if offer.isWaiting {
            let ready = roomForNote && !isGliding && alone.squints > squintsThen
            if let text = offer.take(at: uptime, ready: ready) { show(offering(text)) }
        }
    }

    static func offering(_ text: String) -> SootyNote {
        SootyNote(symbol: "doc.on.doc", text: "Copy its text", stays: 6, click: {
            SootyHint.taken()
            copy(text)
            view?.play(.near)
            return SootyNote(symbol: "checkmark", text: "Copied", stays: 1.1)
        }, ranOut: { SootyHint.leftAlone(at: today) })
    }

    private static func copy(_ text: String) {
        if test != nil { test?.copied.append(text); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Shows a note beside Sooty. A new one rises into place, one that follows a click is just there.
    private static func show(_ note: SootyNote, rising: Bool = true) {
        dropNote()
        guard let circle = circleOnScreen(), let screen = screen(for: NSPoint(x: circle.midX, y: circle.midY)) else { return }
        let view = SootyNoteView(note), panel = SootyNotePanel(view)
        view.onClick = { [weak view] in if let view { clicked(view) } }
        let frame = SootyNote.frame(view.pill, beside: circle, in: screen.visibleFrame).insetBy(dx: -SootyNoteView.pad, dy: -SootyNoteView.pad)
        showing = (panel, view, uptime + note.stays)
        panel.alphaValue = rising ? 0 : 1
        panel.setFrame(rising && !GrokBotGlobe.reduceMotion ? frame.offsetBy(dx: 0, dy: -5) : frame, display: true)
        panel.orderFrontRegardless()
        guard rising else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
    }

    private static func clicked(_ view: SootyNoteView) {
        guard showing?.view === view, let click = view.note.click else { return }
        if let next = click() { show(next, rising: false) } else { dropNote() }
    }

    private static func noteRanOut() {
        guard let (panel, view, _) = showing else { return }
        showing = nil
        view.note.ranOut()
        view.note.click = nil
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    /// Gone at once, and what a click would have used is forgotten with it.
    static func dropNote() {
        guard let (panel, view, _) = showing else { return }
        showing = nil
        view.note.click = nil
        panel.orderOut(nil)
    }

    // MARK: Off the line

    private static var aside = SootyStepAside()

    /// Somebody is typing and Sooty could move. Only then is it worth knowing where the line is. Stagnant was put
    /// there on purpose, and fading is enough.
    private static var couldStepAside: Bool {
        isTyping && isVisible && machine.staysVisible && GrokBotSettings.movement != .stagnant && showing == nil && !isGliding
            && !isClickingButton && !isDraggingButton && !isMenuOpen && !glintBusy
    }

    /// Slides off the line being typed on.
    private static func mindLine() {
        guard couldStepAside, let circle = circleOnScreen(), aside.ask(at: uptime, from: circle) else { return }
        let asked = findLine { line in
            guard aside.answered(at: uptime, from: circleOnScreen()), couldStepAside, let line else { return }
            stepAside(off: line)
        }
        if !asked { _ = aside.answered(at: uptime, from: nil) }
    }

    /// Where the line is, in AppKit's coordinates, handed to `answer` later. False when it isn't asked at all:
    /// Glint only asks with Accessibility access it has already, and never asks for it here.
    static func findLine(trusted: (() -> Bool)? = nil, _ answer: @escaping @MainActor (NSRect?) -> Void) -> Bool {
        func checked(_ line: NSRect?) -> NSRect? {
            let screens = test?.screens ?? NSScreen.screens.map(\.frame)
            return line.flatMap { SootyLine.sound($0, on: screens) ? $0 : nil }
        }
        if let made = test {
            test?.lineAsks += 1
            answer(checked(made.caret))
            return true
        }
        guard trusted?() ?? Access.trusted else { return false }
        SootyLine.ask { found in
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            answer(checked(found.map { SootyLine.flipped($0, mainHeight: top) }))
        }
        return true
    }

    private static func stepAside(off line: NSRect) {
        guard let p = panel, let circle = circleOnScreen(), let screen = screen(for: NSPoint(x: circle.midX, y: circle.midY)),
              let spot = SootyLine.off(line: line, circle: circle, visible: screen.visibleFrame, pointer: pointer) else { return }
        aside.slid(at: uptime)
        // It stays until the pointer moves, then follows as ever: nothing pending takes it back, and Halfway
        // doesn't count this as a place it parked.
        idleWork?.cancel(); idleWork = nil
        machine.idleReady()
        parked = nil
        showDistance = min(restDistance, hypot(pointer.x - spot.midX, pointer.y - spot.midY))
        lookAway() // nobody came closer
        float(p, to: panelFrame(for: spot))
    }

    // MARK: Follow

    private static func pulse() {
        guard GrokBotSettings.enabled else { return }
        hearCall()
        let mouse = pointer
        mindTyping(mouse)
        mindScreen(mouse)
        if isVisible, manners.isFaded {
            lookAway() // nothing sets it off, and nothing is saved up for later
            drag = SootyDrag()
        } else if isVisible, let circle = circleOnScreen() {
            let center = NSPoint(x: circle.midX, y: circle.midY)
            // On a call it looks ahead and lets the pointer be, but a click still counts.
            view?.look(at: alone.calling ? center : mouse, center: center)
            view?.setMood(.resolve(pressed: isClickingButton || machine.phase == .suppressed, thinking: Date() < thinkUntil,
                                   distance: alone.calling ? .infinity : hypot(mouse.x - center.x, mouse.y - center.y), was: view?.mood ?? .calm,
                                   parked: restDistance))
            makeRoom(center)
            notice()
        } else {
            lookAway()
            drag = SootyDrag(); view?.lean(nil)
            if stopsAnimating(orderedIn: panel?.isVisible == true, staysVisible: machine.staysVisible) { view?.stopAnimating() }
        }
        mindNote()
        mindLine()
        let moved = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 1.2
        if moved {
            lastMouse = mouse
            lastMove = Date()
            handleMove(mouse)
        }
        // A click on the button holds the mouse button down; never hide or treat that as busy.
        // The context menu also keeps the button still until it closes.
        // Faded, clicks go through it, so a pointer resting there is no reason to stay while Glint is busy.
        if isClickingButton || isMenuOpen || (pointerOnButton(mouse) && !(manners.isFaded && glintBusy)) { return }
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

    /// Fades Sooty while somebody types, and brings it back once the pointer moves.
    private static func mindTyping(_ mouse: NSPoint) {
        let was = manners.isFaded
        manners.pointer(mouse, at: uptime)
        if isVisible, machine.staysVisible {
            manners.keys(at: uptime, free: !isClickingButton && !isDraggingButton && !isMenuOpen, sinceKey: sinceKey)
        }
        if manners.isFaded != was { showFade() }
    }

    /// Gone while something fills the screen and the pointer rests, and back where it was as soon as either ends.
    private static func mindScreen(_ mouse: NSPoint) {
        let full = manners.filled(at: uptime) { fills(test?.presentation ?? NSApp.currentSystemPresentationOptions) }
        if machine.phase == .away {
            if !full { comeHome() }
        } else if full, machine.staysVisible, !glintBusy, !isClickingButton, !isDraggingButton, !isMenuOpen, !pointerOnButton(mouse) {
            machine.leave()
            idleWork?.cancel(); idleWork = nil
            hide(animated: true)
        }
    }

    /// Its middle is on one of these screens. A display can be unplugged while Sooty is away.
    static func stillOn(_ circle: NSRect, _ screens: [NSRect]) -> Bool {
        screens.contains { NSMouseInRect(NSPoint(x: circle.midX, y: circle.midY), $0, false) }
    }

    private static func comeHome() {
        machine.back()
        if glintBusy { machine.busy(); return } // then it's back when Glint is done, as always
        guard let p = panel else { return }
        lookAway() // nobody came closer
        lastMove = Date() // the ordinary rules go on after the usual pause, from where it is
        let screens = test?.screens ?? NSScreen.screens.map(\.frame)
        if stillOn(p.frame.insetBy(dx: pad, dy: pad), screens) { fadeIn(p) } else { reveal(at: pointer, fade: true) }
    }

    /// Seconds since a key last went down anywhere. Needs no permission, and says when, never which.
    private static func sinceKey() -> TimeInterval {
        test?.sinceKey ?? CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
    }

    private static func showFade() {
        guard let p = panel else { return }
        passThrough()
        if manners.isFaded {
            dropNote()
            cancelBlink()
            view?.settleDown()
            fade(p, to: SootyManners.faded, over: SootyManners.fadeOut)
        } else {
            fade(p, to: 1, over: SootyManners.fadeBack)
            scheduleBlink()
        }
    }

    /// Eases the panel to `alpha`, taking over from a fade still under way. With no time it's there at once.
    private static func fade(_ p: NSPanel, to alpha: CGFloat, over time: TimeInterval, then done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = time
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { done() } })
        if time == 0 { p.alphaValue = alpha }
    }

    /// Clicks go to what's underneath while it's on its way, and while it's faded: they're meant for the text.
    private static func passThrough() { panel?.ignoresMouseEvents = isGliding || manners.isFaded }

    /// What Sooty does by itself.
    private static func notice() {
        guard let view else { return }
        if let act = alone.notice(.init(time: clock, mood: view.mood, acting: view.isActing || view.isLeaning, idle: idle(), scene: scene)) { view.play(act) }
    }

    /// Headphones on when a call starts, and off when it ends.
    private static func hearCall() {
        let now = test?.calling ?? onCall
        guard now != alone.calling else { return }
        alone.calling = now
        view?.calling = now
        if now { dropNote() }
        if now, isVisible, !manners.isFaded { view?.lean(nil); view?.play(.call) }
    }
    private static let calls = CallWatch { onCall = $0 }
    private static var onCall = false

    /// Leans out of the way of a window that's dragged past.
    private static func makeRoom(_ middle: NSPoint) {
        guard let view else { return }
        let lean = alone.calling ? nil : drag.look(held(), middle: middle)
        view.lean(lean)
        guard let lean else { return }
        alone.leaned(at: clock)
        if view.isLeaning { view.look(at: NSPoint(x: middle.x + lean.eyes.x * 260, y: middle.y + lean.eyes.y * 260), center: middle) }
    }
    private static var drag = SootyDrag()

    /// Where the window under the pointer is, while the button is held and the pointer moves. macOS tells this without a
    /// permission, and it's only asked during a drag.
    private static func held() -> NSRect? {
        if let test { return test.held }
        guard NSEvent.pressedMouseButtons & 1 == 1, !isClickingButton, !isMenuOpen else { grip = nil; return nil }
        let mouse = pointer
        guard let from = grip else { grip = (mouse, nil, false); return nil }
        if !from.looked {
            guard hypot(mouse.x - from.at.x, mouse.y - from.at.y) > 2 else { return nil }
            grip = (from.at, window(at: mouse), true)
        }
        guard let id = grip?.window, let w = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first else { return nil }
        return frame(w)
    }
    /// Where the button went down, and the window there once the pointer moved.
    private static var grip: (at: NSPoint, window: CGWindowID?, looked: Bool)?

    /// The ordinary window in front at `p`.
    private static func window(at p: NSPoint) -> CGWindowID? {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.first { $0[kCGWindowLayer as String] as? Int == 0 && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0 && frame($0)?.contains(p) == true }?[kCGWindowNumber as String] as? CGWindowID
    }

    private static func frame(_ window: [String: Any]) -> NSRect? {
        guard let b = window[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
        return NSRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height)
    }

    /// Hidden.
    private static func lookAway() { alone.lookAway(at: clock, idle: idle()) }

    /// Seconds since the last key or movement on this Mac, asked once a second.
    private static func idle() -> TimeInterval? {
        guard Date() >= nextIdle else { return nil }
        nextIdle = Date().addingTimeInterval(1)
        if let test { return test.idle }
        return CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
    }
    private static var nextIdle = Date.distantPast

    /// Something fills the screen: an app in full screen, or a slide show, which hides the menu bar and the Dock.
    /// Ones that only hide until the pointer comes don't count.
    static func fills(_ o: NSApplication.PresentationOptions) -> Bool {
        o.contains(.fullScreen) || o.isSuperset(of: [.hideMenuBar, .hideDock])
    }

    private static func scene() -> SootyAlone.Scene {
        if let test { return test.scene }
        let login = CGSessionCopyCurrentDictionary() as? [String: Any]
        if login?["CGSSessionScreenIsLocked"] as? Bool == true || login?[kCGSessionOnConsoleKey as String] as? Bool == false { return .locked }
        return fills(NSApp.currentSystemPresentationOptions) ? .full : .here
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
        // Somebody is there, choosing, so one that's away comes back and waits its turn again.
        if machine.phase == .away { machine.back(); manners.stirred(at: uptime) }
        reveal(at: pointer, fade: false)
    }

    static func cancelBlinkFromView() { cancelBlink() }

    static func resumeBlinkFromView() { scheduleBlink() }

    static func drag(to mouse: NSPoint) {
        guard let p = panel else { return }
        dropNote()
        isDraggingButton = true
        cancelBlink()
        idleWork?.cancel(); idleWork = nil
        let circle = NSRect(x: mouse.x - size / 2, y: mouse.y - size / 2, width: size, height: size)
        let screens = NSScreen.screens.map(\.visibleFrame)
        let fallback = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let origin = GrokBotFollow.clampPinned(circle.origin, size: size, screens: screens, fallback: fallback)
        let at = NSRect(origin: origin, size: NSSize(width: size, height: size))
        p.setFrame(panelFrame(for: at), display: true)
    }

    /// Drop the button where the drag ended. It stays there: a drag switches Movement to Stagnant
    /// and keeps the spot, and says so the one time that changes the setting.
    @discardableResult
    static func finishDrag() -> Bool {
        guard let circle = circleOnScreen() else { return false }
        let center = NSPoint(x: circle.midX, y: circle.midY)
        if let screen = screen(for: center) { rememberPark(cursor: center, screen: screen) }
        if GrokBotSettings.stay(at: circle.origin) {
            if test != nil { test?.said.append(GrokBotSettings.stayHint) } else { Toast.show(GrokBotSettings.stayHint) }
        }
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
    private static func reveal(at mouse: NSPoint, fade animated: Bool) {
        guard GrokBotSettings.enabled, !glintBusy else { return }
        if machine.phase == .waiting { machine.idleReady() }
        if machine.phase == .hidden { machine.enable() }
        guard machine.phase == .shown || machine.phase == .waiting else { return }
        machine.idleReady()
        ensurePanel()
        guard let p = panel, let screen = screen(for: mouse) else { return }
        dropNote()
        stopGlide()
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
        if animated {
            fadeIn(p)
        } else {
            fade(p, to: restingAlpha, over: 0)
            scheduleBlink()
        }
    }

    private static func fadeIn(_ p: NSPanel) {
        if let act = alone.flash(at: clock) { view?.play(act, already: true) }
        (p.contentView as? GrokBotButtonView)?.startAnimating()
        fade(p, to: 0, over: 0)
        p.orderFrontRegardless()
        fade(p, to: restingAlpha, over: SootyManners.fadeBack) { scheduleBlink() }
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
        guard GrokBotSettings.enabled, !glintBusy, !isMenuOpen, !isClickingButton else { return }
        // It holds still beside its note, so the note doesn't run away from the pointer.
        if showing != nil { return }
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
        float(p, to: f)
    }

    /// Takes the panel over to `f`, floating there unless Reduce Motion is on.
    private static func float(_ p: NSPanel, to f: NSRect) {
        if p.frame.equalTo(f) { return }
        if GrokBotGlobe.reduceMotion { p.setFrame(f, display: true); return }
        let dx = f.midX - p.frame.midX, dy = f.midY - p.frame.midY, time = glideTime(hypot(dx, dy))
        (p.contentView as? GrokBotButtonView)?.beginGlide(dx: dx, dy: dy, over: time)
        // The way there can lead right over the pointer, so clicks go to what's underneath until it's there.
        isGliding = true
        passThrough()
        glides += 1
        let mine = glides
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = time
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            p.animator().setFrame(f, display: true)
        }, completionHandler: {
            MainActor.assumeIsolated { if mine == glides { isGliding = false; passThrough() } }
        })
    }

    /// Ends a glide where it is, so it can't carry on over a place set in the meantime.
    private static func stopGlide() {
        guard let p = panel, isGliding else { return }
        glides += 1
        NSAnimationContext.runAnimationGroup { $0.duration = 0; p.animator().setFrame(p.frame, display: true) }
        isGliding = false
        passThrough()
    }

    private static func cancelBlink() {
        blinkWork?.cancel()
        blinkWork = nil
    }

    /// One-shot idle blink. Reschedules itself only while the button stays visible.
    private static func scheduleBlink() {
        cancelBlink()
        guard !GrokBotGlobe.reduceMotion, !manners.isFaded, GrokBotFollow.shouldScheduleBlink(visible: isVisible, busy: glintBusy,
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
        dropNote()
        if isClickingButton || isMenuOpen { return }
        cancelBlink()
        guard let p = panel, p.isVisible else { return }
        // Whatever brings it back, it's whole again then.
        manners.shown()
        passThrough()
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
            fade(p, to: 0, over: 0)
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

    @objc func startAssistant(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let assistant = Assistant(rawValue: raw) else { return }
        GrokBotButton.trigger(assistant)
    }

    @objc func setAssistant(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let assistant = Assistant(rawValue: raw) else { return }
        GrokBotSettings.assistant = assistant
    }

    @objc func setMovement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = GrokBotMovement(rawValue: raw) else { return }
        GrokBotSettings.movement = mode
    }

    @objc func setColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let color = SootyColor(rawValue: raw) else { return }
        GrokBotSettings.color = color
    }

    @objc func setDistance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let distance = GrokBotDistance(rawValue: raw) else { return }
        GrokBotSettings.distance = distance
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
    private var glideFrom: CFTimeInterval = 0
    private var glideUntil: CFTimeInterval = 0
    private var animTimer: Timer?
    private var lastTick: CFTimeInterval = 0
    /// What the moment calls for, and the face it wears: that mood's, or the one an act puts on for a second.
    private(set) var mood = SootyMood.calm
    private(set) var worn = SootyMood.calm
    private var moves = SootyMoves()
    private var sway = SootySway()
    var isActing: Bool { moves.act != nil }
    var isLeaning: Bool { sway.lean != nil }
    var leans: CGPoint { sway.at }
    var eyes: SootyEyes { face.eyes }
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
    /// Both eyes, whenever they aren't simply open.
    private let eyeLayers = [CAShapeLayer(), CAShapeLayer()]
    private let dotLayers = Sooty.dots.map { _ in CALayer() }
    private let strokesLayer = CAShapeLayer()
    /// On a call. The headphones go on a moment later.
    var calling = false {
        didSet {
            guard calling != oldValue else { return }
            phonesAt = CACurrentMediaTime() + 0.2
            if calling { paint() }
            if window?.isVisible == true { startAnimating() } else { phones = calling ? 1 : 0 }
        }
    }
    private let phonesLayer = CALayer()
    /// How far they're on, 0 to 1.
    private(set) var phones: CGFloat = 0
    private var phonesAt: CFTimeInterval = 0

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
        for l in [bodyLayer, coatLayer, phonesLayer] {
            l.bounds = CGRect(origin: .zero, size: frame.size)
            l.position = center
        }
        faceLayers.forEach(bodyLayer.addSublayer)
        eyeLayers.forEach(bodyLayer.addSublayer)
        bodyLayer.addSublayer(phonesLayer)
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
        let starts = GrokBotButton.clickStarts
        toolTip = starts == .grokBot ? "Point and Chat  \(GrokBotSettings.shortcut.display)" : starts?.title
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
        phones = calling ? 1 : 0 // nothing is left to move them there
        glideX = 0
        glideY = 0
        glideUntil = 0
    }

    func beginGlide(dx: CGFloat, dy: CGFloat, over time: TimeInterval) {
        // It stretches by how fast it goes, so a slow float stretches less than the old quick hop.
        let slow = CGFloat(min(1, 0.3 / max(time, 0.01)))
        glideX = dx * slow
        glideY = dy * slow
        glideFrom = CACurrentMediaTime()
        glideUntil = glideFrom + time
        startAnimating()
    }

    /// The face eases into the new mood; a surprise also hops.
    func setMood(_ new: SootyMood, animated: Bool = true, at time: CFTimeInterval = CACurrentMediaTime()) {
        mood = new
        if !new.isIdle { sway.lean = nil }
        if animated { moves.rest(new) } else { moves.stop() }
        wear(wanted, at: time)
        if animated { return }
        moodStart = -.infinity
        place(at: time)
    }

    /// Stops whatever it was doing, for when it fades: no smile, squint, lean or hover.
    func settleDown() {
        pressed = false
        if hovering { setHovering(false) }
        lean(nil)
        setMood(.calm, animated: false)
    }

    /// An act's face, then the one for a window going past, then the mood's.
    private var wanted: SootyMood { moves.worn ?? (sway.lean != nil ? .peek : mood) }

    /// Makes room for a window, or stands up straight again. A click or a thought comes first.
    func lean(_ new: SootyLean?) {
        let new = mood.isIdle ? new : nil
        guard new != sway.lean else { return }
        if new != nil, sway.lean == nil { moves.stop() }
        sway.lean = new
        wear(wanted, at: CACurrentMediaTime())
        startAnimating()
    }

    private func wear(_ new: SootyMood, at time: CFTimeInterval) {
        guard new != worn else { return }
        fromFace = face
        worn = new
        moodStart = time
        if window?.isVisible == true { startAnimating() }
    }

    /// `already`: it starts with the act's face on, for when it only just shows up.
    func play(_ act: SootyAct, already: Bool = false) {
        let now = CACurrentMediaTime()
        moves.play(act, over: mood, at: now)
        guard isActing else { return }
        if already {
            _ = moves.step(to: now)
            wear(wanted, at: -.infinity)
            place(at: now)
        }
        startAnimating()
    }

    private func face(at time: CFTimeInterval) -> SootyFace {
        let t = min(max((time - moodStart) / Sooty.moodDuration, 0), 1)
        return t >= 1 || GrokBotGlobe.reduceMotion ? worn.face : fromFace.mixed(with: worn.face, CGFloat(t * t * (3 - 2 * t)))
    }

    private func hop(at time: CFTimeInterval) -> CGFloat {
        guard worn == .surprised, time < moodStart + Sooty.hopDuration, !GrokBotGlobe.reduceMotion else { return 0 }
        return CGFloat(sin(Double.pi * max(0, time - moodStart) / Sooty.hopDuration)) * 8 * Sooty.unit
    }

    /// Faces straight ahead, neither breathing in nor out.
    func rest(_ lean: SootyLean? = nil, calling: Bool = false) {
        yaw = GrokBotSpring()
        pitch = GrokBotSpring()
        sway = SootySway()
        sway.lean = lean
        while !sway.isStill { sway.step(1 / 30) }
        self.calling = calling
        phones = calling ? 1 : 0
        place(at: 0)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = GrokBotGlobe.clampDt(CGFloat(now - lastTick))
        lastTick = now
        if moves.step(to: now) { blink(duration: GrokBotFollow.idleBlinkDuration) }
        sway.step(dt)
        let goal: CGFloat = calling && now >= phonesAt ? 1 : 0
        phones += (goal - phones) * (GrokBotGlobe.reduceMotion ? 1 : 1 - exp(-dt * 13))
        if abs(goal - phones) < 0.004 { phones = goal }
        wear(wanted, at: now)
        let ahead = moves.act?.facing == true, targetYaw = ahead ? 0 : targetYaw, targetPitch = ahead ? 0 : targetPitch
        yaw.step(toward: targetYaw, dt: dt)
        pitch.step(toward: targetPitch, dt: dt)
        if now >= glideUntil {
            glideX = 0
            glideY = 0
        }
        if glideX == 0, glideY == 0, now > moodStart + Sooty.hopDuration, moves.isStill(at: now), sway.isStill, phones == (calling ? 1 : 0),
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
        // Longest in the middle of the way, where it's fastest.
        let way = min(max((time - glideFrom) / max(glideUntil - glideFrom, 0.001), 0), 1), pull = CGFloat(sin(way * .pi))
        let squash = GrokBotGlobe.squash(yawVelocity: yaw.velocity, pitchVelocity: pitch.velocity,
                                         glideX: glideX * pull, glideY: glideY * pull)
        let fitted = GrokBotGlobe.fittedMotion(hover: hovering, breath: breath.scale, squashX: squash.x * (1 + face.sag * 0.7),
                                               squashY: squash.y * (1 - face.sag), bob: breath.bob + hop(at: time) - face.sag * 26)
        // Squeezed along its own height, then tilted.
        let thin = CATransform3DMakeScale(1 - sway.thin, 1 + sway.thin / 2, 1)
        let tilted = CATransform3DConcat(CATransform3DConcat(thin, CATransform3DMakeRotation(-(face.tilt + sway.roll) * .pi / 180, 0, 0, 1)),
                                         CATransform3DMakeScale(fitted.sx, fitted.sy, 1))
        return CATransform3DConcat(tilted, CATransform3DMakeTranslation(sway.at.x, fitted.bob + moves.rise(at: time) + sway.at.y, 0))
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
        for (i, part) in [parts.left, parts.right].enumerated() {
            let drawn = face.eyes.drawn(part, right: i == 1)
            faceLayers[i].isHidden = drawn != nil
            if drawn != nil || eyeLayers[i].path != nil { eyeLayers[i].path = drawn }
        }
        for (i, dot) in dotLayers.enumerated() {
            dot.opacity = dotOpacity(i, at: time)
            dot.transform = dotScale(i, at: time)
        }
        phonesLayer.isHidden = phones == 0
        phonesLayer.opacity = Float(min(1, phones * 1.6))
        phonesLayer.transform = CATransform3DMakeTranslation(0, 7 * (1 - phones), 0) // from just above, which is all the room there is
        strokesLayer.opacity = Float(face.strokes * (1 - phones)) // they'd poke out from behind the headband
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
        guard worn == .thinking else { return }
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
        if calling {
            phonesLayer.contentsScale = scale
            phonesLayer.contents = NSImage(size: bounds.size, flipped: true) { rect in
                guard let g = NSGraphicsContext.current?.cgContext else { return false }
                g.translateBy(x: rect.midX, y: rect.midY)
                SootyPhones.draw(in: g)
                return true
            }.layerContents(forContentsScale: scale)
        }
        faceLayers.forEach { $0.backgroundColor = color.face.cgColor }
        eyeLayers.forEach { $0.fillColor = color.face.cgColor }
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
        GrokBotButton.dropNote()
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

        log("keeps moving while it fades in ok=\(!GrokBotButton.stopsAnimating(orderedIn: true, staysVisible: true) && GrokBotButton.stopsAnimating(orderedIn: false, staysVisible: true) && GrokBotButton.stopsAnimating(orderedIn: true, staysVisible: false))")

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

        // Every distance: the exact gap in the open, and at every edge fully on screen without covering the pointer.
        let gaps: [GrokBotDistance: CGFloat] = [.close: 12, .normal: 30, .far: 60, .farthest: 100]
        for d in GrokBotDistance.allCases {
            GrokBotSettings.d.set(d.rawValue, forKey: "grok.distance")
            let open = GrokBotButton.circleFrame(cursor: mid, visible: visible)
            let gapOK = open.minX - mid.x == gaps[d] && mid.y - open.maxY == gaps[d]
            let edges = [2, 720, 1438].flatMap { x in [2, 450, 898].map { NSPoint(x: x, y: $0) } }
            let edgesOK = edges.allSatisfy { c in
                let r = GrokBotButton.circleFrame(cursor: c, visible: visible)
                return visible.contains(r) && !r.insetBy(dx: -1, dy: -1).contains(c)
            }
            let rest = GrokBotButton.restDistance
            func feels(_ at: CGFloat, _ was: SootyMood) -> SootyMood {
                .resolve(pressed: false, thinking: false, distance: at, was: was, parked: rest)
            }
            let moodOK = feels(rest, .calm) == .calm && feels(rest, .curious) == .calm && feels(32, .calm) == .curious
            log("distance \(d.rawValue) ok=\(gapOK && edgesOK && moodOK) gap=\(Int(open.minX - mid.x)) edges=\(edgesOK) mood=\(moodOK) rest=\(Int(rest))")
        }
        GrokBotSettings.d.set("sideways", forKey: "grok.distance")
        let unknownOK = GrokBotSettings.distance == .normal
        GrokBotSettings.d.removeObject(forKey: "grok.distance")
        log("distance default ok=\(unknownOK && GrokBotSettings.distance == .normal && GrokBotButton.offset == 30)")
        GrokBotSettings.d.set(GrokBotMovement.stagnant.rawValue, forKey: "grok.movement")
        log("distance stagnant mood ok=\(GrokBotButton.restDistance == .infinity)")
        let parkedTitles = GrokBotButton.makeContextMenu(available: [.grokBot]).items.map(\.title)
        log("menu stagnant has no distance ok=\(!parkedTitles.contains("Distance") && parkedTitles.contains("Movement"))")
        var stays: [Bool] = []
        for mode in [GrokBotMovement.following, .halfway] {
            GrokBotSettings.d.set(mode.rawValue, forKey: "grok.movement")
            let first = GrokBotSettings.stay(at: NSPoint(x: 321, y: 123)), again = GrokBotSettings.stay(at: NSPoint(x: 400, y: 200))
            stays.append(first && !again && GrokBotSettings.movement == .stagnant && GrokBotSettings.pinnedOrigin == NSPoint(x: 400, y: 200))
        }
        log("a drag makes it stay ok=\(stays == [true, true])")
        GrokBotSettings.pinnedOrigin = nil
        GrokBotSettings.d.removeObject(forKey: "grok.movement")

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
        GrokBotSettings.d.set(GrokBotDistance.far.rawValue, forKey: "grok.distance")
        let menu = GrokBotButton.makeContextMenu(available: [.grokBot])
        let items = menu.items
        func title(_ i: Int) -> String { items.indices.contains(i) ? items[i].title : "<missing>" }
        func isSep(_ i: Int) -> Bool { items.indices.contains(i) && items[i].isSeparatorItem }
        let slotsOK = items.count == 12
            && title(0) == "Point and Chat"
            && isSep(1)
            && title(2) == "Movement" && items[2].submenu != nil
            && title(3) == "Distance" && items[3].submenu != nil
            && title(4) == "Follow Delay" && items[4].submenu != nil
            && title(5) == "Color" && items[5].submenu != nil
            && isSep(6)
            && title(7) == "Open Grok Bot"
            && title(8) == "Settings..."
            && title(9) == "Hide from Desktop"
            && isSep(10)
            && title(11) == "Quit Glint"
        let movementItems = items.indices.contains(2) ? (items[2].submenu?.items ?? []) : []
        let movementTitles = movementItems.map(\.title)
        let movementOn = movementItems.filter { $0.state == .on }.map(\.title)
        let movementOK = movementTitles == ["Following", "Halfway", "Stagnant"] && movementOn == ["Halfway"]
        let distanceItems = items.indices.contains(3) ? (items[3].submenu?.items ?? []) : []
        let distanceTitles = distanceItems.map(\.title)
        let distanceOn = distanceItems.filter { $0.state == .on }.map(\.title)
        let distanceOK = distanceTitles == ["Close", "Normal", "Far", "Farthest"] && distanceOn == ["Far"]
        let delayItems = items.indices.contains(4) ? (items[4].submenu?.items ?? []) : []
        let delayTitles = delayItems.map(\.title)
        let delayOn = delayItems.filter { $0.state == .on }.map(\.title)
        let delayOK = delayTitles == GrokBotSettings.delayChoices.map(\.1) && delayOn == ["1.0 s"]
        let colorItems = items.indices.contains(5) ? (items[5].submenu?.items ?? []) : []
        let colorOK = colorItems.map(\.title) == ["Cream", "Black", "Amber", "Sky"]
            && colorItems.filter { $0.state == .on }.map(\.title) == [GrokBotSettings.defaultColor.title]
            && colorItems.allSatisfy { $0.image != nil }
        let live = GrokBotSettings.shortcut
        let point = items.first
        let badge = point.map { GrokBotButton.menuShortcutBadge($0) } ?? ""
        let shortcutOK = point?.title == "Point and Chat" && badge == live.display
        let settingsKeyOK = items.indices.contains(8)
            && items[8].keyEquivalent == ","
            && items[8].keyEquivalentModifierMask == .command
        // Picking one from the menu is what saves it.
        if let close = distanceItems.first { GrokBotContextMenu.shared.setDistance(close) }
        let distancePickOK = GrokBotSettings.distance == .close
        GrokBotSettings.d.removeObject(forKey: "grok.distance")
        let menuOK = slotsOK && movementOK && distanceOK && distancePickOK && delayOK && colorOK && shortcutOK && settingsKeyOK
        log("menu slots=\(items.count) titles=\(items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: "|")) slotsOK=\(slotsOK)")
        log("menu movement=\(movementTitles.joined(separator: ",")) on=\(movementOn.joined(separator: ",")) ok=\(movementOK)")
        log("menu distance=\(distanceTitles.joined(separator: ",")) on=\(distanceOn.joined(separator: ",")) ok=\(distanceOK) pick ok=\(distancePickOK)")
        log("menu delay=\(delayTitles.joined(separator: ",")) on=\(delayOn.joined(separator: ",")) ok=\(delayOK)")
        log("menu color=\(colorItems.map(\.title).joined(separator: ",")) ok=\(colorOK)")
        log("menu shortcut live=\(live.display) badge=\(badge) ok=\(shortcutOK) settingsComma=\(settingsKeyOK)")
        log("menu structure ok=\(menuOK)")

        // Who sits at the top, who is checked under Click Starts, and what is left out, for every mix of
        // installed assistants. nil means there is nothing to choose between, so no Click Starts.
        let g = "Point and Chat", y = "Skydive"
        let mixes: [(name: String, available: [Assistant], saved: Assistant, top: [String], choices: [String]?, on: String)] = [
            ("grok", [.grokBot], .grokBot, [g], nil, ""),
            ("skydive", [.skydive], .grokBot, [y], nil, ""),
            ("none", [], .grokBot, [], nil, ""),
            ("grok+skydive", [.grokBot, .skydive], .grokBot, [y], [g, y], g),
            ("grok+skydive, skydive first", [.grokBot, .skydive], .skydive, [g], [g, y], y),
        ]
        for mix in mixes {
            GrokBotSettings.d.set(mix.saved.rawValue, forKey: "grok.assistant")
            let items = GrokBotButton.makeContextMenu(available: mix.available).items
            let titles = items.map { $0.isSeparatorItem ? "-" : $0.title }
            let want = mix.top + (mix.top.isEmpty ? [] : ["-"]) + (mix.choices == nil ? [] : ["Click Starts"])
                + ["Movement", "Distance", "Follow Delay", "Color", "-"] + (mix.available.contains(.grokBot) ? ["Open Grok Bot"] : [])
                + ["Settings...", "Hide from Desktop", "-", "Quit Glint"]
            let choices = items.first { $0.title == "Click Starts" }?.submenu?.items
            let on = choices?.filter { $0.state == .on }.map(\.title) ?? []
            // Only Point and Chat has a shortcut to show, and it shows it wherever it is listed.
            let badges = items.prefix(mix.top.count).allSatisfy {
                $0.title == g ? GrokBotButton.menuShortcutBadge($0) == live.display : $0.keyEquivalent.isEmpty
            }
            let ok = titles == want && choices?.map(\.title) == mix.choices && on == (mix.on.isEmpty ? [] : [mix.on]) && badges
            log("menu mix \(mix.name) ok=\(ok) titles=\(titles.joined(separator: "|")) on=\(on.joined(separator: ",")) badges=\(badges)")
        }
        GrokBotSettings.d.removeObject(forKey: "grok.assistant")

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

        let unseen = GrokBotButtonView(frame: NSRect(x: 0, y: 0, width: GrokBotButton.panelSize, height: GrokBotButton.panelSize))
        unseen.calling = true
        let on = unseen.phones == 1
        unseen.calling = false
        log("hidden headphones follow the call ok=\(on && unseen.phones == 0)")

        let times = [0, 100, 500, 900, 3000].map { GrokBotButton.glideTime($0) }
        let timesOK = times == times.sorted() && abs(times[0] - 0.35) < 0.001 && times[1] < 0.45 && times[3] < 0.8 && times[4] == 0.8
        log("glide time ok=\(timesOK) \(times.map { String(format: "%.2f", $0) }.joined(separator: " "))")

        let fitted = GrokBotGlobe.fittedMotion(hover: true, breath: 1.015, squashX: 1.06, squashY: 0.94, bob: 1.6)
        let fittedExtent = GrokBotGlobe.radius * max(fitted.sx, fitted.sy) + abs(fitted.bob) + GrokBotGlobe.shadowExtent
        let fittedOK = fittedExtent <= GrokBotGlobe.radius + 16 - 0.3
        log("globe pad fit=\(fittedOK) extent=\(String(format: "%.2f", fittedExtent)) limit=\(String(format: "%.2f", GrokBotGlobe.radius + 16))")
        Task { @MainActor in
            if !CommandLine.arguments.contains("--off-screen") { await onScreen(log) }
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
            await wait(0.7)
            let onTheWay = GrokBotButton.isGliding
            await wait(0.9)
            let crossed = GrokBotButton.circleOnScreen(), there = !GrokBotButton.isGliding
            log("on screen \(mode.rawValue) cross ok=\(GrokBotButton.isVisible && there && onTheWay == (mode != .stagnant) && (mode == .stagnant ? crossed == after : crossed != after)) clicksThrough=\(onTheWay) there=\(there)")
        }
        for mode in [GrokBotMovement.following, .halfway] {
            GrokBotButton.stop()
            GrokBotSettings.d.set(mode.rawValue, forKey: "grok.movement")
            GrokBotSettings.pinnedOrigin = nil
            GrokBotButton.test = GrokBotTestInput(pointer: point(0.2, 0.5))
            GrokBotButton.start()
            await wait(0.6)
            let drop = point(0.5, 0.3)
            GrokBotButton.drag(to: drop)
            await wait(0.1)
            GrokBotButton.finishDrag()
            let dropped = GrokBotButton.circleOnScreen()
            GrokBotButton.test?.pointer = point(0.8, 0.7)
            await wait(1.8)
            let later = GrokBotButton.circleOnScreen()
            let placed = dropped.map { abs($0.midX - drop.x) < 2 && abs($0.midY - drop.y) < 2 } == true
            let told = GrokBotButton.test?.said == [GrokBotSettings.stayHint]
            log("on screen \(mode.rawValue) drag stays ok=\(placed && later == dropped && GrokBotSettings.movement == .stagnant && GrokBotSettings.pinnedOrigin == dropped?.origin && told && GrokBotButton.isVisible) placed=\(placed) told=\(told)")
        }
        for mode in GrokBotMovement.allCases {
            GrokBotButton.stop()
            GrokBotSettings.d.removeObject(forKey: "grok.distance")
            GrokBotSettings.d.set(mode.rawValue, forKey: "grok.movement")
            GrokBotSettings.pinnedOrigin = nil
            let at = point(0.4, 0.5)
            GrokBotButton.test = GrokBotTestInput(pointer: at)
            GrokBotButton.start()
            await wait(0.3)
            let home = GrokBotButton.circleOnScreen()
            var seen: [String] = [], ok = home != nil
            for d in [GrokBotDistance.close, .far, .farthest, .normal] {
                GrokBotSettings.distance = d
                await wait(0.2)
                guard let c = GrokBotButton.circleOnScreen() else { ok = false; continue }
                let gap = c.minX - at.x, drop = at.y - c.maxY
                ok = ok && GrokBotButton.mood == .calm
                    && (mode == .stagnant ? c == home : abs(gap - d.points) < 0.5 && abs(drop - d.points) < 0.5)
                seen.append("\(d.rawValue):\(Int(gap)):\(GrokBotButton.mood?.rawValue ?? "none")")
            }
            log("on screen \(mode.rawValue) distance ok=\(ok) \(seen.joined(separator: " "))")
        }
        GrokBotSettings.d.removeObject(forKey: "grok.distance")
        GrokBotButton.stop()
        GrokBotSettings.d.set(GrokBotMovement.stagnant.rawValue, forKey: "grok.movement")
        GrokBotSettings.pinnedOrigin = nil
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

        // One click starts one thing: the default, or whatever the menu picked.
        func menuItem(_ title: String, in items: [NSMenuItem]? = nil) -> NSMenuItem? {
            (items ?? GrokBotButton.makeContextMenu().items).first { $0.title == title }
        }
        func pick(_ item: NSMenuItem?) { if let item, let action = item.action { NSApp.sendAction(action, to: item.target, from: item) } }
        func started() -> [Assistant] { GrokBotButton.test?.started ?? [] }
        GrokBotButton.test?.available = [.grokBot, .skydive]
        GrokBotButton.test?.started = []
        let tipBefore = GrokBotButton.tip ?? ""
        pick(menuItem("Skydive", in: menuItem("Click Starts")?.submenu?.items))
        let tipAfter = GrokBotButton.tip ?? ""
        log("on screen click starts pick ok=\(GrokBotSettings.assistant == .skydive && started().isEmpty) tip ok=\(tipBefore.hasPrefix("Point and Chat  ") && tipAfter == "Skydive")")
        GrokBotButton.trigger()
        await wait(0.2)
        GrokBotButton.trigger()
        await wait(0.2)
        log("on screen double-click starts once ok=\(started() == [.skydive]) started=\(started().map(\.rawValue))")
        await wait(1.4)
        GrokBotButton.test?.started = []
        pick(menuItem("Point and Chat"))
        await wait(0.2)
        log("on screen menu starts the other ok=\(started() == [.grokBot] && GrokBotSettings.assistant == .skydive) started=\(started().map(\.rawValue))")
        await wait(1.4)
        GrokBotButton.test?.started = []
        GrokBotButton.test?.available = [.grokBot]
        GrokBotButton.trigger()
        await wait(0.2)
        log("on screen missing default ok=\(started() == [.grokBot] && GrokBotSettings.assistant == .skydive) started=\(started().map(\.rawValue))")
        await wait(1.4)
        GrokBotButton.test?.started = []
        GrokBotButton.test?.available = []
        GrokBotButton.trigger()
        await wait(0.5)
        log("on screen nothing installed ok=\(started().isEmpty && GrokBotButton.test?.said.count == 1 && GrokBotButton.isVisible) said=\(GrokBotButton.test?.said ?? [])")
        GrokBotSettings.d.removeObject(forKey: "grok.assistant")
        GrokBotButton.test?.available = [.grokBot]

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
            let r = GrokBotButton.circleFrame(cursor: p, visible: area, offset: GrokBotDistance.normal.points)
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
            func glide(_ p: NSPoint, _ q: NSPoint) -> Double { GrokBotButton.glideTime(hypot(q.x - p.x, q.y - p.y)) }
            var globe = mix(spot(a), spot(b), ramp(t, 1.9, glide(a, b)))
            globe = mix(globe, spot(c), ramp(t, 4.0, glide(b, c)))
            if t > click + 0.5 { globe = mix(spot(onGlobe), spot(a), ramp(t, 8.7, glide(onGlobe, a))) }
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
