import AppKit

/// `--sooty-selftest [folder for pictures]`: Sooty's faces, what sets them off, and what stays off. Nothing shows on the
/// screen, the time and everything Glint would notice are made up, and no setting is read or saved.
@MainActor
enum SootySelfTest {
    private static let log = { (s: String) in ScrollTest.log("sooty-selftest " + s) }

    private static let suite = "com.barkimchi.glint.sooty-test"

    static func run(pictures: URL?) {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        GrokBotSettings.d = UserDefaults(suiteName: suite)!
        faces(); acts(); smiles(); welcomes(); flashes(); drags(); calls(); fades(); leaves()
        if let pictures { sheet(pictures); leaning(pictures); phones(pictures); row(pictures) }
        Task { @MainActor in
            // `--off-screen` in front of the flag leaves out what shows on the screen, for while that's being recorded.
            if !CommandLine.arguments.contains("--off-screen") { await onScreen() }
            UserDefaults.standard.removePersistentDomain(forName: suite)
            NSApp.terminate(nil)
        }
    }

    // MARK: Faces

    private static let u = Sooty.unit

    private static func faces() {
        // Every eye, with its line, stays on the real outline wherever Sooty looks and halfway through a blink.
        for mood in SootyMood.allCases {
            var off = 0, parts = 0
            for degrees in stride(from: 0, to: 360, by: 5) {
                let a = CGFloat(degrees) * .pi / 180, look = GrokBotGlobe.lookAngles(from: .zero, to: NSPoint(x: cos(a) * 900, y: sin(a) * 900))
                for blink in [0, 0.5, 1] as [CGFloat] {
                    let p = GrokBotGlobe.projectFace(mood.face, yaw: look.yaw, pitch: look.pitch, center: .zero, blink: blink)
                    for (part, right) in [(p.left, false), (p.right, true)] {
                        guard let drawn = mood.face.eyes.drawn(part, right: right) else { continue }
                        parts += 1
                        drawn.applyWithBlock { e in
                            guard e.pointee.type != .closeSubpath else { return }
                            let n = [CGPathElementType.addCurveToPoint: 3, .addQuadCurveToPoint: 2][e.pointee.type] ?? 1
                            if !Sooty.outline.contains(e.pointee.points[n - 1]) { off += 1 }
                        }
                    }
                }
            }
            log("face \(mood.rawValue) stays on the body ok=\(off == 0 && (parts > 0) == (mood.face.eyes != .open)) off=\(off) of \(parts)")
        }

        // The left eye. The right one is its mirror image.
        func eye(_ m: SootyMood, right: Bool = false) -> CGRect {
            let p = GrokBotGlobe.projectFace(m.face, yaw: 0, pitch: 0, center: .zero)
            return m.face.eyes.drawn(right ? p.right : p.left, right: right)?.boundingBoxOfPath ?? .zero
        }
        let smile = eye(.pleased), squint = eye(.clench), peek = eye(.peek)
        let wide = smile.width > smile.height * 1.4, tall = squint.height > squint.width, slit = peek.height > 0 && peek.width > peek.height * 2
        let sizes = [smile, squint, peek].map { String(format: "%.1fx%.1f", $0.width, $0.height) }.joined(separator: " ")
        log("a smile is wide, a squint is tall, a peek is a slit ok=\(wide && tall && slit) \(sizes)")
        let l = eye(.clench), r = eye(.clench, right: true), mid = Sooty.faceX
        log("both eyes mirror each other ok=\(abs((mid - l.midX) - (r.midX - mid)) < 0.05 && abs(l.width - r.width) < 0.05 && l.height > 0)")

        // One kind of eye never turns into another in the open: the old one shuts first.
        let calm = SootyMood.calm.face, glad = SootyMood.pleased.face
        let way = stride(from: 0, through: 1, by: 0.05).map { calm.mixed(with: glad, CGFloat($0)) }
        let swap = way.firstIndex { $0.eyes == .smile } ?? 0
        log("eyes change behind a blink ok=\(swap > 0 && way[swap].shut > 0.85 && way[swap - 1].shut > 0.85 && way.first?.shut == 0 && way.last == glad)")
        log("the same kind of eye doesn't blink ok=\(calm.mixed(with: SootyMood.curious.face, 0.5).shut == 0)")
        let today = [SootyMood.calm, .curious, .thinking, .surprised].map(\.face)
        log("today's faces keep their eyes ok=\(today.allSatisfy { $0.eyes == .open && $0.sag == 0 && $0.shut == 0 })")
    }

    // MARK: A few things in a row

    private static func acts() {
        let act = SootyAct(cues: [.init(0, .wear(.curious)), .init(0.2, .hop(5)), .init(0.3, .wear(.pleased)), .init(1, .blink), .init(1.5, .nod(3)), .init(2, .end)], over: [.calm, .curious])
        /// Plays it at 30 frames a second, and notes each change.
        func watch(_ m: inout SootyMoves, from: TimeInterval, to: TimeInterval, _ each: (TimeInterval, SootyMoves, Bool) -> Void) {
            for i in 0...Int((to - from) * 30) { let t = from + Double(i) / 30; let blinked = m.step(to: t); each(t, m, blinked) }
        }
        var m = SootyMoves(), faces: [SootyMood?] = [], blinks = 0, top: CGFloat = 0, low: CGFloat = 0
        m.play(act, over: .calm, at: 100)
        watch(&m, from: 100, to: 102.6) { t, m, blinked in
            if faces.isEmpty || faces.last! != m.worn { faces.append(m.worn) }
            blinks += blinked ? 1 : 0; top = max(top, m.rise(at: t)); low = min(low, m.rise(at: t))
        }
        log("plays in order and gives the face back ok=\(faces == [.curious, .pleased, nil] && blinks == 1 && m.act == nil)")
        log("hops and nods as far as it says ok=\(top > 4.7 && top <= 5 && low < -2.8 && low >= -3) \(String(format: "%.2f %.2f", top, low))")
        log("still again afterwards ok=\(m.isStill(at: 102.6) && m.rise(at: 102.6) == 0)")

        m = SootyMoves(); m.play(act, over: .calm, at: 0); _ = m.step(to: 0.35)
        let smiling = m.worn == .pleased, busy = !m.isStill(at: 0.35)
        m.rest(.curious); let goesOn = m.worn == .pleased
        m.rest(.surprised)
        log("a pointer coming closer doesn't cut it off, a click does ok=\(smiling && busy && goesOn && m.worn == nil && m.act == nil)")
        m = SootyMoves(); m.play(act, over: .thinking, at: 0); _ = m.step(to: 0.35)
        log("doesn't start over a mood it can't play over ok=\(m.act == nil && m.worn == nil)")
        m = SootyMoves(); m.play(act, over: .calm, at: 0); _ = m.step(to: 9)
        log("a late frame catches up ok=\(m.act == nil && m.worn == nil && m.rise(at: 9) == 0)")

        GrokBotGlobe.forcedReduceMotion = true
        m = SootyMoves(); m.play(act, over: .calm, at: 0)
        var moved = false, smiled = false
        watch(&m, from: 0, to: 2.6) { t, m, blinked in moved = moved || blinked || m.rise(at: t) != 0; smiled = smiled || m.worn == .pleased }
        GrokBotGlobe.forcedReduceMotion = nil
        log("with Reduce Motion the face changes and nothing moves ok=\(smiled && !moved)")
    }

    // MARK: By itself

    /// Twenty looks a second, like the real one. Gives back what it did, and when.
    private static func watch(_ a: inout SootyAlone, from: TimeInterval, _ seconds: TimeInterval, _ seen: (TimeInterval) -> SootyAlone.Seen) -> [(at: TimeInterval, act: SootyAct)] {
        (0..<Int(seconds * 20)).compactMap { i in
            let t = Double(i) / 20
            return a.notice(seen(t)).map { (from + t, $0) }
        }
    }

    private static func smiles() {
        var a = SootyAlone()
        /// Two seconds away, `stay` seconds close, and away again.
        func visit(_ from: TimeInterval, stay: TimeInterval = 3, acting: Bool = false) -> [(at: TimeInterval, act: SootyAct)] {
            watch(&a, from: from, 6) { t in .init(time: from + t, mood: t >= 2 && t < 2 + stay ? .curious : .calm, acting: acting) }
        }
        let first = visit(0)
        log("smiles when somebody comes close ok=\(first.map(\.act) == [.near] && abs(first[0].at - 2.4) < 0.06)")
        log("not again within ten minutes ok=\(visit(10).isEmpty && visit(595).isEmpty)")
        log("again after ten minutes ok=\(visit(700).map(\.act) == [.near])")
        a = SootyAlone()
        log("not when the pointer only passes ok=\(visit(0, stay: 0.3).isEmpty && visit(10).count == 1)")
        a = SootyAlone()
        log("not while something else goes on, and not late either ok=\(visit(0, acting: true).isEmpty && visit(10).count == 1)")
        a = SootyAlone()
        // Back beside the pointer after a screenshot or a click: nobody came closer.
        _ = a.notice(.init(time: 0, mood: .calm)); a.lookAway()
        let beside = watch(&a, from: 1, 3) { .init(time: 1 + $0, mood: .curious) }
        let clicked = watch(&a, from: 5, 3) { .init(time: 5 + $0, mood: $0 < 1 ? .surprised : .curious) }
        log("not when it turns up beside the pointer or after a click ok=\(beside.isEmpty && clicked.isEmpty)")
        a = SootyAlone()
        _ = visit(10_000)
        log("a clock set back doesn't stop it ok=\(visit(100).count == 1)")
    }

    private static func welcomes() {
        /// Works for a minute, leaves for `gone` seconds and comes back for half a minute. Asleep or not makes no difference: only the clock counts.
        func day(gone: TimeInterval, idle: Bool = true, asleep: Bool = false, _ scene: @escaping (TimeInterval) -> SootyAlone.Scene = { _ in .here }) -> [(at: TimeInterval, act: SootyAct)] {
            var a = SootyAlone(), did: [(at: TimeInterval, act: SootyAct)] = []
            var t: TimeInterval = 0, tick = 0
            while t < 60 + gone + 30 {
                let away = t > 60 && t < 60 + gone
                if asleep, away { t = 60 + gone; continue }
                let since = away ? t - 60 : 0.2
                if let act = a.notice(.init(time: t, idle: tick % 20 == 0 ? (idle ? since : 0.2) : nil, scene: { scene(t - 60 - gone) })) { did.append((t - 60 - gone, act)) }
                t += 0.05; tick += 1
            }
            return did
        }
        let back = day(gone: 301)
        log("welcomes them back after five minutes, once ok=\(back.map(\.act) == [.back] && back[0].at < 1.1) \(back.map { String(format: "%.2f", $0.at) })")
        log("not after four ok=\(day(gone: 240).isEmpty)")
        log("after sleep too ok=\(day(gone: 3600, asleep: true).map(\.act) == [.back])")
        log("not while they're working ok=\(day(gone: 900, idle: false).isEmpty)")
        let unlocked = day(gone: 600) { $0 < 8 ? .locked : .here }
        log("waits for the lock screen ok=\(unlocked.map(\.act) == [.back] && unlocked[0].at >= 8 && unlocked[0].at < 9.1)")
        log("lets it go in full screen ok=\(day(gone: 600) { $0 < 8 ? .full : .here }.isEmpty)")
        var a = SootyAlone()
        for t in 0..<900 { a.lookAway(at: Double(t), idle: 0.3) } // a long recording, with Sooty out of the way
        log("a recording isn't being away ok=\(watch(&a, from: 900, 5) { .init(time: 900 + $0, idle: 0.2) }.isEmpty)")
        a = SootyAlone()
        _ = a.notice(.init(time: 0, idle: 0)); let hop = a.notice(.init(time: 400, idle: 0))
        let smile = watch(&a, from: 402, 4) { .init(time: 402 + $0, mood: $0 < 1 ? .calm : .curious) }
        log("the welcome is the smile for the next ten minutes ok=\(hop == .back && smile.isEmpty)")
        log("one small hop ok=\(SootyAct.back.cues.filter { if case .hop(let h) = $0.step { return h <= 5 }; return false }.count == 1)")
    }

    private static func flashes() {
        /// Hidden for `hidden` seconds after the shutter, then back.
        func shoot(_ a: inout SootyAlone, at t: TimeInterval, hidden: TimeInterval) -> [(at: TimeInterval, act: SootyAct)] {
            a.snapped(at: t); a.lookAway(at: t)
            return watch(&a, from: t + hidden, 6) { .init(time: t + hidden + $0) }
        }
        var a = SootyAlone()
        let one = shoot(&a, at: 100, hidden: 0.4), two = shoot(&a, at: 160, hidden: 0.4), later = shoot(&a, at: 900, hidden: 0)
        log("squints after a screenshot, once ok=\(one.map(\.act) == [.flash])")
        log("shorter when there are more, whole again later ok=\(two.map(\.act) == [.flashAgain] && later.map(\.act) == [.flash])")
        log("not when Sooty is only back seconds later ok=\(shoot(&a, at: 2000, hidden: 4).isEmpty)")
        a.snapped(at: 3000)
        let first = a.flash(at: 3000.2), second = a.flash(at: 3000.3)
        log("one shot, one squint ok=\(first != nil && second == nil)")
        a = SootyAlone(); a.snapped(at: 0)
        let both = watch(&a, from: 0, 4) { .init(time: $0, mood: $0 < 0.1 ? .calm : .curious, acting: $0 > 0 && $0 < 2.7) }
        log("no smile on top of it ok=\(both.map(\.act) == [.flash])")
    }

    // MARK: A window dragged past

    private static func drags() {
        let middle = CGPoint(x: 500, y: 500)
        /// A window beside Sooty, its edge `gap` points to the right of Sooty's middle.
        func right(_ gap: CGFloat) -> CGRect { CGRect(x: 500 + gap, y: 300, width: 400, height: 400) }
        /// Pulls a window along these places, 20 looks a second. Gives back what Sooty made of each.
        func pull(_ places: [CGRect?]) -> [SootyLean?] { var d = SootyDrag(); return places.map { d.look($0, middle: middle) } }

        let past = pull([right(300), right(200), right(130), right(119), right(117), right(60), right(30), right(10), right(140), right(170), right(130), right(100), nil])
        log("makes room only once a window is close, until it's past ok=\(past.map { $0 != nil } == [false, false, false, false, true, true, true, true, true, false, false, true, false])")
        let far = past[4]!, mid = past[5]!, near = past[6]!, close = past[7]!, gone = past[8]!, part: CGFloat = 8 * 65 / 95
        let grows = far.to.x < 0 && far.to.x > -1 && abs(mid.to.x + part) < 0.01 && near.to == CGPoint(x: -8, y: 0) && close.to.x == -8
        log("more room the closer it gets ok=\(grows && close.thin == 0.15 && gone.to == .zero && gone.thin == 0)")
        log("looks at it ok=\(past[5]!.eyes == CGPoint(x: 1, y: 0))")
        let sides = [CGRect(x: 100, y: 300, width: 370, height: 400), CGRect(x: 300, y: 530, width: 400, height: 200), CGRect(x: 300, y: 270, width: 400, height: 200)]
            .map { r in pull([r.offsetBy(dx: 3, dy: 3), r])[1]?.to }
        log("away from it on every side ok=\(sides == [CGPoint(x: 8, y: 0), CGPoint(x: 0, y: -8), CGPoint(x: 0, y: 8)])")
        let under = pull([CGRect(x: 390, y: 300, width: 400, height: 400), CGRect(x: 400, y: 300, width: 400, height: 400)])[1]
        log("away from the middle of one that's under it ok=\(under?.to == CGPoint(x: -8, y: 0) && under?.thin == 0.15)")
        log("nothing odd exactly on its middle ok=\(pull([right(0), CGRect(x: 300, y: 300, width: 400, height: 400)])[1]?.to == .zero)")

        // Holding the button on a window isn't dragging it.
        log("not when it's only clicked or text is selected in it ok=\(pull([right(40), right(40), right(40)]).allSatisfy { $0 == nil })")
        let resized = (0..<8).map { i in CGRect(x: 540 - CGFloat(i) * 5, y: 300, width: 400 + CGFloat(i) * 5, height: 400) }
        log("not when it's made bigger ok=\(pull(resized).allSatisfy { $0 == nil })")
        // One that was tiled gets its own size back while it's pulled off the edge.
        let untiled = pull([CGRect(x: 540, y: 0, width: 900, height: 900), CGRect(x: 560, y: 200, width: 400, height: 400), CGRect(x: 565, y: 205, width: 400, height: 400)])
        log("one pulled off the screen's edge counts ok=\(untiled[1] == nil && untiled[2] != nil)")
        log("lets go of it when the button is up ok=\(pull([right(50), right(45), nil, right(40), right(40)]).map { $0 != nil } == [false, true, false, false, false])")

        // The body follows on a spring.
        func swing(_ s: inout SootySway, _ seconds: Double) -> [CGPoint] { (0..<Int(seconds * 30)).map { _ in s.step(1.0 / 30); return s.at } }
        var s = SootySway()
        log("stands still by itself ok=\(s.isStill && s.at == .zero && s.thin == 0)")
        s.lean = SootyLean(to: CGPoint(x: -8, y: 0), thin: 0.15, eyes: CGPoint(x: 1, y: 0))
        let moves = !s.isStill, out = swing(&s, 2)
        log("leans out and stays there ok=\(moves && s.isStill && abs(s.at.x + 8) < 0.1 && abs(s.thin - 0.15) < 0.01 && abs(s.roll + 8.8) < 0.1)")
        log("never further than there's room for ok=\(out.allSatisfy { hypot($0.x, $0.y) <= 8.001 })")
        log("takes a moment, never jumps ok=\(abs(out[0].x) < 2 && zip(out, out.dropFirst()).allSatisfy { abs($0.x - $1.x) < 2.5 })")
        s.lean = nil
        _ = swing(&s, 3)
        log("stands up straight again ok=\(s.isStill && s.at == .zero && s.thin == 0)")
        var slow = SootySway(); slow.lean = SootyLean(to: CGPoint(x: 5.6, y: 5.6), thin: 0.15, eyes: .zero)
        slow.step(3)
        log("a late frame doesn't throw it ok=\(hypot(slow.at.x, slow.at.y) <= 8.001 && slow.at.x.isFinite)")
        GrokBotGlobe.forcedReduceMotion = true
        s.lean = SootyLean(to: CGPoint(x: -8, y: 0), thin: 0.15, eyes: .zero)
        let quiet = swing(&s, 1), rests = s.isStill
        GrokBotGlobe.forcedReduceMotion = nil
        log("doesn't lean with Reduce Motion ok=\(quiet.allSatisfy { $0 == .zero } && s.thin == 0 && rests)")

        // And nothing else gets in between.
        var a = SootyAlone()
        a.leaned(at: 100)
        let soon = watch(&a, from: 100.05, 2.5) { .init(time: 100.05 + $0, mood: $0 < 0.5 ? .calm : .curious) }
        _ = a.notice(.init(time: 104, mood: .calm))
        let later = watch(&a, from: 104.05, 2) { .init(time: 104.05 + $0, mood: .curious) }
        log("no smile right after a drag, but later ok=\(soon.isEmpty && later.map(\.act) == [.near])")
    }

    // MARK: While somebody types

    /// Sooty's manners with twenty looks a second. `keys` are the moments a key goes down.
    private struct Desk {
        var m = SootyManners(), t: TimeInterval = 0, pointer = NSPoint.zero, free = true, asks = 0
        private var pressed: TimeInterval = -1000, keys: [TimeInterval] = []
        /// Seconds go by.
        mutating func wait(_ seconds: TimeInterval) {
            for _ in 0..<Int((seconds * 20).rounded()) {
                t += 0.05
                while let next = keys.first, next <= t + 0.001 { pressed = next; keys.removeFirst() }
                m.pointer(pointer, at: t)
                m.keys(at: t, free: free) { asks += 1; return t - pressed }
            }
        }
        /// `count` keys, `every` seconds apart, and no longer than that.
        mutating func type(_ count: Int, every: TimeInterval = 0.2) {
            keys = (1...count).map { t + Double($0) * every }
            wait(Double(count) * every)
        }
    }

    private static func fades() {
        /// The pointer has been lying still for a while.
        func desk() -> Desk { var d = Desk(); d.wait(3); return d }
        var d = desk()
        d.type(4)
        let early = d.m.isFaded
        d.type(6)
        log("fades once somebody is typing ok=\(!early && d.m.isFaded && d.m.isTyping(at: d.t))")
        d.wait(30)
        log("stays faded while they think ok=\(d.m.isFaded && !d.m.isTyping(at: d.t))")
        d.pointer.x += 1; d.wait(0.5)
        let jitter = d.m.isFaded
        d.pointer.x += 1; d.wait(0.05)
        log("back when the pointer moves, not for a jitter ok=\(jitter && !d.m.isFaded)")
        d.type(10)
        log("fades again the next time ok=\(d.m.isFaded)")
        d.m.shown()
        log("shown again for another reason, it's whole ok=\(!d.m.isFaded)")

        let never = (1...3).map { n -> Bool in var d = desk(); d.type(n, every: 0.5); d.wait(0.3); let a = d.m.isFaded; d.wait(5); return !a && !d.m.isFaded }
        log("one key, two or three never fade it ok=\(never == [true, true, true])")
        d = desk(); d.type(8, every: 0.05); d.wait(3)
        log("nor does a quick burst ok=\(!d.m.isFaded)")
        d = desk(); d.type(8, every: 1.6)
        log("nor keys far apart ok=\(!d.m.isFaded)")
        d = desk(); d.type(8, every: 0.5)
        log("slow typing counts ok=\(d.m.isFaded)")

        d = desk()
        for _ in 0..<20 { d.pointer.x += 3; d.type(1) }
        let moving = d.m.isFaded
        d.type(4); let soon = d.m.isFaded
        d.type(3)
        log("not while the pointer is moving, or just was ok=\(!moving && !soon && d.m.isFaded)")
        d = desk(); d.free = false; d.type(15)
        let held = d.m.isFaded
        d.free = true; d.type(1)
        log("not while it's held or its menu is open ok=\(!held && d.m.isFaded)")
        d = desk(); d.asks = 0; d.type(20)
        log("asks for the last key five times a second at most ok=\(d.asks > 0 && d.asks <= 21) \(d.asks) times in 4 s")

        d = desk(); d.t = 5000; d.type(10); d.pointer.x = 40; d.wait(0.05)
        d.t = 20
        let stale = d.m.isTyping(at: d.t)
        d.wait(1.5); d.type(10)
        log("a clock set back doesn't strand it ok=\(!stale && d.m.isFaded)")
    }

    // MARK: Something fills the screen

    private static func leaves() {
        log("full screen fills it ok=\(GrokBotButton.fills([.fullScreen]) && GrokBotButton.fills([.fullScreen, .autoHideMenuBar, .autoHideDock]))")
        log("so does a slide show ok=\(GrokBotButton.fills([.hideMenuBar, .hideDock]))")
        let other: [NSApplication.PresentationOptions] = [[], [.hideDock], [.hideMenuBar], [.autoHideMenuBar, .autoHideDock], [.autoHideDock, .hideMenuBar]]
        log("hiding one of the bars, or both by themselves, doesn't ok=\(other.allSatisfy { !GrokBotButton.fills($0) })")

        /// Twenty looks a second for `seconds`, with the screen `full` or not. Gives back when it first and last found it filled.
        var m = SootyManners(), t: TimeInterval = 0, asks = 0, spot = NSPoint.zero
        func look(_ seconds: TimeInterval, full: Bool = true) -> (first: TimeInterval?, now: Bool) {
            var first: TimeInterval?, now = false
            let from = t
            for _ in 0..<Int((seconds * 20).rounded()) {
                t += 0.05
                m.pointer(spot, at: t)
                now = m.filled(at: t) { asks += 1; return full }
                if now, first == nil { first = t - from }
            }
            return (first, now)
        }
        let early = look(2.9)
        log("not asked until the pointer has rested ok=\(early.first == nil && asks == 0)")
        let then = look(5)
        log("filled once it has rested three seconds ok=\(then.now && then.first.map { $0 < 0.3 } == true) asked=\(asks)")
        asks = 0; _ = look(10)
        log("asked once a second at most ok=\(asks > 5 && asks <= 10) \(asks) times in 10 s")
        spot.x = 1; let jitter = look(0.1).now
        spot.x = 30; let moved = look(0.05).now
        log("over at once when the pointer moves, not for a jitter ok=\(jitter && !moved)")
        _ = look(4)
        let gone = look(1.05, full: false)
        log("over within a second of the screen emptying ok=\(!gone.now)")
        _ = look(4)
        m.stirred(at: t)
        let chosen = look(2.9), after = look(1.2)
        log("somebody choosing something counts like a move ok=\(chosen.first == nil && after.now)")
        t = 9000; _ = look(5); t = 10
        log("a clock set back doesn't strand it ok=\(look(5).now)")

        let screens = [NSRect(x: 0, y: 0, width: 1440, height: 900), NSRect(x: 1440, y: 0, width: 1920, height: 1080)]
        let there = NSRect(x: 2500, y: 600, width: 57, height: 57)
        log("a circle on a connected screen is still there ok=\(GrokBotButton.stillOn(there, screens) && GrokBotButton.stillOn(NSRect(x: 0, y: 0, width: 57, height: 57), screens))")
        log("one on a screen that was unplugged isn't ok=\(!GrokBotButton.stillOn(there, [screens[0]]) && !GrokBotButton.stillOn(there, []))")

        var s = GrokBotMachine()
        s.enable(); s.leave()
        let away = s.phase == .away && !s.staysVisible
        s.idleReady(); s.reappear(); s.releaseBusy(); s.moved(onButton: false, towardButton: false); s.moved(onButton: true, towardButton: true)
        log("leaves, and nothing but coming back ends it ok=\(away && s.phase == .away && !s.hovering)")
        s.busy(); s.releaseBusy()
        log("Glint getting busy and free again doesn't bring it back ok=\(s.phase == .away)")
        s.back()
        log("back, it waits like after anything else ok=\(s.phase == .waiting)")
        s.back(); s.idleReady(); s.back()
        let shown = s.phase == .shown
        s.click(); s.leave()
        let clicked = s.phase == .suppressed
        s.reappear(); s.busy(); s.leave()
        let busy = s.phase == .busy
        s.disable(); s.leave()
        log("doesn't leave after a click, while Glint is busy or when off ok=\(shown && clicked && busy && s.phase == .hidden)")
        s.enable(); s.leave(); s.disable()
        let off = s.phase == .hidden
        s.enable(); s.leave(); s.enable()
        let on = s.phase == .shown
        s.leave(); s.click()
        log("switched off and on, or clicked, it isn't away any more ok=\(off && on && s.phase == .suppressed)")
    }

    // MARK: On a call

    private static func calls() {
        func app(_ pid: pid_t, _ bundle: String, listens: Bool = false, plays: Bool = false) -> CallWatch.App { .init(pid: pid, bundle: bundle, listens: listens, plays: plays) }
        func call(_ apps: CallWatch.App...) -> Bool { CallWatch.isCall(apps, me: 7) }
        log("an app that listens and plays is a call ok=\(call(app(1, "us.zoom.xos", listens: true, plays: true)) && call(app(2, "com.apple.avconferenced", listens: true, plays: true)))")
        log("so are two parts of one app ok=\(call(app(1, "com.google.Chrome.helper", listens: true), app(2, "com.google.Chrome", plays: true)))")
        log("dictating with music on isn't ok=\(!call(app(1, "com.electron.wispr-flow.helper", listens: true), app(2, "com.spotify.client", plays: true)))")
        log("two of Apple's own aren't one app ok=\(!call(app(1, "com.apple.VoiceMemos", listens: true), app(2, "com.apple.Music", plays: true)))")
        log("nor is a program without a name ok=\(!call(app(1, "", listens: true), app(2, "", plays: true)) && call(app(1, "", listens: true, plays: true)))")
        log("Glint's own talk isn't ok=\(!call(app(7, "com.barkimchi.glint", listens: true, plays: true)))")
        log("nor is Hey Siri ok=\(!call(app(1, "com.apple.CoreSpeech", listens: true, plays: true), app(2, "com.apple.assistantd", listens: true, plays: true), app(3, "com.apple.accessibility.heard", listens: true, plays: true)))")

        /// One look a second. True for every second it counts as a call.
        func day(_ heard: [Bool]) -> [Bool] { var c = CallWatch.Steady(); return heard.enumerated().map { c.look($1, at: 100 + Double($0)) } }
        func yes(_ n: Int) -> [Bool] { .init(repeating: true, count: n) }
        func no(_ n: Int) -> [Bool] { .init(repeating: false, count: n) }
        log("only after five seconds ok=\(day(yes(9)) == no(5) + yes(4) && day(yes(4) + no(1) + yes(4)) == no(9))")
        log("a new microphone halfway doesn't end it ok=\(day(yes(8) + no(2) + yes(5)) == no(5) + yes(10))")
        log("off soon after it ends ok=\(day(yes(8) + no(6)) == no(5) + yes(6) + no(3))")

        // Nothing else sets it off meanwhile, and nothing is saved up for later.
        var a = SootyAlone()
        a.calling = true
        a.snapped(at: 10)
        let squint = a.flash(at: 10.4)
        let visit = watch(&a, from: 11, 6) { .init(time: 11 + $0, mood: $0 < 2 ? .calm : .curious, idle: 0.1) }
        let quiet = watch(&a, from: 20, 400) { .init(time: 20 + $0, idle: 5 + $0) } + watch(&a, from: 420, 3) { .init(time: 420 + $0, idle: 0.1) }
        a.snapped(at: 423); a.calling = false
        let after = watch(&a, from: 427, 3) { .init(time: 427 + $0, mood: .curious, idle: 0.1) }
        log("nothing sets it off during a call, or right after ok=\(squint == nil && visit.isEmpty && quiet.isEmpty && after.isEmpty)")
        a = SootyAlone(); a.calling = true
        _ = watch(&a, from: 0, 900) { .init(time: $0, idle: 1000 + $0) }
        a.calling = false
        log("a long call isn't being away ok=\(watch(&a, from: 900, 5) { .init(time: 900 + $0, idle: 0.1) }.isEmpty)")

        // The headphones fit in Sooty's window, with every face it can have on a call.
        for mood in [SootyMood.calm, .pleased, .curious, .surprised, .thinking] {
            let edge = edgeOf(GrokBotButton.whole(.black, mood: mood, calling: true)), plain = edgeOf(GrokBotButton.whole(.black, mood: mood))
            log("headphones fit, \(mood.rawValue) ok=\(edge <= plain + 0.02) \(String(format: "%.3f", edge))")
        }
        let worn = shot(GrokBotButton.whole(.amber, mood: .calm, calling: true)), bare = shot(GrokBotButton.whole(.amber, mood: .calm))
        log("they're there on a call and only then ok=\(worn != bare && shot(GrokBotButton.whole(.amber, mood: .calm)) == bare)")
        let start = Date(), apps = CallWatch.apps()
        log("macOS tells who listens ok=\(!apps.isEmpty) \(apps.count) apps in \(Int(Date().timeIntervalSince(start) * 1000)) ms, a call right now: \(CallWatch.isCall(apps, me: getpid()))")
    }

    private static func bitmap(_ image: NSImage) -> NSBitmapImageRep {
        let w = Int(image.size.width) * 2, h = Int(image.size.height) * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func shot(_ image: NSImage) -> Data? { bitmap(image).tiffRepresentation }

    /// The strongest thing drawn along the outermost pixels, 0 to 1. More than a breath of shadow there means it's cut off.
    private static func edgeOf(_ image: NSImage) -> CGFloat {
        let rep = bitmap(image), w = rep.pixelsWide, h = rep.pixelsHigh
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        return max((0..<w).map { max(alpha($0, 0), alpha($0, h - 1)) }.max() ?? 0, (0..<h).map { max(alpha(0, $0), alpha(w - 1, $0)) }.max() ?? 0)
    }

    // MARK: On the screen

    /// The real button with a made-up pointer and clock.
    private static func onScreen() async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        guard let f = NSScreen.main?.visibleFrame else { return }
        GrokBotSettings.defaultEnabled = true
        GrokBotSettings.movement = .stagnant
        GrokBotSettings.pinnedOrigin = NSPoint(x: f.midX, y: f.midY)
        let away = NSPoint(x: f.minX + 60, y: f.minY + 60)
        GrokBotButton.test = GrokBotTestInput(pointer: away, available: [.skydive])
        GrokBotButton.start()
        await wait(0.8)
        guard let c = GrokBotButton.circleOnScreen() else { log("on screen ok=false no button"); return }
        let close = NSPoint(x: c.midX + 45, y: c.midY)
        func come() async { GrokBotButton.test?.pointer = away; await wait(0.4); GrokBotButton.test?.pointer = close; await wait(0.9) }

        await come()
        let smiled = GrokBotButton.worn == .pleased && GrokBotButton.mood == .curious
        await wait(1)
        let after = GrokBotButton.worn == .curious
        await come()
        let twice = GrokBotButton.worn == .curious
        GrokBotButton.test?.ahead += 601
        await come()
        log("on screen smiles at the pointer, once every ten minutes ok=\(smiled && after && twice && GrokBotButton.worn == .pleased)")

        GrokBotButton.test?.pointer = away
        await wait(1.3)
        GrokBotButton.test?.idle = 400
        await wait(1.1)
        GrokBotButton.test?.ahead += 400
        await wait(1.1)
        let nothing = !GrokBotButton.isActing
        GrokBotButton.test?.idle = 0
        await wait(1.5)
        log("on screen welcomes them back ok=\(nothing && GrokBotButton.worn == .pleased)")

        await wait(1)
        GrokBotButton.snapped() // the whole screen: Sooty stayed where it was
        await wait(0.5)
        let shut = GrokBotButton.eyes == .clench
        await wait(1.4)
        let peeks = GrokBotButton.eyes == .slit
        await wait(1.2)
        let over = GrokBotButton.worn == .calm && !GrokBotButton.isActing
        GrokBotButton.test?.busy = true // picking an area: Sooty is out of the way
        await wait(0.4)
        let gone = !GrokBotButton.isVisible
        GrokBotButton.snapped()
        GrokBotButton.test?.busy = false
        var early: SootyEyes?
        for _ in 0..<60 where early == nil { await wait(0.005); if GrokBotButton.isVisible { early = GrokBotButton.eyes } }
        await wait(1.6)
        log("on screen squints at the flash ok=\(shut && peeks && over)")

        // A made-up window goes by on its right.
        func window(_ gap: CGFloat) { GrokBotButton.test?.held = NSRect(x: c.midX + gap, y: c.midY - 200, width: 400, height: 400) }
        await wait(1)
        window(120); await wait(0.1); window(80); await wait(0.1); window(20)
        await wait(0.7)
        let leans = GrokBotButton.leans, squeezed = GrokBotButton.worn == .peek
        GrokBotButton.test?.held = nil
        await wait(1.2)
        log("on screen leans away from a window ok=\(squeezed && leans.x < -7.5 && abs(leans.y) < 0.5 && GrokBotButton.leans == .zero && GrokBotButton.worn == .calm)")

        GrokBotButton.test?.calling = true
        await wait(0.9)
        let pleased = GrokBotButton.worn == .pleased && GrokBotButton.phones == 1
        await wait(1)
        GrokBotButton.test?.pointer = close; window(40); await wait(0.1); window(20)
        await wait(0.6)
        let alone = GrokBotButton.worn == .calm && GrokBotButton.leans == .zero
        GrokBotButton.test?.held = nil; GrokBotButton.test?.pointer = away
        await wait(0.2)
        GrokBotButton.test?.calling = false
        await wait(0.9)
        log("on screen wears headphones on a call, and nothing sets it off ok=\(pleased && alone && GrokBotButton.phones == 0 && GrokBotButton.worn == .calm)")
        log("on screen is back with its eyes shut already ok=\(gone && early == .clench && GrokBotButton.worn == .calm)")

        // Somebody types, with the pointer lying still.
        func types(_ seconds: Double) async { GrokBotButton.test?.sinceKey = 0; await wait(seconds); GrokBotButton.test?.sinceKey = 1000 }
        func faint() -> Bool { GrokBotButton.isFaded && GrokBotButton.isVisible && abs(GrokBotButton.alpha - SootyManners.faded) < 0.01 && GrokBotButton.passesClicks }
        func whole() -> Bool { !GrokBotButton.isFaded && GrokBotButton.alpha == 1 && !GrokBotButton.passesClicks }
        GrokBotButton.test?.pointer = away
        await wait(1.3)
        await types(1.8)
        await wait(1)
        let stays = faint()
        GrokBotButton.snapped()
        GrokBotButton.test?.calling = true
        await wait(0.6)
        let quiet = GrokBotButton.worn == .calm && !GrokBotButton.isActing
        GrokBotButton.test?.calling = false
        GrokBotButton.test?.pointer = NSPoint(x: away.x + 20, y: away.y)
        await wait(0.4)
        log("on screen fades while somebody types, and is back when the pointer moves ok=\(stays && quiet && whole()) faded=\(stays) quiet=\(quiet) alpha=\(GrokBotButton.alpha)")

        GrokBotButton.test?.pointer = NSPoint(x: c.midX, y: c.midY)
        await wait(0.3)
        await types(1.8)
        let under = faint()
        GrokBotButton.test?.busy = true
        await wait(0.4)
        let out = !GrokBotButton.isVisible && !GrokBotButton.isFaded
        GrokBotButton.test?.busy = false
        await wait(0.5)
        log("on screen fades under a resting pointer, and is whole after being hidden ok=\(under && out && whole()) under=\(under) out=\(out)")

        GrokBotButton.test?.pointer = away
        await wait(1.3)
        await types(1.8)
        GrokBotButton.stop()
        GrokBotButton.start()
        await wait(0.5)
        log("on screen is whole after being switched off and on ok=\(whole() && GrokBotButton.isVisible)")
        await wait(1)
        await types(1.8)
        GrokBotSettings.movement = .following
        await wait(0.3)
        let moved = faint()
        GrokBotButton.test?.pointer = NSPoint(x: f.midX - 200, y: f.midY - 100)
        await wait(2)
        log("on screen stays faded when placed again, and floats back whole ok=\(moved && whole() && !GrokBotButton.isGliding) moved=\(moved)")

        // A slide show starts, and the pointer rests.
        GrokBotSettings.movement = .stagnant
        await wait(0.5)
        let home = GrokBotButton.circleOnScreen()
        func rests() async { GrokBotButton.test?.pointer = away; await wait(4.6) }
        GrokBotButton.test?.presentation = [.hideMenuBar, .hideDock]
        GrokBotButton.test?.pointer = away
        await wait(2)
        let waits = GrokBotButton.isVisible
        await wait(2.6)
        let left = !GrokBotButton.isVisible && GrokBotButton.circleOnScreen() == nil
        GrokBotButton.test?.busy = true
        await wait(0.3)
        GrokBotButton.test?.busy = false
        await wait(0.5)
        let still = !GrokBotButton.isVisible
        GrokBotButton.test?.pointer = NSPoint(x: away.x + 20, y: away.y)
        await wait(0.4)
        log("on screen leaves a slide show, and is back where it was when the pointer moves ok=\(waits && left && still && whole() && GrokBotButton.circleOnScreen() == home) waits=\(waits) left=\(left) still=\(still)")
        await rests()
        let again = !GrokBotButton.isVisible
        GrokBotButton.test?.presentation = []
        await wait(1.4)
        log("on screen is back when the screen empties ok=\(again && whole() && GrokBotButton.circleOnScreen() == home && !GrokBotButton.isActing)")
        // The screen it was on is gone by the time it comes back.
        GrokBotButton.test?.presentation = [.fullScreen]
        await rests()
        GrokBotButton.test?.screens = []
        GrokBotButton.test?.presentation = []
        await wait(1.4)
        log("on screen is placed again when its screen is gone ok=\(GrokBotButton.isVisible && whole())")
        GrokBotButton.test?.screens = nil
        GrokBotButton.test?.presentation = [.fullScreen]
        GrokBotButton.test?.pointer = NSPoint(x: c.midX, y: c.midY)
        await wait(4.6)
        let onIt = GrokBotButton.isVisible
        await rests()
        GrokBotButton.stop()
        GrokBotButton.start()
        await wait(0.5)
        let restarted = GrokBotButton.isVisible && whole()
        await rests()
        GrokBotSettings.movement = .halfway
        await wait(0.3)
        log("on screen stays under the pointer, and switching it on or picking a movement shows it ok=\(onIt && restarted && GrokBotButton.isVisible) onIt=\(onIt) restarted=\(restarted)")
        GrokBotButton.test?.presentation = []
        GrokBotButton.stop()
    }

    // MARK: Pictures

    /// Every face on every color, big enough to judge.
    private static func sheet(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let side: CGFloat = 150, moods = SootyMood.allCases, colors = SootyColor.allCases
        let size = NSSize(width: side * CGFloat(moods.count), height: side * CGFloat(colors.count))
        save(size, folder.appendingPathComponent("faces.png")) {
            NSColor(srgbRed: 0.79, green: 0.75, blue: 0.69, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
            for (y, color) in colors.enumerated() {
                for (x, mood) in moods.enumerated() {
                    GrokBotButton.still(color, mood: mood, size: 110)
                        .draw(in: NSRect(x: side * CGFloat(x) + 20, y: size.height - side * CGFloat(y + 1) + 20, width: 110, height: 110))
                }
            }
        }
    }

    /// The whole of Sooty's window, leaning every way. What's cut off here is cut off on the screen.
    private static func leaning(_ folder: URL) {
        let side = GrokBotButton.panelSize, k: CGFloat = 3, colors = [SootyColor.amber, .allCases.first!]
        let size = NSSize(width: side * k * 8, height: side * k * CGFloat(colors.count))
        save(size, folder.appendingPathComponent("leaning.png")) {
            for (y, color) in colors.enumerated() {
                for i in 0..<8 {
                    let a = CGFloat(i) * .pi / 4, r = NSRect(x: side * k * CGFloat(i), y: side * k * CGFloat(y), width: side * k, height: side * k)
                    NSColor(white: i % 2 == 0 ? 0.93 : 0.86, alpha: 1).setFill(); r.fill()
                    GrokBotButton.whole(color, lean: SootyLean(to: CGPoint(x: cos(a) * 8, y: sin(a) * 8), thin: 0.15, eyes: .zero)).draw(in: r)
                }
            }
        }
    }

    /// The whole of Sooty's window on a call, in every color, with each face it can have then.
    private static func phones(_ folder: URL) {
        let side = GrokBotButton.panelSize, k: CGFloat = 3, moods: [SootyMood] = [.calm, .pleased, .surprised, .thinking], colors = SootyColor.allCases
        let size = NSSize(width: side * k * CGFloat(moods.count), height: side * k * CGFloat(colors.count))
        save(size, folder.appendingPathComponent("headphones.png")) {
            for (y, color) in colors.enumerated() {
                for (x, mood) in moods.enumerated() {
                    let r = NSRect(x: side * k * CGFloat(x), y: side * k * CGFloat(y), width: side * k, height: side * k)
                    NSColor(white: (x + y) % 2 == 0 ? 0.93 : 0.3, alpha: 1).setFill(); r.fill()
                    GrokBotButton.whole(color, mood: mood, calling: true).draw(in: r)
                }
            }
        }
    }

    /// The picture in the README: a smile, a squint, a lean and the headphones.
    private static func row(_ folder: URL) {
        let side = GrokBotButton.panelSize, k: CGFloat = 1.6, step = side * k + 26
        let four = [GrokBotButton.whole(.amber, mood: .pleased), GrokBotButton.whole(.amber, mood: .clench),
                    GrokBotButton.whole(.amber, lean: SootyLean(to: CGPoint(x: -8, y: 0), thin: 0.15, eyes: .zero)),
                    GrokBotButton.whole(.amber, mood: .pleased, calling: true)]
        save(NSSize(width: step * 4 - 26, height: side * k), folder.appendingPathComponent("sooty.png")) {
            for (i, one) in four.enumerated() { one.draw(in: NSRect(x: step * CGFloat(i), y: 0, width: side * k, height: side * k)) }
        }
    }

    private static func save(_ size: NSSize, _ url: URL, _ draw: () -> Void) {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
