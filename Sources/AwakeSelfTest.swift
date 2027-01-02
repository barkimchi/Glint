import AppKit

/// `--awake-selftest`: keeps the screen on for a few seconds and asks macOS whether it knows. Shows nothing.
@MainActor
enum AwakeSelfTest {
    static func run() {
        let log = { (s: String) in ScrollTest.log("awake-selftest " + s) }
        func held() -> [String] {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["-g", "assertions"]
            p.standardOutput = out
            guard (try? p.run()) != nil else { return ["?"] }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init).filter { $0.contains("pid \(getpid())(") }
        }
        Task { @MainActor in
            let none = held().isEmpty, on = Awake.on(until: Date().addingTimeInterval(60)), lines = held()
            log("macOS keeps the screen and the Mac on ok=\(none && on && Awake.isOn && lines.count == 2 && lines.contains { $0.contains("PreventUserIdleDisplaySleep") } && lines.contains { $0.contains("PreventUserIdleSystemSleep") }) \(lines.count)")
            log("no input is pretended ok=\(!lines.contains { $0.contains("UserIsActive") })")
            Awake.on(until: Date().addingTimeInterval(120))
            log("a second time doesn't pile up ok=\(held().count == 2)")
            Awake.off()
            log("off lets go of all of it ok=\(held().isEmpty && !Awake.isOn)")
            Awake.on(until: Date().addingTimeInterval(1.5))
            try? await Task.sleep(for: .seconds(2.5))
            log("it ends by itself ok=\(held().isEmpty && Awake.until == nil)")
            log("a day at most ok=\(!Awake.on(until: Date().addingTimeInterval(100_000)) && !Awake.on(until: Date().addingTimeInterval(-5)) && held().isEmpty)")
            log("its key is nobody else's ok=\(HotkeyAction.allCases.filter { $0.defaultShortcut == HotkeyAction.awake.defaultShortcut }.count == 1)")
            log("not in the edge bar or a new popup ok=\(!HotkeyAction.atFirst.contains(.awake) && HotkeyAction.atFirst.count == HotkeyAction.allCases.count - 1)")
            log("how long ok=\(Awake.choices.map(Awake.length) == ["1 hour", "2 hours", "4 hours", "8 hours"])")
            NSApp.terminate(nil)
        }
    }
}
