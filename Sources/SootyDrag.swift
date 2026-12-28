import AppKit

/// How Sooty makes room for a window that's dragged past.
struct SootyLean: Equatable {
    /// How far the body moves, in points, y up.
    var to: CGPoint
    /// How much it squeezes, 0 to 1.
    var thin: CGFloat
    /// Which way it looks, one point long.
    var eyes: CGPoint
}

/// Tells a window that's dragged past Sooty from one that's only clicked, resized or read. No windows of its own and no
/// clock, so the tests can pull one past by number.
struct SootyDrag {
    /// From Sooty's middle to the window: closer than the first, it makes room, and past the second it stops.
    static let close: CGFloat = 118, past: CGFloat = 160

    private var last: CGRect?, moving = false, makesRoom = false

    /// One look at the window the pointer holds, nil without one. Everything in the same coordinates, y up.
    mutating func look(_ window: CGRect?, middle: CGPoint) -> SootyLean? {
        guard let window else { self = SootyDrag(); return nil }
        // Only a drag moves a window and leaves its size alone.
        if let last { moving = window.size == last.size && (moving || window.origin != last.origin) }
        last = window
        let near = CGPoint(x: min(max(middle.x, window.minX), window.maxX), y: min(max(middle.y, window.minY), window.maxY))
        let far = hypot(near.x - middle.x, near.y - middle.y)
        makesRoom = moving && far < (makesRoom ? Self.past : Self.close)
        guard makesRoom else { return nil }
        // One that's under Sooty pushes from its own middle.
        let from = far < 1 ? CGPoint(x: window.midX, y: window.midY) : near
        let dx = from.x - middle.x, dy = from.y - middle.y, d = max(hypot(dx, dy), 0.001), much = min(max(1 - (far - 30) / 95, 0), 1)
        let eyes = CGPoint(x: dx / d, y: dy / d)
        return SootyLean(to: CGPoint(x: -eyes.x * SootySway.most * much, y: -eyes.y * SootySway.most * much), thin: 0.15 * much, eyes: eyes)
    }
}

/// Sooty's body on a loose spring: it gives way, and swings back when the window is gone.
struct SootySway {
    /// There's no room in its window for more.
    static let most: CGFloat = 8
    private static let pull: CGFloat = 130, drag: CGFloat = 19, soft: CGFloat = 14

    var lean: SootyLean?
    /// Where the body is now, in points, y up, and how much it's squeezed.
    private(set) var at = CGPoint.zero, thin: CGFloat = 0
    private var speed = CGPoint.zero

    /// Degrees, clockwise.
    var roll: CGFloat { at.x * 1.1 }

    private var goal: (at: CGPoint, thin: CGFloat) { GrokBotGlobe.reduceMotion ? (.zero, 0) : (lean?.to ?? .zero, lean?.thin ?? 0) }

    /// As good as there, so the timer can stop.
    var isStill: Bool {
        hypot(at.x - goal.at.x, at.y - goal.at.y) < 0.05 && hypot(speed.x, speed.y) < 0.5 && abs(thin - goal.thin) < 0.002
    }

    mutating func step(_ dt: CGFloat) {
        let goal = goal
        if GrokBotGlobe.reduceMotion { at = .zero; speed = .zero; thin = 0; return }
        let whole = GrokBotGlobe.clampDt(dt)
        thin += (goal.thin - thin) * (1 - exp(-whole * Self.soft))
        var left = whole
        while left > 1e-6 {
            let h = min(left, 1 / 240)
            left -= h
            speed.x += ((goal.at.x - at.x) * Self.pull - speed.x * Self.drag) * h
            speed.y += ((goal.at.y - at.y) * Self.pull - speed.y * Self.drag) * h
            at.x += speed.x * h; at.y += speed.y * h
            let far = hypot(at.x, at.y)
            if far > Self.most { at.x *= Self.most / far; at.y *= Self.most / far }
        }
        if isStill { at = goal.at; speed = .zero; thin = goal.thin }
    }
}
