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
        faces(); acts(); smiles(); welcomes(); flashes(); drags(); calls(); fades(); leaves(); lines()
        if let pictures { sheet(pictures); leaning(pictures); phones(pictures); row(pictures); noteSheet(pictures) }
        notes(); hints()
        Task { @MainActor in
            await reading()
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

    // MARK: The line being typed on

    private static func lines() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 875), far = NSPoint(x: 100, y: 100)
        func circle(_ x: CGFloat, _ y: CGFloat) -> NSRect { NSRect(x: x, y: y, width: 57, height: 57) }
        /// The cursor on a line 18 points tall.
        func caret(_ x: CGFloat, _ y: CGFloat) -> NSRect { NSRect(x: x, y: y, width: 0, height: 18) }
        func off(_ line: NSRect, _ c: NSRect, in v: NSRect = screen, pointer: NSPoint? = nil) -> NSRect? {
            SootyLine.off(line: line, circle: c, visible: v, pointer: pointer ?? far)
        }
        let c = circle(600, 400), line = caret(590, c.midY - 9), down = off(line, c)
        log("slides straight down, clear below the line ok=\(down == circle(600, line.minY - 16 - 57))")
        let low = circle(600, 30), lowLine = caret(590, low.midY - 9), up = off(lowLine, low)
        log("up when there's no room below ok=\(up == circle(600, lowLine.maxY + 16))")
        let short = NSRect(x: 0, y: 0, width: 1440, height: 130), mid = circle(600, 36)
        log("stays where it is when neither fits ok=\(off(caret(590, 56), mid, in: short) == nil && down != nil)")
        let edge = circle(1420, 400), inside = off(caret(1425, edge.midY - 9), edge)
        log("stays on the screen near its edge ok=\(inside.map { screen.contains($0) && $0.maxX == screen.maxX && $0.maxY == edge.midY - 9 - 16 } == true)")
        let beside = caret(c.maxX + 14, c.midY - 9), farther = caret(c.maxX + 15, c.midY - 9), over = caret(c.midX, c.maxY + 14), higher = caret(c.midX, c.maxY + 15)
        log("moves within fourteen points of its circle, not farther ok=\(off(beside, c) != nil && off(farther, c) == nil && off(over, c) != nil && off(higher, c) == nil)")
        let under = NSPoint(x: down?.midX ?? 0, y: down?.midY ?? 0), other = off(line, c, pointer: under)
        log("never lands under the pointer ok=\(other == circle(600, line.maxY + 16))")
        let selection = NSRect(x: 200, y: 360, width: 700, height: 100), clearOf = off(selection, c)
        log("never lands on what's selected ok=\(clearOf.map { !$0.intersects(selection) } == true)")

        // Accessibility counts down from the main screen's top, AppKit up from its bottom.
        let main = NSRect(x: 0, y: 0, width: 1440, height: 900)
        func flip(_ x: CGFloat, _ y: CGFloat) -> NSRect { SootyLine.flipped(CGRect(x: x, y: y, width: 2, height: 18), mainHeight: 900) }
        func on(_ r: NSRect, _ s: NSRect) -> Bool { s.contains(r) && SootyLine.sound(r, on: [main, s]) }
        log("flips on the main screen ok=\(flip(100, 0) == NSRect(x: 100, y: 882, width: 2, height: 18) && flip(100, 882).minY == 0)")
        log("on a screen above ok=\(on(flip(100, -500), NSRect(x: 0, y: 900, width: 1920, height: 1080)) && flip(100, -500).minY == 1382)")
        log("on a screen below ok=\(on(flip(100, 1200), NSRect(x: 0, y: -1080, width: 1920, height: 1080)) && flip(100, 1200).minY == -318)")
        log("on a screen to the left, and lower ok=\(on(flip(-900, 1000), NSRect(x: -1920, y: -300, width: 1920, height: 1080)) && flip(-900, 1000).origin == NSPoint(x: -900, y: -118))")
        func sound(_ r: NSRect) -> Bool { SootyLine.sound(r, on: [main]) }
        log("a cursor with no width counts ok=\(sound(caret(100, 100)))")
        let odd = [NSRect(x: 100, y: 100, width: 5, height: 0), NSRect(x: 100, y: 100, width: 5, height: 201), caret(3000, 100), caret(100, -18), NSRect(x: CGFloat.infinity, y: 100, width: 0, height: 18)]
        log("no height, too tall or off every screen is no line ok=\(odd.allSatisfy { !sound($0) } && sound(NSRect(x: 100, y: 100, width: 5, height: 200)))")

        // The character before stands in for a cursor that has no place of its own.
        func asked(_ at: Int, _ length: Int, _ answers: [CGRect?]) -> (CGRect?, [String]) {
            var left = answers, ranges: [String] = []
            let r = SootyLine.bounds(of: CFRange(location: at, length: length)) { ranges.append("\($0.location)+\($0.length)"); return left.isEmpty ? nil : left.removeFirst() }
            return (r, ranges)
        }
        let good = CGRect(x: 5, y: 5, width: 0, height: 18), before = CGRect(x: 1, y: 5, width: 7, height: 18)
        let first = asked(9, 0, [good]), second = asked(9, 0, [.zero, before]), third = asked(9, 0, [nil, before])
        log("asks about the cursor, then about the character before it ok=\(first == (good, ["9+0"]) && second == (before, ["9+0", "8+1"]) && third == (before, ["9+0", "8+1"]))")
        let start = asked(0, 0, [.zero]), picked = asked(3, 4, [nil])
        log("with nothing before it, or with text picked, that's all ok=\(start.0 == nil && start.1 == ["0+0"] && picked.0 == nil && picked.1 == ["3+4"])")

        // One question at a time, not often, and an old answer is dropped.
        var s = SootyStepAside()
        let one = s.ask(at: 10, from: c), meanwhile = s.ask(at: 10.3, from: c)
        let counts = s.answered(at: 10.35, from: c)
        log("one question at a time ok=\(one && !meanwhile && counts)")
        let soon = s.ask(at: 20, from: c), quick = s.answered(at: 20.01, from: c), again = s.ask(at: 20.2, from: c), later = s.ask(at: 20.25, from: c)
        log("four times a second at most ok=\(soon && quick && !again && later)")
        log("an answer half a second late is dropped ok=\(!s.answered(at: 20.8, from: c))")
        let moved = s.ask(at: 30, from: c) && !s.answered(at: 30.1, from: c.offsetBy(dx: 0, dy: -1))
        let hid = s.ask(at: 31, from: c) && !s.answered(at: 31.1, from: nil)
        log("so is one that comes after it moved or hid ok=\(moved && hid)")
        s.slid(at: 40)
        log("one slide in two seconds ok=\(!s.ask(at: 41.9, from: c) && s.ask(at: 42, from: c))")
        _ = s.answered(at: 42, from: c)
        log("a clock set back doesn't strand it ok=\(s.ask(at: 5, from: c))")

        log("Glint itself in front isn't asked, nor is no app at all ok=\(SootyLine.other(41, me: 7) == 41 && SootyLine.other(7, me: 7) == nil && SootyLine.other(nil, me: 7) == nil)")

        // In a made-up world nothing real is asked, not even whether Glint may.
        let was = GrokBotButton.test, questions = SootyLine.questions
        var consulted = false, got: NSRect?
        GrokBotButton.test = GrokBotTestInput(pointer: .zero)
        GrokBotButton.test?.screens = [main]
        GrokBotButton.test?.caret = line
        let asks = GrokBotButton.findLine(trusted: { consulted = true; return true }) { got = $0 }
        log("made up, the line is the made-up one ok=\(asks && got == line && GrokBotButton.test?.lineAsks == 1 && !consulted && SootyLine.questions == questions)")
        GrokBotButton.test = nil
        let without = GrokBotButton.findLine(trusted: { consulted = true; return false }) { _ in }
        log("without Accessibility access nothing is asked ok=\(!without && consulted && SootyLine.questions == questions)")
        GrokBotButton.test = was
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
        await wait(1) // long enough that the last key no longer counts as typing
        let out = !GrokBotButton.isVisible && !GrokBotButton.isFaded
        GrokBotButton.test?.busy = false
        await wait(0.5)
        log("on screen fades under a resting pointer, and is whole after being hidden ok=\(under && out && whole()) under=\(under) out=\(out)")

        // Glint is done before they stop typing.
        await types(1.8)
        let faintFirst = faint()
        GrokBotButton.test?.sinceKey = 0
        GrokBotButton.test?.busy = true
        await wait(0.4)
        let wasHidden = !GrokBotButton.isVisible
        GrokBotButton.test?.busy = false
        await wait(0.7)
        log("on screen comes back faded while they're still typing ok=\(faintFirst && wasHidden && faint()) faded=\(faintFirst) hidden=\(wasHidden)")
        GrokBotButton.test?.sinceKey = 1000
        await wait(1)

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

        await onScreenNotes()
        await onScreenLine()
    }

    /// Typing where Sooty is, with a made-up line.
    private static func onScreenLine() async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        guard let f = NSScreen.main?.visibleFrame else { return }
        let middle = NSPoint(x: f.midX, y: f.midY), nudged = NSPoint(x: f.midX + 6, y: f.midY)
        GrokBotSettings.movement = .following
        GrokBotButton.test = GrokBotTestInput(pointer: middle, available: [.skydive])
        GrokBotButton.start()
        /// The pointer moves, Sooty comes to it and the pointer rests there.
        func settles(_ p: NSPoint) async -> NSRect {
            GrokBotButton.test?.sinceKey = 1000
            GrokBotButton.test?.pointer = NSPoint(x: p.x - 200, y: p.y)
            await wait(0.2)
            GrokBotButton.test?.pointer = p
            await wait(2.5)
            return GrokBotButton.circleOnScreen() ?? .zero
        }
        /// A cursor right where Sooty is.
        func line(at c: NSRect) -> NSRect { NSRect(x: c.minX - 5, y: c.midY - 9, width: 0, height: 18) }
        func below(_ l: NSRect) -> Bool { GrokBotButton.circleOnScreen().map { abs($0.maxY - (l.minY - 16)) < 1 } == true }

        for mode in [GrokBotMovement.following, .halfway] {
            GrokBotSettings.movement = mode
            let c = await settles(middle), l = line(at: c)
            GrokBotButton.test?.caret = l
            GrokBotButton.test?.sinceKey = 0
            var floated = false
            for _ in 0..<80 where !below(l) {
                await wait(0.025)
                floated = floated || (GrokBotButton.isGliding && GrokBotButton.passesClicks)
            }
            await wait(1)
            let off = below(l) && GrokBotButton.isFaded && abs(GrokBotButton.alpha - SootyManners.faded) < 0.01 && GrokBotButton.passesClicks
            let back = await settles(nudged)
            let beside = GrokBotButton.circleFrame(cursor: nudged, visible: f)
            let home = abs(back.minX - beside.minX) < 1 && abs(back.minY - beside.minY) < 1 && GrokBotButton.alpha == 1 && !GrokBotButton.passesClicks
            log("on screen \(mode.rawValue) slides off the line while typing, and comes back with the pointer ok=\(floated && off && home) floated=\(floated) off=\(off) home=\(home)")
        }

        GrokBotSettings.movement = .following
        GrokBotGlobe.forcedReduceMotion = true
        var c = await settles(middle)
        GrokBotButton.test?.caret = line(at: c)
        GrokBotButton.test?.sinceKey = 0
        var floated = false
        for _ in 0..<80 where !below(line(at: c)) { await wait(0.025); floated = floated || GrokBotButton.isGliding }
        log("on screen with Reduce Motion it's simply there ok=\(below(line(at: c)) && !floated)")
        GrokBotGlobe.forcedReduceMotion = nil

        c = await settles(middle)
        GrokBotButton.test?.lineAsks = 0
        GrokBotButton.test?.caret = nil // no line, so it goes on asking
        await wait(1)
        let idle = GrokBotButton.test?.lineAsks == 0
        GrokBotButton.test?.sinceKey = 0
        await wait(3)
        let asks = GrokBotButton.test?.lineAsks ?? 0
        log("on screen asks only while typing, four times a second at most ok=\(idle && asks >= 5 && asks <= 9) asks=\(asks)")

        c = await settles(middle)
        GrokBotSettings.movement = .stagnant
        await wait(0.5)
        c = GrokBotButton.circleOnScreen() ?? .zero
        GrokBotButton.test?.lineAsks = 0
        GrokBotButton.test?.caret = line(at: c)
        GrokBotButton.test?.sinceKey = 0
        await wait(2.5)
        log("on screen stays put in Stagnant and asks nothing ok=\(GrokBotButton.circleOnScreen() == c && GrokBotButton.test?.lineAsks == 0 && GrokBotButton.isFaded)")
        GrokBotSettings.movement = .following
        GrokBotButton.stop()
    }

    /// The offer after a screenshot, with a real reading of a made-up picture.
    private static func onScreenNotes() async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        guard let f = NSScreen.main?.visibleFrame else { return }
        GrokBotSettings.movement = .stagnant
        GrokBotSettings.pinnedOrigin = NSPoint(x: f.midX, y: f.midY)
        let away = NSPoint(x: f.minX + 60, y: f.minY + 60)
        GrokBotButton.test = GrokBotTestInput(pointer: away, available: [.skydive])
        GrokBotButton.start()
        await wait(0.8)
        let words = pictures()[0].image, photo = pictures()[4].image
        /// An area screenshot: Glint is busy, the shot is taken, and Sooty comes back.
        func shoot(_ image: CGImage) async {
            GrokBotButton.test?.busy = true
            await wait(0.3)
            GrokBotButton.snapped(image)
            GrokBotButton.test?.busy = false
            await wait(1.5)
        }
        func shows() -> Bool { GrokBotButton.note?.text == "Copy its text" }

        await shoot(words)
        let offered = shows() && GrokBotButton.test?.copied.isEmpty == true
        let beside = GrokBotButton.noteFrame.map { n in GrokBotButton.circleOnScreen().map { !n.intersects($0) } == true } == true
        GrokBotButton.pressNote()
        await wait(0.3)
        let copied = GrokBotButton.note?.text == "Copied" && GrokBotButton.test?.copied.first?.contains("harbour") == true && GrokBotButton.worn == .pleased
        await wait(1.2)
        log("on screen offers the text, copies it on a click, and goes ok=\(offered && beside && copied && GrokBotButton.note == nil) offered=\(offered) beside=\(beside) copied=\(copied)")

        await shoot(photo)
        log("on screen offers nothing for a photo ok=\(GrokBotButton.note == nil)")
        await shoot(words)
        await wait(3.5)
        let there = shows()
        await wait(2)
        log("on screen a note left alone goes away ok=\(there && GrokBotButton.note == nil && GrokBotButton.test?.copied.count == 1)")

        var gone: [Bool] = []
        func leaves(_ what: () async -> Void) async {
            await shoot(words)
            let was = shows()
            await what()
            await wait(0.3)
            gone.append(was && GrokBotButton.note == nil)
        }
        await leaves { GrokBotButton.test?.busy = true }
        GrokBotButton.test?.busy = false
        await leaves { GrokBotButton.test?.calling = true }
        GrokBotButton.test?.calling = false
        await leaves { GrokBotButton.test?.sinceKey = 0; await wait(1.8) }
        GrokBotButton.test?.sinceKey = 1000
        GrokBotButton.test?.pointer = NSPoint(x: away.x + 20, y: away.y)
        await leaves { GrokBotButton.drag(to: NSPoint(x: f.midX + 40, y: f.midY + 40)); GrokBotButton.finishDrag() }
        await leaves { GrokBotButton.menuOpened() }
        GrokBotButton.menuClosed()
        await leaves { GrokBotButton.stop() }
        GrokBotButton.start()
        await wait(0.5)
        log("on screen the note leaves when Sooty hides, fades, is dragged, gets a call, a menu or is switched off ok=\(gone == Array(repeating: true, count: 6)) \(gone)")

        GrokBotSettings.movement = .following
        await wait(1.2)
        await shoot(words)
        let held = GrokBotButton.circleOnScreen()
        GrokBotButton.test?.pointer = NSPoint(x: f.midX - 200, y: f.midY - 100)
        await wait(1.5)
        let still = shows() && GrokBotButton.circleOnScreen() == held
        GrokBotButton.pressNote()
        await wait(3)
        log("on screen holds still while the note shows, and floats over afterwards ok=\(still && GrokBotButton.circleOnScreen() != held)")

        SootyHint.taken()
        await shoot(words)
        await shoot(words) // replaces the first, which doesn't count
        await wait(5.5)
        await shoot(words)
        let second = shows()
        await wait(5.5)
        await shoot(words)
        log("on screen stops offering after two notes left alone ok=\(second && GrokBotButton.note == nil) second=\(second)")
        GrokBotButton.test?.ahead += 86_400
        await shoot(words)
        log("on screen offers again the next day ok=\(shows())")
        GrokBotButton.stop()
    }

    // MARK: The note

    private static func notes() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 875), pill = NSSize(width: 130, height: 32)
        func circle(_ x: CGFloat, _ y: CGFloat) -> NSRect { NSRect(x: x, y: y, width: 57, height: 57) }
        func at(_ c: NSRect, in v: NSRect = screen, _ size: NSSize = pill) -> NSRect { SootyNote.frame(size, beside: c, in: v) }
        let c = circle(500, 400), right = at(c)
        log("the note sits right of Sooty, level with it ok=\(right.minX == c.maxX + 8 && right.midY == c.midY && right.size == pill)")
        let edge = circle(1370, 400), left = at(edge)
        log("left when there's no room ok=\(left.maxX == edge.minX - 8 && left.midY == edge.midY)")
        let narrow = NSRect(x: 0, y: 0, width: 200, height: 875), low = circle(70, 100), above = at(low, in: narrow)
        log("above when neither side fits ok=\(above.minY == low.maxY + 8 && above.midX == low.midX)")
        let high = circle(70, 810), below = at(high, in: narrow)
        log("below when there's no room above either ok=\(below.maxY == high.minY - 8 && below.midX == high.midX)")
        let second = NSRect(x: -1920, y: -200, width: 1920, height: 1055)
        var corners: [Bool] = []
        for v in [screen, second, narrow] {
            for x in [0, 1] as [CGFloat] {
                for y in [0, 1] as [CGFloat] {
                    let spot = circle(v.minX + (v.width - 57) * x, v.minY + (v.height - 57) * y)
                    let r = at(spot, in: v)
                    corners.append(!r.isEmpty && v.contains(r))
                }
            }
        }
        log("always on the screen ok=\(corners.allSatisfy { $0 })")

        // The offer waits for both the reading and Sooty, and not for long.
        var o = SootyOffer()
        let one = o.shot(at: 10)
        let unread = o.take(at: 10.2, ready: true)
        o.read(one, text: "words", at: 10.3)
        let unready = o.take(at: 10.5, ready: false)
        let given = o.take(at: 11, ready: true), again = o.take(at: 11.1, ready: true)
        log("offers once, when it's read and Sooty is ready ok=\(unread == nil && unready == nil && given == "words" && again == nil && !o.isWaiting)")
        let two = o.shot(at: 20); o.read(two, text: "late", at: 20)
        log("nothing later than three seconds after the shot was read ok=\(o.take(at: 23.1, ready: true) == nil && !o.isWaiting)")
        let slow = o.shot(at: 30); _ = o.take(at: 75, ready: true); o.read(slow, text: "slow", at: 75.5)
        log("a slow first reading is still offered ok=\(o.take(at: 76, ready: true) == "slow" && !o.isWaiting)")
        let stuck = o.shot(at: 100); _ = o.take(at: 191, ready: true); o.read(stuck, text: "stuck", at: 192)
        log("but not when it takes too long ok=\(o.take(at: 192, ready: true) == nil && !o.isWaiting)")
        let old = o.shot(at: 40), new = o.shot(at: 41)
        o.read(old, text: "old", at: 41)
        let stale = o.take(at: 41.1, ready: true)
        o.read(new, text: "new", at: 41.1)
        log("a newer screenshot replaces the older one ok=\(stale == nil && o.take(at: 41.2, ready: true) == "new")")
        let photo = o.shot(at: 50); o.read(photo, text: nil, at: 50)
        let none = o.take(at: 50.1, ready: true) == nil && !o.isWaiting
        let dropped = o.shot(at: 60); o.drop(); o.read(dropped, text: "gone", at: 60)
        log("nothing is kept for a picture without words, or once it's dropped ok=\(none && o.take(at: 60.1, ready: true) == nil && !o.isWaiting)")

        /// `count` lines of `words` words, each this wide and tall.
        func lines(_ count: Int, _ words: Int, _ w: CGFloat, _ h: CGFloat) -> [OCR.Line] {
            (0..<count).map { i in OCR.Line(text: Array(repeating: "word", count: words).joined(separator: " "), box: CGRect(x: 0, y: CGFloat(i) * h, width: w, height: h)) }
        }
        log("ten words filling the picture are mostly words ok=\(SootyOffer.mostlyWords(lines(5, 2, 0.8, 0.1)))")
        log("nine aren't, however big ok=\(!SootyOffer.mostlyWords(lines(9, 1, 1, 0.1)))")
        log("small print on a big picture isn't ok=\(!SootyOffer.mostlyWords(lines(5, 2, 0.1, 0.02)))")

        log("a picture under forty points tall isn't read ok=\(!SootyOffer.tallEnough(pixels: 79, scale: 2) && SootyOffer.tallEnough(pixels: 80, scale: 2) && SootyOffer.tallEnough(pixels: 40, scale: 1))")

        // The note itself.
        var clicks = 0
        let offer = SootyNote(symbol: "doc.on.doc", text: "Copy its text", stays: 6, click: { clicks += 1; return SootyNote(symbol: "checkmark", text: "Copied", stays: 1.1) })
        let view = SootyNoteView(offer), panel = SootyNotePanel(view)
        var next: SootyNote?
        view.onClick = { next = view.note.click?() }
        let pressed = view.accessibilityPerformPress()
        log("pressing it does what a click does, and says what's next ok=\(pressed && clicks == 1 && next?.text == "Copied" && next?.stays == 1.1)")
        log("it's a button named by its words ok=\(view.isAccessibilityElement() && view.accessibilityRole() == .button && view.accessibilityLabel() == "Copy its text")")
        log("the first click counts ok=\(view.acceptsFirstMouse(for: nil))")
        log("never takes the keyboard or the front ok=\(!panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel) && panel.level == .statusBar && !panel.hidesOnDeactivate)")
        let size = view.pill, wider = SootyNoteView(SootyNote(symbol: "doc.on.doc", text: "Copy its text, all of it", stays: 6)).pill
        log("one line, as wide as its words ok=\(size.height == 32 && size.width > 100 && size.width < 160 && wider.width > size.width && wider.height == 32) \(size)")
        log("light and dark look different ok=\(noteShot(view, .aqua) != noteShot(view, .darkAqua) && noteShot(view, .aqua) != nil)")
    }

    private static func noteShot(_ view: NSView, _ look: NSAppearance.Name) -> Data? {
        view.appearance = NSAppearance(named: look)
        guard !view.bounds.isEmpty, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.tiffRepresentation
    }

    // MARK: Taking a hint

    private static func hints() {
        func forget() { GrokBotSettings.d.removePersistentDomain(forName: suite) }
        /// This day or a later one, at this hour.
        func at(_ hour: Int, day: Int = 0, minute: Int = 0) -> Date {
            let start = Calendar.current.date(from: DateComponents(year: 2030, month: 5, day: 14 + day, hour: hour, minute: minute))!
            return start
        }
        func quiet(_ when: Date) -> Bool { SootyHint.quiet(at: when) }

        forget()
        SootyHint.leftAlone(at: at(9))
        let once = quiet(at(9, minute: 1))
        SootyHint.leftAlone(at: at(11))
        log("quiet after two notes left alone, not after one ok=\(!once && quiet(at(11, minute: 1)))")
        log("and still quiet that evening ok=\(quiet(at(23, minute: 59)))")
        log("offers again after midnight ok=\(!quiet(at(0, day: 1, minute: 1)))")
        SootyHint.leftAlone(at: at(9, day: 1))
        log("and starts from zero then ok=\(!quiet(at(9, day: 1, minute: 1)))")

        forget()
        SootyHint.leftAlone(at: at(9))
        SootyHint.taken()
        SootyHint.leftAlone(at: at(10))
        let between = quiet(at(10, minute: 1))
        SootyHint.leftAlone(at: at(11))
        log("taking one in between starts the count over ok=\(!between && quiet(at(11, minute: 1)))")

        forget()
        SootyHint.leftAlone(at: at(9, day: 3)); SootyHint.leftAlone(at: at(10, day: 3))
        log("a clock set back doesn't keep it quiet ok=\(quiet(at(11, day: 3)) && !quiet(at(9, day: 1)) && !quiet(at(9, day: 1, minute: 5)))")

        // What the offer itself counts. One that's replaced or swept away is just dropped, and nothing is called.
        forget()
        GrokBotButton.test = GrokBotTestInput(pointer: .zero)
        var offers = (0..<3).map { GrokBotButton.offering("words \($0)") }
        offers[0].ranOut()
        offers.removeAll()
        let replaced = !quiet(Date())
        GrokBotButton.offering("words").ranOut()
        log("a note that ran out counts, a dropped one doesn't ok=\(replaced && quiet(Date()))")
        log("nothing is read while quiet ok=\(!GrokBotButton.couldOffer)")
        GrokBotButton.test?.ahead = 86_400 * 2
        log("and is again later ok=\(GrokBotButton.couldOffer)")
        let on = GrokBotSettings.offersText
        GrokBotSettings.offersText = false
        let off = !GrokBotButton.couldOffer
        GrokBotSettings.offersText = true
        log("the offer can be turned off ok=\(on && off && GrokBotButton.couldOffer)")
        forget()
        GrokBotButton.test?.ahead = 0
        let first = GrokBotButton.offering("one"), second = GrokBotButton.offering("two"), third = GrokBotButton.offering("three")
        first.ranOut()
        let done = second.click?()
        done?.ranOut()
        third.ranOut()
        log("a click resets it, and Copied running out doesn't count ok=\(!quiet(Date()) && done?.text == "Copied" && GrokBotButton.test?.copied == ["two"])")
        GrokBotButton.test = nil
        forget()
    }

    // MARK: Reading a screenshot

    /// A made-up screenshot, drawn off the screen at two pixels to the point.
    private static func picture(_ width: CGFloat, _ height: CGFloat, _ back: NSColor, _ draw: () -> Void) -> CGImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: Int(height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        back.setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    /// Writes `text` with its top this far down.
    private static func write(_ text: String, _ x: CGFloat, _ down: CGFloat, in height: CGFloat, size: CGFloat = 15, _ color: NSColor = .black, mono: Bool = false) {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        (text as NSString).draw(at: NSPoint(x: x, y: height - down - size * 1.25), withAttributes: [.font: font, .foregroundColor: color])
    }

    private static func pictures() -> [(name: String, words: Bool, image: CGImage)] {
        let paragraph = picture(560, 190, .white) {
            for (i, line) in ["The harbour was quiet before the first ferry came in, and the", "gulls had the whole pier to themselves. A man in a green coat",
                              "set out his chairs one at a time, wiping each with a cloth that", "had seen many mornings. By eight the smell of bread reached",
                              "the water, and the clerks from the customs house began to", "queue, talking about the weather and the price of coal."].enumerated() {
                write(line, 24, 20 + CGFloat(i) * 26, in: 190)
            }
        }
        let code = picture(620, 360, NSColor(white: 0.12, alpha: 1)) {
            for (i, line) in ["struct Ferry {", "    let name: String", "    var seats: Int = 40", "    var booked: [Passenger] = []", "",
                              "    var isFull: Bool { booked.count >= seats }", "", "    mutating func board(_ rider: Passenger) -> Bool {",
                              "        guard !isFull else { return false }", "        booked.append(rider)", "        return true", "    }", "}"].enumerated() {
                write(line, 20, 16 + CGFloat(i) * 25, in: 360, size: 13, NSColor(white: 0.9, alpha: 1), mono: true)
            }
        }
        let page = picture(900, 700, .white) {
            write("Home    Timetable    Fares    Contact", 40, 24, in: 700)
            write("Crossing the bay this winter", 40, 70, in: 700, size: 30)
            NSGradient(starting: .systemTeal, ending: .systemIndigo)!.draw(in: NSRect(x: 40, y: 220, width: 820, height: 350), angle: 60)
            for (i, line) in ["Boats leave every half hour from the north pier until the last light.", "Bicycles travel free, and dogs are welcome on the open deck.",
                              "Buy a ticket on board or at the kiosk beside the clock tower."].enumerated() {
                write(line, 40, 510 + CGFloat(i) * 26, in: 700)
            }
        }
        let buttons = picture(760, 96, NSColor(white: 0.93, alpha: 1)) {
            for (i, name) in ["New File", "Open Recent", "Save Draft", "Share Link", "Print View", "Get Info"].enumerated() {
                NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: 16 + CGFloat(i) * 124, y: 30, width: 108, height: 36), xRadius: 8, yRadius: 8).fill()
                write(name, 34 + CGFloat(i) * 124, 40, in: 96, size: 13)
            }
        }
        let photo = picture(900, 640, .systemBlue) {
            NSGradient(starting: .systemOrange, ending: .systemPurple)!.draw(in: NSRect(x: 0, y: 0, width: 900, height: 640), angle: 90)
            NSColor.systemGreen.setFill(); NSBezierPath(ovalIn: NSRect(x: -120, y: -300, width: 700, height: 500)).fill()
            NSColor.systemYellow.setFill(); NSBezierPath(ovalIn: NSRect(x: 640, y: 440, width: 130, height: 130)).fill()
            for (name, x, y) in [("North Pier", 80.0, 90.0), ("Old Lighthouse", 610, 230), ("Fish Market", 300, 340), ("Ferry Stop", 120, 470), ("Coal Wharf", 640, 560)] {
                write(name, x, y, in: 640, .white)
            }
        }
        return [("a paragraph", true, paragraph), ("a code window", true, code), ("a web page with a picture", false, page), ("a row of buttons", false, buttons), ("a photo with labels", false, photo)]
    }

    private static func reading() async {
        // A code in the picture comes first in the text, and is no line of it.
        let coded = picture(500, 300, .white) {
            let filter = CIFilter(name: "CIQRCodeGenerator")!
            filter.setValue(Data("ferry-ticket-12".utf8), forKey: "inputMessage")
            let small = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
            NSImage(size: small.extent.size, flipped: false) { r in
                NSGraphicsContext.current?.cgContext.draw(CIContext().createCGImage(small, from: small.extent)!, in: r); return true
            }.draw(in: NSRect(x: 20, y: 60, width: 180, height: 180))
            write("Show this at the gate", 230, 130, in: 300)
        }
        let both = await OCR.read(coded), plain = await OCR.recognize(coded)
        log("a code comes first, then the lines ok=\(both.text == plain && both.text == "ferry-ticket-12\nShow this at the gate" && both.lines.map(\.text) == ["Show this at the gate"])")

        for one in pictures() {
            let read = await OCR.read(one.image)
            let words = read.lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
            let share = read.lines.reduce(0) { $0 + $1.box.width * $1.box.height }
            let text = await OCR.recognize(one.image)
            log("reads \(one.name) the same both ways ok=\(!read.text.isEmpty && read.text == text && read.lines.map(\.text).joined(separator: "\n") == read.text)")
            // A web page can go either way, so it's only measured.
            let right = one.name.contains("web") || SootyOffer.mostlyWords(read.lines) == one.words
            log("\(one.name): \(one.words ? "" : "not ")mostly words ok=\(right) words=\(words) share=\(String(format: "%.3f", share))")
        }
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

    /// The note beside Sooty, light and dark, on either side, offering and done.
    private static func noteSheet(_ folder: URL) {
        let cell = NSSize(width: 300, height: 120), side = GrokBotButton.panelSize
        for (name, look, back) in [("light", NSAppearance.Name.aqua, NSColor(white: 0.9, alpha: 1)), ("dark", .darkAqua, NSColor(white: 0.14, alpha: 1))] {
            let notes = [("doc.on.doc", "Copy its text"), ("checkmark", "Copied")]
            save(NSSize(width: cell.width * 2, height: cell.height * 2), folder.appendingPathComponent("note-\(name).png")) {
                back.setFill(); NSRect(x: 0, y: 0, width: cell.width * 2, height: cell.height * 2).fill()
                for (row, one) in notes.enumerated() {
                    for column in 0..<2 {
                        let area = NSRect(x: cell.width * CGFloat(column), y: cell.height * CGFloat(1 - row), width: cell.width, height: cell.height)
                        // In the right column Sooty is at the edge, so the note goes to its left.
                        let x = column == 0 ? area.minX + 30 : area.maxX - 30 - GrokBotButton.size
                        let circle = NSRect(x: x, y: area.midY - GrokBotButton.size / 2, width: GrokBotButton.size, height: GrokBotButton.size)
                        GrokBotButton.whole(.amber, mood: row == 0 ? .calm : .pleased)
                            .draw(in: NSRect(x: circle.midX - side / 2, y: circle.midY - side / 2, width: side, height: side))
                        let view = SootyNoteView(SootyNote(symbol: one.0, text: one.1, stays: 6))
                        view.appearance = NSAppearance(named: look)
                        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                        view.cacheDisplay(in: view.bounds, to: rep)
                        let at = SootyNote.frame(view.pill, beside: circle, in: area).insetBy(dx: -SootyNoteView.pad, dy: -SootyNoteView.pad)
                        rep.draw(in: at, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    }
                }
            }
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
