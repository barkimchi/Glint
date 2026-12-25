import AppKit

/// A few things Sooty does in a row, each at its own second.
struct SootyAct: Equatable {
    enum Step: Equatable {
        case wear(SootyMood), blink
        /// Points up, and points down.
        case hop(CGFloat), nod(CGFloat)
        /// Back to the face the moment calls for.
        case end
    }
    struct Cue: Equatable {
        var at: TimeInterval, step: Step
        init(_ at: TimeInterval, _ step: Step) { self.at = at; self.step = step }
    }

    var cues: [Cue]
    /// The moods it plays over. Any other one ends it: a click never waits for a smile.
    var over: [SootyMood] = [.calm]
    /// Looks straight ahead meanwhile, at the person.
    var facing = false

    /// Somebody comes close.
    static let near = SootyAct(cues: [.init(0, .wear(.pleased)), .init(1.12, .end)], over: [.calm, .curious])
    /// They're back: one small hop, and a smile.
    static let back = SootyAct(cues: [.init(0, .wear(.curious)), .init(0.22, .hop(5)), .init(0.26, .wear(.pleased)), .init(1.8, .end)], over: [.calm, .curious])
    /// The flash went off: eyes shut tight, then open a little, and blinked off. When there are more, only the first part.
    static let flash = SootyAct(cues: [.init(0, .wear(.clench)), .init(1.5, .wear(.peek)), .init(1.75, .blink), .init(2.1, .blink), .init(2.7, .end)], over: [.calm, .curious])
    static let flashAgain = SootyAct(cues: [.init(0, .wear(.clench)), .init(1.3, .end)], over: [.calm, .curious])
    /// A call starts: the headphones go on, and a smile.
    static let call = SootyAct(cues: [.init(0, .wear(.calm)), .init(0.42, .wear(.pleased)), .init(1.5, .end)], over: [.calm, .curious], facing: true)
}

/// What Sooty does on top of breathing and looking around. No layers and no clock, so the tests can walk through it.
struct SootyMoves {
    static let hopTime: TimeInterval = 0.3, nodTime: TimeInterval = 0.34

    private(set) var act: SootyAct?
    /// The act's face, while it has one.
    private(set) var worn: SootyMood?

    private var began: TimeInterval = 0, next = 0
    private var hopAt = -TimeInterval.infinity, hop: CGFloat = 0
    private var nodAt = -TimeInterval.infinity, nod: CGFloat = 0

    /// Starts it, unless the moment calls for something else.
    mutating func play(_ new: SootyAct, over mood: SootyMood, at now: TimeInterval) {
        guard new.over.contains(mood) else { return }
        act = new; worn = nil; began = now; next = 0
    }

    /// The moment calls for this mood now.
    mutating func rest(_ mood: SootyMood) { if act?.over.contains(mood) == false { stop() } }

    mutating func stop() { act = nil; worn = nil }

    mutating func nod(_ deep: CGFloat, at now: TimeInterval) { if !GrokBotGlobe.reduceMotion { nodAt = now; nod = deep } }

    /// Everything due by now. True when that includes a blink.
    mutating func step(to now: TimeInterval) -> Bool {
        var blinks = false
        while let act, next < act.cues.count, now >= began + act.cues[next].at {
            let cue = act.cues[next], at = began + cue.at
            next += 1
            switch cue.step {
            case .wear(let mood): worn = mood
            case .blink: blinks = !GrokBotGlobe.reduceMotion
            case .hop(let high): if !GrokBotGlobe.reduceMotion { hopAt = at; hop = high }
            case .nod(let deep): nod(deep, at: at)
            case .end: stop()
            }
        }
        return blinks
    }

    /// How far up the body is right now, or down with a minus.
    func rise(at now: TimeInterval) -> CGFloat {
        func arc(_ from: TimeInterval, _ length: TimeInterval) -> CGFloat {
            now > from && now < from + length ? CGFloat(sin(Double.pi * (now - from) / length)) : 0
        }
        return arc(hopAt, Self.hopTime) * hop - arc(nodAt, Self.nodTime) * nod
    }

    /// Nothing left to do, so the timer can stop.
    func isStill(at now: TimeInterval) -> Bool {
        act == nil && now >= hopAt + Self.hopTime && now >= nodAt + Self.nodTime
    }
}
