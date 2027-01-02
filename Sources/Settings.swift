import AppKit
import AVFoundation
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import Sparkle
import UniformTypeIdentifiers

/// Every action that can have a global shortcut.
/// The app the "Go to" action opens. Claude by default; any installed app can be chosen in Settings.
enum AppTarget {
    static let claudeID = "com.anthropic.claudefordesktop"
    static var bundleID: String {
        get { UserDefaults.standard.string(forKey: "app.target") ?? claudeID }
        set { UserDefaults.standard.set(newValue == claudeID ? nil : newValue, forKey: "app.target") }
    }
    static var isClaude: Bool { bundleID == claudeID }
    static var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static var name: String {
        if isClaude { return "Claude" }
        guard let u = url else { return "App" }
        return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
    }
    static var icon: NSImage? { url.map { NSWorkspace.shared.icon(forFile: $0.path) } }
}

enum HotkeyAction: String, CaseIterable, Identifiable, Codable {
    case area, window, fullscreen, scroll, page, ocr, record, claude, keepOnTop, emoji, awake
    /// In the edge bar, and in a popup nobody has changed. The others can be added to the popup by hand.
    static let atFirst = allCases.filter { $0 != .awake }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .area: return "Capture Area"
        case .window: return "Capture Window"
        case .keepOnTop: return "Keep Window on Top"
        case .fullscreen: return "Capture Fullscreen"
        case .scroll: return "Scrolling Capture"
        case .page: return "Capture Full Page"
        case .ocr: return "Grab Text (OCR)"
        case .record: return "Record Screen"
        case .claude: return "Go to \(AppTarget.name)"
        case .emoji: return "Emoji Picker"
        case .awake: return "Keep Screen On"
        }
    }
    var symbol: String {
        switch self {
        case .area: return "rectangle.dashed"
        case .window: return "macwindow"
        case .keepOnTop: return "pin.square"
        case .fullscreen: return "display"
        case .scroll: return "arrow.up.and.down.square"
        case .page: return "doc.viewfinder"
        case .ocr: return "text.viewfinder"
        case .record: return "record.circle"
        case .claude: return "bubble.left"
        case .emoji: return "face.smiling"
        case .awake: return "cup.and.saucer"
        }
    }
    var defaultShortcut: Shortcut {
        let cs = UInt32(optionKey | shiftKey) // Option-Shift-number for everything
        switch self {
        case .area: return Shortcut(keyCode: UInt32(kVK_ANSI_4), modifiers: cs, key: "4")
        case .window: return Shortcut(keyCode: UInt32(kVK_ANSI_5), modifiers: cs, key: "5")
        case .keepOnTop: return Shortcut(keyCode: UInt32(kVK_ANSI_0), modifiers: cs, key: "0")
        case .fullscreen: return Shortcut(keyCode: UInt32(kVK_ANSI_3), modifiers: cs, key: "3")
        case .scroll: return Shortcut(keyCode: UInt32(kVK_ANSI_7), modifiers: cs, key: "7")
        case .page: return Shortcut(keyCode: UInt32(kVK_ANSI_8), modifiers: cs, key: "8")
        case .ocr: return Shortcut(keyCode: UInt32(kVK_ANSI_2), modifiers: cs, key: "2")
        case .record: return Shortcut(keyCode: UInt32(kVK_ANSI_6), modifiers: cs, key: "6")
        case .claude: return Shortcut(keyCode: UInt32(kVK_ANSI_9), modifiers: cs, key: "9")
        case .emoji: return Shortcut(keyCode: UInt32(kVK_ANSI_1), modifiers: cs, key: "1")
        case .awake: return Shortcut(keyCode: UInt32(kVK_ANSI_W), modifiers: cs, key: "W")
        }
    }
}

/// A key plus Carbon modifier flags. `key` is the printable label shown in the UI.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var key: String

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }

    var menuMask: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    /// Converts a key press into a shortcut. Needs at least one modifier unless it's an F-key,
    /// so a plain letter can never be stolen system-wide.
    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.command) { m |= UInt32(cmdKey) }
        let fKeys: [UInt16: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                                       100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        let label: String
        if let fk = fKeys[event.keyCode] {
            label = fk
        } else {
            guard m != 0, let c = event.charactersIgnoringModifiers?.uppercased(), !c.isEmpty,
                  c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
            label = c
        }
        self.init(keyCode: UInt32(event.keyCode), modifiers: m, key: label)
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.key = key
    }
}

@MainActor
final class HotkeySettings: ObservableObject {
    static let shared = HotkeySettings()
    private let defaultsKey = "hotkeys.v1"

    /// nil means the action has no shortcut (cleared on purpose).
    @Published private(set) var shortcuts: [HotkeyAction: Shortcut?] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([HotkeyAction: Shortcut?].self, from: data) {
            shortcuts = saved
        }
        // A new action leaves a shortcut alone that someone already gave to another one.
        for a in HotkeyAction.allCases where shortcuts[a] == nil {
            shortcuts[a] = .some(shortcuts.values.contains(a.defaultShortcut) ? nil : a.defaultShortcut)
        }
    }

    func shortcut(_ a: HotkeyAction) -> Shortcut? { shortcuts[a] ?? nil }

    /// Returns the action that already uses this shortcut, if any.
    func conflict(_ s: Shortcut, excluding a: HotkeyAction) -> HotkeyAction? {
        HotkeyAction.allCases.first { $0 != a && shortcut($0) == s }
    }

    func set(_ s: Shortcut?, for a: HotkeyAction) {
        shortcuts[a] = .some(s)
        save()
    }

    func resetAll() {
        for a in HotkeyAction.allCases { shortcuts[a] = .some(a.defaultShortcut) }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(shortcuts) { UserDefaults.standard.set(data, forKey: defaultsKey) }
        AppController.shared.registerHotkeys()
    }
}

/// Audio options for screen recordings, stored in UserDefaults.
/// Beta builds come through the same update feed, marked with Sparkle's "beta" channel.
/// A beta build opts in by default, so installing one keeps you on betas until you turn it off.
enum BetaUpdates {
    static var isBetaBuild: Bool { Bundle.main.object(forInfoDictionaryKey: "GlintBetaTag") != nil }
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "updates.beta") as? Bool ?? isBetaBuild }
        set { UserDefaults.standard.set(newValue, forKey: "updates.beta") }
    }
    static let delegate = Delegate()
    final class Delegate: NSObject, SPUUpdaterDelegate {
        func allowedChannels(for updater: SPUUpdater) -> Set<String> { BetaUpdates.enabled ? ["beta"] : [] }
    }
}

/// How long screenshots wait in the corner. 0 means until you close them.
enum CornerSettings {
    static let choices: [(Int, String)] = [(0, "Until I close them"), (30, "30 seconds"), (60, "1 minute"), (300, "5 minutes")]
    static var hideAfter: Int {
        get { UserDefaults.standard.object(forKey: "corner.hideAfter") as? Int ?? 0 }
        set { UserDefaults.standard.set(newValue, forKey: "corner.hideAfter") }
    }
}

enum RecordingSettings {
    static var systemAudio: Bool {
        get { UserDefaults.standard.bool(forKey: "rec.systemAudio") }
        set { UserDefaults.standard.set(newValue, forKey: "rec.systemAudio") }
    }
    static var microphone: Bool {
        get { UserDefaults.standard.bool(forKey: "rec.microphone") }
        set { UserDefaults.standard.set(newValue, forKey: "rec.microphone") }
    }

    /// Defaults to on.
    static var highlightClicks: Bool {
        get { UserDefaults.standard.object(forKey: "rec.highlightClicks") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "rec.highlightClicks") }
    }

    static var showKeystrokes: Bool {
        get { UserDefaults.standard.bool(forKey: "rec.showKeystrokes") }
        set { UserDefaults.standard.set(newValue, forKey: "rec.showKeystrokes") }
    }

    static func ensureMicAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

// MARK: - Window

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        let isNew = window == nil
        let w = window ?? {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            // Test builds carry their tag (added by the release workflow) so you can tell them apart.
            let beta = Bundle.main.object(forInfoDictionaryKey: "GlintBetaTag") as? String
            w.title = beta.map { "Glint Settings (\($0))" } ?? "Glint Settings"
            w.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: SettingsView())
            host.sizingOptions = []
            w.contentView = host
            w.contentMinSize = NSSize(width: SettingsView.size.width, height: 360)
            w.contentMaxSize = NSSize(width: SettingsView.size.width, height: 2000)
            window = w
            return w
        }()
        Front.show(w, center: isNew)
    }

    static func isOurs(_ w: Any?) -> Bool { window != nil && w as? NSWindow === window }
}
