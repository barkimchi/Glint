import AppKit
import SwiftUI

/// `--settings-selftest [folder for pictures]`: every page of the Settings window, with made-up choices. Shows nothing and
/// changes none of the real ones.
@MainActor
enum SettingsSelfTest {
    static func run(pictures: URL?) {
        let log = { (s: String) in ScrollTest.log("settings-selftest " + s) }
        let suite = "com.barkimchi.glint.settings-selftest", d = UserDefaults(suiteName: suite)!
        UserDefaults.standard.removePersistentDomain(forName: suite)
        GrokBotSettings.d = d
        // Everything that adds a row, so each page is as long as it gets.
        d.set(true, forKey: "grok.enabled"); d.set(GrokBotMovement.following.rawValue, forKey: "grok.movement")

        let g = SettingsPage.glint
        log("pages for what's here ok=\(SettingsPage.sooty([]) == [.look] && SettingsPage.sooty([.skydive]) == [.look] && SettingsPage.sooty([.grokBot]) == [.look, .clicks])")
        log("every page has a place ok=\(Set(g + SettingsPage.sooty(Assistant.allCases)) == Set(SettingsPage.allCases))")
        Task { @MainActor in
            let app = Bundle.main.bundleIdentifier ?? ""
            func saved(_ name: String) -> NSDictionary { NSDictionary(dictionary: UserDefaults.standard.persistentDomain(forName: name) ?? [:]) }
            let before = saved(app), mine = saved(suite)
            // On for this test alone, never saved: the page with the edge controls is at its longest then.
            var given = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            given["trackpad.enabled"] = true
            UserDefaults.standard.setVolatileDomain(given, forName: UserDefaults.argumentDomain)
            for page in SettingsPage.allCases {
                for look in [NSAppearance.Name.darkAqua, .aqua] {
                    let host = NSHostingView(rootView: SettingsView(page: page, assistants: Assistant.allCases))
                    let w = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size), styleMask: [.titled], backing: .buffered, defer: false)
                    w.isReleasedWhenClosed = false
                    w.appearance = NSAppearance(named: look)
                    host.sizingOptions = []
                    w.contentView = host
                    host.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .seconds(0.15))
                    host.layoutSubtreeIfNeeded()
                    if look == .darkAqua {
                        let tall = NSHostingView(rootView: SettingsView(page: page, assistants: Assistant.allCases).content).fittingSize.height
                        log("\(page.rawValue) fits without scrolling ok=\(tall > 60 && tall <= SettingsView.size.height) \(Int(tall))")
                    }
                    if let pictures, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        try? FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
                        NSAppearance(named: look)?.performAsCurrentDrawingAppearance {
                            if let c = NSGraphicsContext(bitmapImageRep: rep) {
                                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = c
                                NSColor.windowBackgroundColor.setFill(); host.bounds.fill()
                                NSGraphicsContext.restoreGraphicsState()
                            }
                            host.cacheDisplay(in: host.bounds, to: rep)
                        }
                        try? rep.representation(using: .png, properties: [:])?.write(to: pictures.appendingPathComponent("\(page.rawValue)-\(look == .aqua ? "light" : "dark").png"))
                    }
                }
            }
            // Opening a page only reads.
            log("looking changes no setting ok=\(saved(suite) == mine && saved(app) == before)")
            // A real click on a real switch is what saves.
            @MainActor func switches(_ v: NSView) -> [NSSwitch] { ((v as? NSSwitch).map { [$0] } ?? []) + v.subviews.flatMap(switches) }
            @MainActor func flip(_ page: SettingsPage) async -> Bool {
                let host = NSHostingView(rootView: SettingsView(page: page, assistants: Assistant.allCases))
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size), styleMask: [.titled], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.contentView = host
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .seconds(0.15))
                guard let s = switches(host).first else { return false }
                s.performClick(nil)
                try? await Task.sleep(for: .seconds(0.15))
                return true
            }
            let shown = GrokBotSettings.enabled, found = await flip(.look)
            log("a click on a switch saves it ok=\(found && shown && !GrokBotSettings.enabled && saved(app) == before)")
            UserDefaults.standard.removePersistentDomain(forName: suite)
            NSApp.terminate(nil)
        }
    }
}
