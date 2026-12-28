import AppKit
import CoreAudio

/// Tells when somebody is on a call: one app that uses the microphone and plays sound at the same time. macOS says who
/// does, without a permission. Glint hears none of it.
final class CallWatch: @unchecked Sendable {
    /// A running program, and what it does with sound right now.
    struct App: Equatable {
        var pid: pid_t, bundle: String, listens: Bool, plays: Bool

        /// The app it belongs to: a browser's helper and the browser are one. Apple's own names say nothing about that.
        fileprivate var family: String { bundle.isEmpty || bundle.hasPrefix("com.apple.") ? "\(pid)" : bundle.split(separator: ".").prefix(3).joined(separator: ".") }
        /// Waits for "Hey Siri", or takes dictation.
        fileprivate var isApplesEar: Bool {
            let b = bundle.lowercased()
            return ["com.apple.corespeech", "com.apple.siri", "com.apple.assistant", "com.apple.speech", "com.apple.dictation", "com.apple.inputmethod", "com.apple.accessibility"].contains { b.hasPrefix($0) }
        }
    }

    /// Dictation only listens, and music only plays.
    static func isCall(_ apps: [App], me: pid_t) -> Bool {
        let playing = Set(apps.filter(\.plays).map(\.family))
        return apps.contains { $0.listens && counts($0, me: me) && playing.contains($0.family) }
    }

    private static func counts(_ app: App, me: pid_t) -> Bool { app.pid != me && !app.isApplesEar }

    /// A call takes five seconds to count, and three without sound to be over: changing the microphone isn't hanging up.
    struct Steady {
        private var since: TimeInterval?, last: TimeInterval?, on = false

        mutating func look(_ heard: Bool, at now: TimeInterval) -> Bool {
            if heard {
                last = now
                since = since ?? now
                if now - since! >= 5 { on = true }
            } else {
                since = nil
                if let last, now - last > 3 { on = false }
            }
            return on
        }
    }

    // MARK: Asking macOS

    private let tell: @MainActor (Bool) -> Void
    /// Everything below happens here, because the first answer can take a tenth of a second.
    private let queue = DispatchQueue(label: "com.barkimchi.glint.calls", qos: .utility)
    private var names: [AudioObjectID: (pid: pid_t, bundle: String)] = [:]
    private var steady = Steady(), on = false, running = false, waiting = false
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.look() }

    init(tell: @escaping @MainActor (Bool) -> Void) { self.tell = tell }

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            var list = Self.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &list, queue, changed)
            look()
        }
    }

    func stop() {
        queue.async { [self] in
            guard running else { return }
            running = false
            var list = Self.address(kAudioHardwarePropertyProcessObjectList), listens = Self.address(kAudioProcessPropertyIsRunningInput)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &list, queue, changed)
            for id in names.keys { AudioObjectRemovePropertyListenerBlock(id, &listens, queue, changed) }
            names = [:]; steady = Steady()
            // A call that was just told would otherwise arrive after this, and stay.
            if on { on = false; DispatchQueue.main.async { [tell] in MainActor.assumeIsolated { tell(false) } } }
        }
    }

    /// macOS calls when somebody starts or stops listening. In between, nothing runs, unless somebody listens.
    private func look() {
        guard running else { return }
        let ids = Self.ids()
        for id in ids where names[id] == nil {
            names[id] = Self.name(id)
            var listens = Self.address(kAudioProcessPropertyIsRunningInput)
            AudioObjectAddPropertyListenerBlock(id, &listens, queue, changed)
        }
        let left = Set(ids)
        names = names.filter { left.contains($0.key) }
        var apps = ids.map { id in App(pid: names[id]!.pid, bundle: names[id]!.bundle, listens: Self.flag(id, kAudioProcessPropertyIsRunningInput), plays: false) }
        let listens = apps.contains { $0.listens && Self.counts($0, me: getpid()) }
        if listens { for (i, id) in ids.enumerated() { apps[i].plays = Self.flag(id, kAudioProcessPropertyIsRunningOutput) } }
        let now = steady.look(listens && Self.isCall(apps, me: getpid()), at: ProcessInfo.processInfo.systemUptime)
        if now != on {
            on = now
            DispatchQueue.main.async { [tell] in MainActor.assumeIsolated { tell(now) } }
        }
        guard listens || on, !waiting else { return }
        waiting = true
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.waiting = false; self?.look() }
    }

    /// Every program macOS knows from its sound, for the self-test.
    static func apps() -> [App] {
        ids().map { id in
            let n = name(id)
            return App(pid: n.pid, bundle: n.bundle, listens: flag(id, kAudioProcessPropertyIsRunningInput), plays: flag(id, kAudioProcessPropertyIsRunningOutput))
        }
    }

    private static func address(_ what: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func ids() -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &all) == noErr else { return [] }
        return Array(all.prefix(Int(size) / MemoryLayout<AudioObjectID>.size)) // one may have quit in between
    }

    private static func flag(_ id: AudioObjectID, _ what: AudioObjectPropertySelector) -> Bool {
        var a = address(what), v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr && v != 0
    }

    private static func name(_ id: AudioObjectID) -> (pid: pid_t, bundle: String) {
        var a = address(kAudioProcessPropertyPID), pid: pid_t = 0, size = UInt32(MemoryLayout<pid_t>.size)
        _ = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &pid)
        a.mSelector = kAudioProcessPropertyBundleID
        var bundle: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let ok = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &bundle) == noErr
        return (pid, ok ? bundle?.takeRetainedValue() as String? ?? "" : "")
    }
}

/// Headphones for a call: a wide pad on two thinner arms, and boxy black cups seen from their edge, the way they sit on
/// a head. In points, y down, around Sooty's middle.
enum SootyPhones {
    static func draw(in g: CGContext) {
        let arm = CGMutablePath(), pad = CGMutablePath(), shine = CGMutablePath()
        arm.move(to: CGPoint(x: -31, y: -9)); arm.addCurve(to: CGPoint(x: 31, y: -9), control1: CGPoint(x: -31, y: -43), control2: CGPoint(x: 31, y: -43))
        pad.move(to: CGPoint(x: -24.6, y: -25.3)); pad.addCurve(to: CGPoint(x: 24.6, y: -25.3), control1: CGPoint(x: -12.7, y: -37.5), control2: CGPoint(x: 12.7, y: -37.5))
        shine.move(to: CGPoint(x: -14, y: -33.9)); shine.addCurve(to: CGPoint(x: 14, y: -33.9), control1: CGPoint(x: -5, y: -36.2), control2: CGPoint(x: 5, y: -36.2))
        g.setLineCap(.round)
        for (path, color, width) in [(arm, 0x77777F, 4.4), (pad, 0x77777F, 8), (arm, 0x242427, 3.2), (pad, 0x242427, 6.8), (shine, 0x5E5E66, 0.9)] as [(CGPath, Int, CGFloat)] {
            line(path, color, width, in: g)
        }
        for side in [-1, 1] as [CGFloat] {
            g.saveGState()
            g.scaleBy(x: side, y: 1)
            g.translateBy(x: 31, y: 1.5); g.rotate(by: -3 * .pi / 180); g.translateBy(x: -33, y: -1.5)
            box(CGRect(x: 23.6, y: -8.2, width: 8, height: 19.4), 3.4, 0x111113, 0x55555C, 0.6, in: g)
            box(CGRect(x: 37, y: -6, width: 3, height: 15), 1.3, 0x141416, 0x77777F, 0.6, in: g)
            box(CGRect(x: 29, y: -10.5, width: 9, height: 24), 2.6, 0x2A2A2E, 0x77777F, 0.8, in: g)
            line(CGPath.straight(31.8, -7.6, 10.6), 0x4D4D54, 0.7, in: g)
            line(CGPath.straight(35.2, -7, -1), 0x8B8B94, 0.9, in: g)
            if side < 0 {
                g.setFillColor(color(0xE2362B))
                g.fillEllipse(in: CGRect(x: 35 - 1.05, y: 10.2 - 1.05, width: 2.1, height: 2.1))
            }
            g.restoreGState()
        }
    }

    private static func color(_ hex: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private static func line(_ path: CGPath, _ hex: Int, _ width: CGFloat, in g: CGContext) {
        g.addPath(path); g.setStrokeColor(color(hex)); g.setLineWidth(width); g.strokePath()
    }

    private static func box(_ r: CGRect, _ round: CGFloat, _ fill: Int, _ edge: Int, _ width: CGFloat, in g: CGContext) {
        let p = CGPath(roundedRect: r, cornerWidth: min(round, r.width / 2), cornerHeight: round, transform: nil)
        g.addPath(p); g.setFillColor(color(fill)); g.fillPath()
        line(p, edge, width, in: g)
    }
}

private extension CGPath {
    static func straight(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGPath {
        let p = CGMutablePath(); p.move(to: CGPoint(x: x, y: from)); p.addLine(to: CGPoint(x: x, y: to)); return p
    }
}
