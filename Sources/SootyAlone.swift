import AppKit

/// What Sooty does by itself. No windows and no clock, so the tests can walk through a day.
struct SootyAlone {
    /// What Glint sees, 20 times a second while Sooty shows.
    struct Seen {
        var time: TimeInterval
        var mood = SootyMood.calm
        /// Something else is still going on.
        var acting = false
        /// Seconds since the last key or movement, now and then.
        var idle: TimeInterval?
        /// What's on the screen, asked only when it matters.
        var scene: () -> Scene = { .here }
    }
    /// `locked`: nobody can see Sooty yet. `full`: something fills the screen, and it's no time for a hop.
    enum Scene { case here, locked, full }

    /// Close for this long before it smiles, so a pointer on its way past doesn't count, and then not for ten minutes.
    static let smileAfter: TimeInterval = 0.38, smileEvery: TimeInterval = 600
    /// Away for this long before it's worth a welcome.
    static let awayFor: TimeInterval = 300

    private var was: SootyMood?
    private var cameClose: TimeInterval?
    private var smiled: TimeInterval?
    /// The last time anybody typed or moved the pointer.
    private var touched: TimeInterval?
    /// A screenshot it hasn't squinted at yet, and the last one it did.
    private var shot: TimeInterval?, flashed: TimeInterval?
    /// How many squints it has started.
    private(set) var squints = 0
    /// The last time it made room for a window.
    private var leaned: TimeInterval?
    /// On a call it keeps to itself, and saves nothing up for afterwards.
    var calling = false

    /// One look around. Gives back what Sooty does about it.
    mutating func notice(_ s: Seen) -> SootyAct? {
        if calling { lookAway(); touched = s.time; return nil } // whoever talks is there, even without touching anything
        if s.mood != .curious { cameClose = nil } else if was == .calm { cameClose = s.time }
        was = s.mood
        if s.acting { cameClose = nil }
        if let act = flash(at: s.time) { cameClose = nil; return act }
        if isBack(s), !s.acting {
            smiled = s.time; cameClose = nil
            return .back
        }
        if let since = cameClose, s.time - since >= Self.smileAfter {
            cameClose = nil
            // The pointer that just let go of a window isn't a visit.
            if recent(leaned, within: 3, at: s.time) { return nil }
            if !recent(smiled, within: Self.smileEvery, at: s.time) { smiled = s.time; return .near }
        }
        return nil
    }

    /// It makes room for a window right now.
    mutating func leaned(at time: TimeInterval) { leaned = time }

    /// Glint took a screenshot.
    mutating func snapped(at time: TimeInterval) { if !calling { shot = time } }

    /// What a screenshot just now does to it.
    mutating func flash(at time: TimeInterval) -> SootyAct? {
        guard let then = shot else { return nil }
        shot = nil
        guard recent(then, within: 3, at: time) else { return nil }
        defer { flashed = time; squints += 1 }
        return recent(flashed, within: Self.smileEvery, at: time) ? .flashAgain : .flash
    }

    /// Sooty is hidden. Whoever is there when it's back didn't just come closer.
    mutating func lookAway(at time: TimeInterval = 0, idle: TimeInterval? = nil) {
        was = nil; cameClose = nil
        if let idle, idle < 2 { touched = time - idle }
    }

    private mutating func isBack(_ s: Seen) -> Bool {
        guard let idle = s.idle, idle < 2 else { return false }
        let away = touched.map { s.time - $0 >= Self.awayFor } ?? false, scene = away ? s.scene() : .here
        if scene == .locked { return false } // the password goes in first
        touched = s.time - idle
        return away && scene == .here
    }

    /// A time still ahead isn't recent: somebody set the clock back.
    private func recent(_ then: TimeInterval?, within: TimeInterval, at now: TimeInterval) -> Bool {
        then.map { now >= $0 && now - $0 < within } ?? false
    }
}
