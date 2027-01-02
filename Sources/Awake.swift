import AppKit
import IOKit.pwr_mgt

/// Keeps the screen on, and the Mac with it, until a set time. It only asks macOS not to sleep: no key and no pointer
/// is ever pretended, so to every app they're as away as they are. Glint quitting ends it.
@MainActor
enum Awake {
    nonisolated static let most: TimeInterval = 86400, choices: [TimeInterval] = [3600, 7200, 14400, 28800]
    static let changed = Notification.Name("GlintAwakeChanged")
    private(set) static var until: Date?
    private static var ids: [IOPMAssertionID] = [], turn = 0
    static var isOn: Bool { until.map { $0 > Date() } == true }

    /// How long the shortcut keeps it on: what they picked last.
    static var usual: TimeInterval {
        get { let v = UserDefaults.standard.double(forKey: "awake.usual"); return choices.contains(v) ? v : 7200 }
        set { UserDefaults.standard.set(newValue, forKey: "awake.usual") }
    }

    /// False when macOS says no.
    @discardableResult
    static func on(until end: Date) -> Bool {
        let left = end.timeIntervalSinceNow
        guard left > 0, left <= most + 60 else { return false }
        var new: [IOPMAssertionID] = []
        // The second one is for when they turn the screen off or lock it themselves: the work goes on.
        for kind in [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertPreventUserIdleSystemSleep] {
            var id = IOPMAssertionID(0)
            guard IOPMAssertionCreateWithDescription(kind as CFString, "Glint keeps the screen on" as CFString, nil, nil, nil, left, kIOPMAssertionTimeoutActionRelease as CFString, &id) == kIOReturnSuccess else { new.forEach { IOPMAssertionRelease($0) }; return false }
            new.append(id)
        }
        off()
        ids = new; until = end
        let mine = turn
        // By the clock on the wall, so a closed lid doesn't make it longer.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + left) { MainActor.assumeIsolated { if turn == mine { off() } } }
        NotificationCenter.default.post(name: changed, object: nil)
        return true
    }
    static func off() {
        turn += 1
        ids.forEach { IOPMAssertionRelease($0) }
        ids = []
        guard until != nil else { return }
        until = nil
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// The shortcut: on for as long as usual, or off.
    static func toggle() {
        if isOn { off(); Toast.show("The screen can turn off again"); return }
        start(usual)
    }
    static func start(_ s: TimeInterval) {
        let key = HotkeySettings.shared.shortcut(.awake).map { ". \($0.display) stops it" } ?? ""
        Toast.show(on(until: Date().addingTimeInterval(s)) ? "The screen stays on until \(time)\(key)" : "macOS didn't let me keep the screen on")
    }
    /// "2 hours"
    static func length(_ s: TimeInterval) -> String { let h = Int(s / 3600); return h == 1 ? "1 hour" : "\(h) hours" }
    static var time: String { until?.formatted(date: .omitted, time: .shortened) ?? "" }
}
