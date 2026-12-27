import AppKit
import ApplicationServices

/// Where the line being typed on is, so Sooty can get off it. All that is asked of other apps for this is here,
/// and only of the app in front: which of its elements has the keyboard, where its cursor is, and where on the
/// screen that is. Never a word of what's in it, and nothing about it is logged.
enum SootyLine {
    /// Sooty moves when the line comes this close to its circle, and ends up this clear of it.
    static let near: CGFloat = 14, clear: CGFloat = 16
    /// Anything taller is a picked block of text or a whole field, not a line.
    static let tallest: CGFloat = 200
    /// An app that doesn't answer in this long is left alone.
    private static let timeout: Float = 0.1

    /// How often other apps were asked, for the self-test.
    @MainActor private(set) static var questions = 0
    private static let queue = DispatchQueue(label: "glint.sooty.line", qos: .userInitiated)

    /// The app to ask: the one in front, unless there's none or it's Glint.
    static func other(_ front: pid_t?, me: pid_t) -> pid_t? { front == me ? nil : front }

    /// Asks the app in front, away from the main thread, so a stuck app can't freeze Glint. The answer is as
    /// accessibility gives it, measured down from the top of the main screen. With no other app in front it's nil
    /// at once. Only call this with access already given.
    @MainActor
    static func ask(_ answer: @escaping @MainActor (CGRect?) -> Void) {
        guard let pid = other(NSWorkspace.shared.frontmostApplication?.processIdentifier, me: getpid()) else { answer(nil); return }
        questions += 1
        queue.async {
            let found = caret(pid)
            DispatchQueue.main.async { MainActor.assumeIsolated { answer(found) } }
        }
    }

    /// The timeout is set on these two elements only, so the rest of Glint keeps its own.
    private static func caret(_ pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        var value: CFTypeRef?, selected = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &selected) else { return nil }
        return bounds(of: selected) { range in
            var range = range, found: CFTypeRef?, rect = CGRect.zero
            guard let asked = AXValueCreate(.cfRange, &range),
                  AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, asked, &found) == .success,
                  let found, CFGetTypeID(found) == AXValueGetTypeID(),
                  AXValueGetValue(found as! AXValue, .cgRect, &rect) else { return nil }
            return rect
        }
    }

    /// The place of what's selected, or of the cursor. Some apps give a bare cursor no height, so then it's the
    /// place of the character before it.
    static func bounds(of selected: CFRange, _ ask: (CFRange) -> CGRect?) -> CGRect? {
        if let r = ask(selected), r.height > 0 { return r }
        guard selected.length == 0, selected.location > 0 else { return nil }
        return ask(CFRange(location: selected.location - 1, length: 1))
    }

    /// From accessibility's top-left origin on the main screen to AppKit's bottom-left one.
    static func flipped(_ r: CGRect, mainHeight: CGFloat) -> NSRect {
        NSRect(x: r.origin.x, y: mainHeight - r.origin.y - r.size.height, width: r.size.width, height: r.size.height)
    }

    /// Something that can be a line: some height but not too much, and on a screen. A cursor has no width.
    static func sound(_ r: NSRect, on screens: [NSRect]) -> Bool {
        guard [r.origin.x, r.origin.y, r.size.width, r.size.height].allSatisfy(\.isFinite),
              r.size.height > 0, r.size.height <= tallest else { return false }
        return screens.contains { r.minX <= $0.maxX && r.maxX >= $0.minX && r.minY < $0.maxY && r.maxY > $0.minY }
    }

    /// Where Sooty's circle goes to be off the line: straight down below it, or above when there's no room below.
    /// Nil when the line isn't near, or when neither place is inside `visible` and clear of the pointer.
    static func off(line: NSRect, circle: NSRect, visible: NSRect, pointer: NSPoint) -> NSRect? {
        let radius = circle.width / 2
        let across = max(line.minX - circle.midX, circle.midX - line.maxX, 0)
        let along = max(line.minY - circle.midY, circle.midY - line.maxY, 0)
        guard hypot(across, along) <= radius + near else { return nil }
        let x = min(max(circle.minX, visible.minX), visible.maxX - circle.width)
        return [line.minY - clear - circle.height, line.maxY + clear].lazy
            .map { NSRect(x: x, y: $0, width: circle.width, height: circle.height) }
            .first { visible.contains($0) && hypot(pointer.x - $0.midX, pointer.y - $0.midY) > radius + 3 }
    }
}

/// When to ask where the line is, and whether an answer still counts. No clock of its own.
struct SootyStepAside {
    /// Asked this often at most.
    static let every: TimeInterval = 0.25
    /// An answer that took longer than this is about a moment that's gone.
    static let tooLate: TimeInterval = 0.5
    /// And Sooty slides this often at most, so it doesn't hop down the page line by line.
    static let slideEvery: TimeInterval = 2

    /// The question under way: when it was asked, and where Sooty was.
    private var waiting: (at: TimeInterval, circle: NSRect)?
    private var asked: TimeInterval?, slid: TimeInterval?

    /// True when it's time to ask. Only one question is under way at a time.
    mutating func ask(at now: TimeInterval, from circle: NSRect) -> Bool {
        // A time still ahead isn't recent: the clock was set back.
        func recent(_ then: TimeInterval?, _ within: TimeInterval) -> Bool {
            then.map { now >= $0 && now - $0 < within - 0.001 } ?? false
        }
        guard waiting == nil, !recent(asked, Self.every), !recent(slid, Self.slideEvery) else { return false }
        asked = now
        waiting = (now, circle)
        return true
    }

    /// The answer came. True when it's still worth something: in time, and Sooty is where it was.
    mutating func answered(at now: TimeInterval, from circle: NSRect?) -> Bool {
        defer { waiting = nil }
        guard let waiting else { return false }
        return now - waiting.at <= Self.tooLate && circle == waiting.circle
    }

    mutating func slid(at now: TimeInterval) { slid = now }
}
