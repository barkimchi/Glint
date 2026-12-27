import AppKit

/// When Sooty steps back. No windows and no clock of its own, so the tests can type.
struct SootyManners {
    /// Somebody typing: the next look is at most this far from the last.
    static let keyEvery: TimeInterval = 0.2
    /// Two moments further apart than this are two keys.
    static let newKey: TimeInterval = 0.05
    /// A streak of typing ends when this long passes without a key.
    static let streakGap: TimeInterval = 1.5
    /// One key, or a shortcut, is nothing to get out of the way of: a streak is this old and this long first.
    static let streakAge: TimeInterval = 1, streakKeys = 4
    /// Still typing this soon after a key.
    static let typingFor: TimeInterval = 0.6
    /// The pointer has to lie still this long, or somebody is busy with the mouse as well.
    static let pointerStill: TimeInterval = 1

    /// What's left of Sooty while it's faded, and how long that takes each way.
    static let faded: CGFloat = 0.13
    static let fadeOut: TimeInterval = 0.25, fadeBack: TimeInterval = 0.16

    /// The pointer has to rest this long before something filling the screen counts.
    static let screenStill: TimeInterval = 3
    /// The screen is asked about this often at most.
    static let screenEvery: TimeInterval = 1

    /// Stays on through a pause to think, until the pointer moves.
    private(set) var isFaded = false

    private var spot: NSPoint?, movedAt: TimeInterval = 0
    private var asked: TimeInterval?
    private var looked: TimeInterval?, full = false
    /// The first and the latest key of the streak, and how many were seen.
    private var first: TimeInterval = 0, last: TimeInterval?, count = 0

    /// Where the pointer is. True when it moved, by the same 1.2 points as everywhere else.
    @discardableResult
    mutating func pointer(_ p: NSPoint, at now: TimeInterval) -> Bool {
        movedAt = min(movedAt, now) // a clock set back
        if let spot, hypot(p.x - spot.x, p.y - spot.y) <= 1.2 { return false }
        spot = p; movedAt = now; isFaded = false
        return true
    }

    /// Looks for typing while Sooty shows. `sinceKey` says when the last key went down, never which, and is only asked now
    /// and then. `free` is false while Sooty is held or its menu is open.
    mutating func keys(at now: TimeInterval, free: Bool, sinceKey: () -> TimeInterval) {
        if asked.map({ now < $0 || now - $0 >= Self.keyEvery - 0.001 }) ?? true {
            asked = now
            if let last, last > now { self.last = nil } // a clock set back
            let since = sinceKey(), key = now - since
            if since < Self.streakGap, last.map({ key - $0 > Self.newKey }) ?? true {
                if last.map({ key - $0 >= Self.streakGap }) ?? true { first = key; count = 0 }
                count += 1; last = key
            }
        }
        if free, isTyping(at: now), now - movedAt >= Self.pointerStill { isFaded = true }
    }

    /// Somebody is typing right now: a streak that counts, and a key a moment ago.
    func isTyping(at now: TimeInterval) -> Bool {
        guard let last, count >= Self.streakKeys, now - first >= Self.streakAge else { return false }
        return now >= last && now - last < Self.typingFor
    }

    /// True while something fills the screen and the pointer has been resting. `ask` is how the screen is now, and is
    /// only asked once the pointer rests.
    mutating func filled(at now: TimeInterval, ask: () -> Bool) -> Bool {
        guard now - movedAt >= Self.screenStill else { full = false; return false }
        if looked.map({ now < $0 || now - $0 >= Self.screenEvery - 0.001 }) ?? true {
            looked = now
            full = ask()
        }
        return full
    }

    /// Somebody is there, though the pointer hasn't moved: the rest starts over.
    mutating func stirred(at now: TimeInterval) { movedAt = now; full = false }

    /// Sooty was hidden, or is on its way back for a reason of its own.
    mutating func shown() { isFaded = false }
}
