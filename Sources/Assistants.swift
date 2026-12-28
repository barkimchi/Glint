import AppKit

/// What Sooty can start. One is the default and starts with a click; the other is in the right-click menu.
enum Assistant: String, CaseIterable, Identifiable {
    case grokBot, skydive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grokBot: return "Point and Chat"
        case .skydive: return "Skydive"
        }
    }

    /// Whether its app is here. The ones that aren't don't appear anywhere.
    @MainActor var isAvailable: Bool {
        switch self {
        // Someone who recorded their own shortcut gets it sent, whatever is installed.
        case .grokBot: return GrokBotSettings.hasManualShortcut || GrokBotSettings.isInstalled()
        case .skydive:
            guard #available(macOS 26, *) else { return false } // Skydive needs it
            return AssistantLauncher.hasSkydive(AssistantLauncher.chatGPT)
        }
    }

    @MainActor static var available: [Assistant] { allCases.filter(\.isAvailable) }

    /// The saved one, or the first that is installed while it isn't. The saved choice stays as it was.
    static func effective(saved: Assistant, available: [Assistant]) -> Assistant? {
        available.contains(saved) ? saved : available.first
    }
}

@MainActor
enum AssistantLauncher {
    /// ChatGPT answers this exact address by starting Skydive. OpenAI doesn't document it.
    static let skydiveURL = URL(string: "codex://skydive")!
    static let skydiveBundleID = "com.openai.sky.dive"
    static let skydiveHelp = "Skydive didn't open. Open it once from ChatGPT's sidebar."

    static var chatGPT: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") }

    /// Skydive comes inside the ChatGPT app. Older copies of ChatGPT don't have it.
    static func hasSkydive(_ chatGPT: URL?) -> Bool {
        guard let chatGPT else { return false }
        return FileManager.default.fileExists(atPath: chatGPT.appendingPathComponent("Contents/Resources/Skydive.app").path)
    }

    /// What to say when a click has nothing to start: a short line for the toast, and why for Settings.
    static func nothingToStart(chatGPT: URL?, newEnough: Bool) -> (toast: String, why: String) {
        if !newEnough {
            return ("Skydive needs macOS 26. Install Grok Bot to use Sooty",
                    "Skydive needs macOS 26 and Grok Bot isn't on this Mac")
        }
        if chatGPT != nil, !hasSkydive(chatGPT) {
            return ("Update ChatGPT for Skydive, or install Grok Bot",
                    "This ChatGPT app is too old for Skydive and Grok Bot isn't on this Mac")
        }
        return ("Install Grok Bot or ChatGPT to use Sooty", "Neither is on this Mac")
    }

    static var nothingToStartHere: (toast: String, why: String) {
        var newEnough = false
        if #available(macOS 26, *) { newEnough = true }
        return nothingToStart(chatGPT: chatGPT, newEnough: newEnough)
    }

    enum SkydiveRoute: Equatable { case reopen(URL), link }

    /// Skydive keeps running in the background once ChatGPT has started it, and reopening its own app shows
    /// the panel. The link does too, but ChatGPT always brings its own window up first, even out of the Dock.
    /// So the link is only for when Skydive isn't running, because then only ChatGPT can start it.
    static func skydiveRoute(running: URL?) -> SkydiveRoute { running.map(SkydiveRoute.reopen) ?? .link }

    static var runningSkydive: URL? {
        NSRunningApplication.runningApplications(withBundleIdentifier: skydiveBundleID).first { !$0.isTerminated }?.bundleURL
    }

    private static var quietly: NSWorkspace.OpenConfiguration {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false // Skydive floats over the app in front
        return cfg
    }

    static func openSkydive(then done: ((Bool) -> Void)? = nil) {
        guard case .reopen(let app) = skydiveRoute(running: runningSkydive) else { openSkydiveLink(then: done); return }
        NSWorkspace.shared.openApplication(at: app, configuration: quietly) { _, error in
            let problem = error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Diag.log("skydive: reopened error=\(problem ?? "none")")
                    if problem == nil { done?(true) } else { openSkydiveLink(then: done) }
                }
            }
        }
    }

    /// Opens the address with ChatGPT by name, so no other app that claims `codex:` can answer it.
    private static func openSkydiveLink(then done: ((Bool) -> Void)?) {
        guard let app = chatGPT else { Toast.show(skydiveHelp); done?(false); return }
        NSWorkspace.shared.open([skydiveURL], withApplicationAt: app, configuration: quietly) { _, error in
            let problem = error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Diag.log("skydive: link error=\(problem ?? "none")")
                    if problem != nil { Toast.show(skydiveHelp); done?(false); return }
                    // ChatGPT takes the address even when Skydive was never set up. Skydive keeps running once it
                    // has been, so its app still missing after a slow cold start means it didn't open.
                    awaitSkydive(seconds: 25, then: done)
                }
            }
        }
    }

    /// Looks once a second, and says it didn't open only when the time is up.
    private static func awaitSkydive(seconds left: Int, then done: ((Bool) -> Void)?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                let running = runningSkydive != nil
                if !running, left > 1 { awaitSkydive(seconds: left - 1, then: done); return }
                Diag.log("skydive: running=\(running)")
                if !running { Toast.show(skydiveHelp) }
                done?(running)
            }
        }
    }
}

/// `--skydive-trigger-test`: opens Skydive once, the way a click does. Skydive's panel has to show, and
/// ChatGPT's window has to stay as it was: same place, and still in the Dock if it was there.
@MainActor
enum SkydiveTest {
    static func run() {
        let log = { (s: String) in ScrollTest.log("skydive-trigger-test " + s) }
        let running = AssistantLauncher.runningSkydive != nil
        let before = windows(of: "com.openai.codex")
        AssistantLauncher.openSkydive { opened in
            DispatchQueue.main.asyncAfter(deadline: .now() + (running ? 2 : 8)) {
                MainActor.assumeIsolated {
                    let after = windows(of: "com.openai.codex")
                    let panel = windows(of: AssistantLauncher.skydiveBundleID).contains { $0.hasSuffix("onscreen=true") }
                    log("opened ok=\(opened && panel) panel=\(panel) wasRunning=\(running)")
                    // Starting Skydive takes ChatGPT, window and all.
                    if running { log("chatgpt window untouched ok=\(!disturbed(before: before, after: after)) before=\(before) after=\(after)") }
                    NSApp.terminate(nil)
                }
            }
        }
    }

    static func disturbed(before: [String], after: [String]) -> Bool { before.sorted() != after.sorted() }

    /// Position, size and whether it is on screen, for every window big enough to be a real one.
    private static func windows(of bundleID: String) -> [String] {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map { Int($0.processIdentifier) })
        let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int, pids.contains(pid),
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = b["Width"], let height = b["Height"], width > 300, height > 100 else { return nil }
            return "\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)) \(Int(width))x\(Int(height)) onscreen=\(w[kCGWindowIsOnscreen as String] as? Bool ?? false)"
        }
    }
}

/// `--assistant-selftest`: which assistant a click starts, what counts as installed, and Skydive's address.
/// Starts nothing.
@MainActor
enum AssistantSelfTest {
    private static let suite = "com.barkimchi.glint.assistant-selftest"

    static func run() {
        let log = { (s: String) in ScrollTest.log("assistant-selftest " + s) }
        UserDefaults.standard.removePersistentDomain(forName: suite)
        GrokBotSettings.d = UserDefaults(suiteName: suite)!

        log("default ok=\(GrokBotSettings.assistant == .grokBot)")
        GrokBotSettings.assistant = .skydive
        let sticks = GrokBotSettings.assistant == .skydive
        let fallsBack = Assistant.effective(saved: GrokBotSettings.assistant, available: [.grokBot]) == .grokBot
        log("choice sticks ok=\(sticks) kept while its app is missing ok=\(fallsBack && GrokBotSettings.assistant == .skydive)")
        GrokBotSettings.d.set("something-newer", forKey: "grok.assistant")
        log("unknown choice ok=\(GrokBotSettings.assistant == .grokBot)")

        let all = Assistant.allCases
        let rules = Assistant.effective(saved: .skydive, available: all) == .skydive
            && Assistant.effective(saved: .grokBot, available: [.skydive]) == .skydive
            && Assistant.effective(saved: .skydive, available: []) == nil
        log("which one starts ok=\(rules)")
        log("titles ok=\(all.map(\.title) == ["Point and Chat", "Skydive"])")
        log("skydive address ok=\(AssistantLauncher.skydiveURL.absoluteString == "codex://skydive")")

        let running = URL(fileURLWithPath: "/somewhere/Skydive.app")
        log("skydive route ok=\(AssistantLauncher.skydiveRoute(running: running) == .reopen(running) && AssistantLauncher.skydiveRoute(running: nil) == .link)")
        let minimized = ["10,20 800x600 onscreen=false"]
        let sees = !SkydiveTest.disturbed(before: minimized, after: minimized)
            && SkydiveTest.disturbed(before: minimized, after: ["10,20 800x600 onscreen=true"])
            && SkydiveTest.disturbed(before: ["10,20 800x600 onscreen=true"], after: ["500,300 800x600 onscreen=true"])
        log("skydive test notices ChatGPT's window ok=\(sees)")

        let fm = FileManager.default
        let app = fm.temporaryDirectory.appendingPathComponent("glint-assistant-\(UUID().uuidString)/ChatGPT.app")
        try? fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let without = AssistantLauncher.hasSkydive(app)
        try? fm.createDirectory(at: app.appendingPathComponent("Contents/Resources/Skydive.app"), withIntermediateDirectories: true)
        let with = AssistantLauncher.hasSkydive(app)
        let old = AssistantLauncher.nothingToStart(chatGPT: app.appendingPathComponent("Old.app"), newEnough: true)
        let early = AssistantLauncher.nothingToStart(chatGPT: app, newEnough: false)
        let none = AssistantLauncher.nothingToStart(chatGPT: nil, newEnough: true)
        log("says why Skydive can't start ok=\(early.toast.contains("macOS 26") && early.why.contains("macOS 26") && old.toast.contains("Update ChatGPT") && old.why.contains("too old") && none.why == "Neither is on this Mac")")
        try? fm.removeItem(at: app.deletingLastPathComponent())
        log("skydive found only inside ChatGPT ok=\(!without && with && !AssistantLauncher.hasSkydive(nil)) here=\(Assistant.skydive.isAvailable)")

        UserDefaults.standard.removePersistentDomain(forName: suite)
        NSApp.terminate(nil)
    }
}
