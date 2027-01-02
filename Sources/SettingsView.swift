import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The pages in the Settings window. Each is short enough to show without scrolling.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, captures, shortcuts, mouse, look, clicks
    static let key = "settings.page"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .captures: return "Captures"
        case .shortcuts: return "Shortcuts"
        case .mouse: return "Mouse and Trackpad"
        case .look: return "Look"
        case .clicks: return "Clicks"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .captures: return "camera.viewfinder"
        case .shortcuts: return "keyboard"
        case .mouse: return "computermouse"
        case .look: return "face.smiling"
        case .clicks: return "cursorarrow.click"
        }
    }
    static let glint: [SettingsPage] = [.general, .captures, .shortcuts, .mouse]
    /// Pages about something that isn't on this Mac are left out.
    static func sooty(_ available: [Assistant]) -> [SettingsPage] {
        [.look] + (available.count > 1 || available.contains(.grokBot) ? [.clicks] : [])
    }
}

/// A small "?" that says more, so the page itself can stay short.
private struct About: View {
    let subject: String, text: String
    @State private var isOpen = false
    var body: some View {
        Button { isOpen.toggle() } label: { Image(systemName: "questionmark.circle").foregroundStyle(.secondary) }
            .buttonStyle(.plain).accessibilityLabel("About \(subject)")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                Text(text).font(.callout).frame(width: 270, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(14)
            }
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 720, height: 540), side: CGFloat = 206

    @ObservedObject private var settings = HotkeySettings.shared
    @State private var page: SettingsPage
    @State private var recording: HotkeyAction?
    @State private var message = "Click a shortcut, then press the new keys."
    @State private var monitor: Any?
    @State private var saveDir = Store.savedDir
    @State private var hideAfter = CornerSettings.hideAfter
    @State private var look = GlintLook.current
    @State private var highlightClicks = RecordingSettings.highlightClicks
    @State private var showKeys = RecordingSettings.showKeystrokes
    @State private var axMissing = RecordingSettings.showKeystrokes && !AXIsProcessTrusted()
    @State private var systemAudio = RecordingSettings.systemAudio
    @State private var microphone = RecordingSettings.microphone
    @State private var micDenied = AVCaptureDevice.authorizationStatus(for: .audio) == .denied
    @State private var appName = AppTarget.name
    @State private var appIcon = AppTarget.icon
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var edgeOn = EdgeWidget.isVisible
    @State private var ringOn = MiddleClick.enabled
    @State private var threeFinger = MiddleClick.threeFinger
    @State private var tpOn = TrackpadSettings.enabled
    @State private var tpLeft = TrackpadSettings.leftEdge
    @State private var tpRight = TrackpadSettings.rightEdge
    @State private var tpTL = TrackpadSettings.topLeft
    @State private var tpTR = TrackpadSettings.topRight
    @State private var tpSens = TrackpadSettings.sensitivity
    @State private var tpZone = TrackpadSettings.zone
    @State private var tpStatus = TrackpadControls.status
    @State private var grokOn = GrokBotSettings.enabled
    @State private var grokDelay = GrokBotSettings.delay
    @State private var grokMovement = GrokBotSettings.movement
    @State private var grokDistance = GrokBotSettings.distance
    @State private var grokColor = GrokBotSettings.color
    @State private var sootyOffers = GrokBotSettings.offersText
    @State private var assistants: [Assistant]
    @State private var assistant = GrokBotButton.clickStarts
    @State private var grokShortcut = GrokBotSettings.shortcut
    @State private var grokSource = GrokBotSettings.resolvedShortcut().source
    @State private var grokManual = GrokBotSettings.hasManualShortcut
    @State private var recordingGrok = false
    @State private var grokMessage: String?
    @State private var betaUpdates = BetaUpdates.enabled
    /// The self-test says who is on this Mac.
    private let given: [Assistant]?

    init(page: SettingsPage? = nil, assistants: [Assistant]? = nil) {
        let all = assistants ?? Assistant.available
        let last = page ?? UserDefaults.standard.string(forKey: SettingsPage.key).flatMap(SettingsPage.init) ?? .general
        _page = State(initialValue: (SettingsPage.glint + SettingsPage.sooty(all)).contains(last) ? last : .general)
        _assistants = State(initialValue: all)
        given = assistants
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView { content }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { stopRecording() }
        .onAppear { reload() }
        // The window is kept, and something may have changed since.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in if SettingsWindow.isOurs(n.object) { reload() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { n in if SettingsWindow.isOurs(n.object) { stopRecording() } }
        .onReceive(NotificationCenter.default.publisher(for: .sootyMovementChanged)) { _ in grokMovement = GrokBotSettings.movement }
    }

    // MARK: Pages

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            group("Glint", SettingsPage.glint)
            group("Sooty", SettingsPage.sooty(assistants)).padding(.top, 14)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: Self.side)
        .background(Color.primary.opacity(0.04))
    }

    private func group(_ name: String, _ pages: [SettingsPage]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
            ForEach(pages) { p in
                Button { go(p) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: p.symbol).foregroundStyle(Color(red: 1, green: 0.698, blue: 0.102)).frame(width: 20)
                        Text(p.title)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13, weight: page == p ? .semibold : .regular))
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(page == p ? 0.1 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == p ? .isSelected : [])
            }
        }
    }

    private func go(_ p: SettingsPage) {
        stopRecording()
        page = p
        UserDefaults.standard.set(p.rawValue, forKey: SettingsPage.key)
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(page.title).font(.system(size: 18, weight: .semibold)).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            switch page {
            case .general: general
            case .captures: captures
            case .shortcuts: keys
            case .mouse: mouse
            case .look: looks
            case .clicks: clicks
            }
        }
        .toggleStyle(.switch).controlSize(.small)
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: Self.size.width - Self.side - 1, alignment: .leading)
    }

    @ViewBuilder private var general: some View {
        toggle("Launch at login", $atLogin) { v in
            do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { Toast.show("Launch at login failed: \(error.localizedDescription)") }
            atLogin = SMAppService.mainApp.status == .enabled
        }
        toggle("Edge widget", $edgeOn) { EdgeWidget.enabled = $0 }
        row("Appearance", about: "Glass blurs what's behind the popup, the edge widget and the screenshot pile.") {
            Picker("", selection: saving($look) { GlintLook.current = $0; EdgeWidget.reload() }) { ForEach(GlintLook.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        row("Go-to button opens", about: "The Go-to button in the popup and its shortcut bring this app forward.") {
            if let appIcon { Image(nsImage: appIcon).resizable().frame(width: 18, height: 18) }
            Text(appName).lineLimit(1)
            if appName != "Claude" { Button("Use Claude") { setApp(AppTarget.claudeID) } }
            Button("Choose…") { chooseApp() }
        }
        row("Updates", note: "Glint checks by itself") { Button("Check for Updates…") { AppController.shared.checkForUpdates() } }
        toggle("Get beta builds", $betaUpdates, about: "Try new features before they ship. Check for Updates offers betas too. Turn it off and you move to the next regular release when it comes out.") { BetaUpdates.enabled = $0 }
        row("See again") {
            Button("Welcome Tour…") { Onboarding.showTour() }
            Button("What's New…") { Onboarding.showWhatsNew() }
        }
    }

    @ViewBuilder private var captures: some View {
        row("Save folder", note: saveDir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"),
            about: "Every new screenshot lands here by itself. History is kept separately for 30 days.") {
            if saveDir != Store.defaultSaveDir {
                Button("Use Default") { UserDefaults.standard.removeObject(forKey: Store.saveFolderKey); saveDir = Store.savedDir }
            }
            Button("Choose…") { chooseFolder() }
        }
        row("Keep screenshots in the corner", about: "Screenshots taken while one is still showing stack into a pile. Drag the pile to send them all.") {
            menu(saving($hideAfter) { CornerSettings.hideAfter = $0 }) { ForEach(CornerSettings.choices, id: \.0) { Text($0.1).tag($0.0) } }
        }
        if grokOn {
            toggle("Offer to copy the text in a screenshot", $sootyOffers,
                   about: "When a screenshot is mostly words, Sooty shows a small Copy its text note. The text is read on this Mac and forgotten when the note goes.") { GrokBotSettings.offersText = $0 }
        }
        heading("Recordings")
        toggle("Highlight clicks", $highlightClicks, about: "A yellow ring for a click, a blue one for a right-click.") { RecordingSettings.highlightClicks = $0 }
        toggle("Show keystrokes", $showKeys) { v in
            RecordingSettings.showKeystrokes = v
            axMissing = v && !Access.ensure("Show keystrokes")
        }
        if axMissing { warning("Keys won't show until Glint has Accessibility access.", "Fix…") { Access.explain("Show keystrokes") } }
        toggle("Record sound from apps", $systemAudio) { RecordingSettings.systemAudio = $0 }
        toggle("Record the microphone", $microphone) { v in
            RecordingSettings.microphone = v
            guard v else { return }
            Task {
                let ok = await RecordingSettings.ensureMicAccess()
                micDenied = !ok
                if !ok { microphone = false; RecordingSettings.microphone = false }
            }
        }
        if micDenied {
            warning("Microphone access is off for Glint.", "Open Privacy Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
        }
    }

    @ViewBuilder private var keys: some View {
        ForEach(HotkeyAction.allCases) { a in
            row(a.title, tight: true) {
                Button { settings.set(nil, for: a) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear shortcut").accessibilityLabel("Clear the shortcut for \(a.title)")
                    .opacity(settings.shortcut(a) == nil ? 0 : 1).disabled(settings.shortcut(a) == nil)
                keyButton(recording == a ? "Press keys…" : settings.shortcut(a)?.display ?? "None", isOn: recording == a) { startRecording(a) }
            }
        }
        row(message, tight: true, quiet: true) {
            Button("Restore Defaults") { stopRecording(); settings.resetAll(); message = "Defaults restored." }
        }
    }

    @ViewBuilder private var mouse: some View {
        toggle("Middle-click opens the popup", $ringOn) { MiddleClick.enabled = $0 }
        toggle("Three-finger click opens the popup", $threeFinger,
               about: "Press the trackpad down with three fingers, like a middle click on a mouse. The click doesn't reach the app underneath.") { MiddleClick.threeFinger = $0 }
        if threeFinger && MiddleClick.threeFingerDragOn {
            warning("Off while Three Finger Drag is on, in System Settings > Accessibility > Pointer Control > Trackpad Options.")
        }
        toggle("Trackpad edge controls", $tpOn, note: "Slide along an edge, or hold a top corner",
               about: "Slide one finger along an edge to change volume or brightness; the pointer holds still while you slide. Hold a finger still in a top corner for half a second to run its action. Pauses while you type. Brightness works on built-in and Apple displays.") { v in
            TrackpadSettings.enabled = v; TrackpadControls.apply(); tpStatus = TrackpadControls.status
        }
        if tpOn {
            if tpStatus.hasPrefix("No") { warning(tpStatus) }
            row("Left edge") { menu(saving($tpLeft) { TrackpadSettings.leftEdge = $0 }) { ForEach(EdgeControl.allCases) { Text($0.title).tag($0) } } }
            row("Right edge") { menu(saving($tpRight) { TrackpadSettings.rightEdge = $0 }) { ForEach(EdgeControl.allCases) { Text($0.title).tag($0) } } }
            row("Top-left corner") { menu(saving($tpTL) { TrackpadSettings.topLeft = $0 }) { ForEach(TrackpadSettings.cornerChoices, id: \.0) { Text($0.1).tag($0.0) } } }
            row("Top-right corner") { menu(saving($tpTR) { TrackpadSettings.topRight = $0 }) { ForEach(TrackpadSettings.cornerChoices, id: \.0) { Text($0.1).tag($0.0) } } }
            row("Sensitivity") { Slider(value: saving($tpSens) { TrackpadSettings.sensitivity = $0 }, in: 0.6...3.5).frame(width: 190).accessibilityLabel("Sensitivity") }
            row("Edge width") {
                Slider(value: saving($tpZone) { TrackpadSettings.zone = $0; TrackpadControls.apply(); tpStatus = TrackpadControls.status }, in: 0.05...0.22)
                    .frame(width: 190).accessibilityLabel("Edge width")
            }
        }
    }

    @ViewBuilder private var looks: some View {
        toggle("Show Sooty", $grokOn, note: assistants.isEmpty ? "There's nothing on this Mac for it to start" : "One click from your assistant",
               about: assistants.isEmpty ? "Sooty starts Grok Bot's Point and Chat, or Skydive in the ChatGPT app. \(AssistantLauncher.nothingToStartHere.why)." : nil) { GrokBotSettings.enabled = $0 }
        if grokOn {
            row("Color") {
                HStack(spacing: 4) {
                    ForEach(SootyColor.allCases) { color in
                        Button { grokColor = color; GrokBotSettings.color = color } label: {
                            Image(nsImage: GrokBotButton.still(color, size: 36)).padding(4)
                                .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(grokColor == color ? 0.14 : 0)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(color.title).accessibilityLabel(color.title)
                        .accessibilityAddTraits(grokColor == color ? .isSelected : [])
                    }
                }
            }
            row("Movement", about: movementHelp) {
                Picker("", selection: saving($grokMovement) { if GrokBotSettings.movement != $0 { GrokBotSettings.movement = $0 } }) {
                    ForEach(GrokBotMovement.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if grokMovement != .stagnant {
                row("Distance") { menu(saving($grokDistance) { GrokBotSettings.distance = $0 }) { ForEach(GrokBotDistance.allCases) { Text($0.title).tag($0) } } }
                row("Follow delay") { menu(saving($grokDelay) { GrokBotSettings.delay = $0 }) { ForEach(GrokBotSettings.delayChoices, id: \.0) { Text($0.1).tag($0.0) } } }
            }
        }
    }

    @ViewBuilder private var clicks: some View {
        if assistants.count > 1 {
            row("A click starts", about: clickHelp) {
                // Saves only what someone picks here, so a choice whose app is missing stays saved.
                menu(saving($assistant) { if let v = $0 { GrokBotSettings.assistant = v } }) { ForEach(assistants) { Text($0.title).tag(Optional($0)) } }
            }
        }
        if assistants.contains(.grokBot) {
            row("Point and Chat shortcut", note: grokMessage ?? sourceLabel,
                about: "Glint reads Grok Bot's Point and Chat shortcut by itself. Record a different one only if you need to.") {
                if grokManual {
                    Button("Use Grok Bot's") {
                        stopRecording()
                        GrokBotSettings.clearManualShortcut()
                        refreshGrokShortcut()
                        grokMessage = nil
                    }
                }
                keyButton(recordingGrok ? "Press keys…" : grokShortcut.display, isOn: recordingGrok) { startRecordingGrok() }
            }
        }
    }

    // MARK: Pieces

    /// Saves what someone changes here, and nothing when the window only reads it again.
    private func saving<T>(_ state: Binding<T>, _ save: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: { state.wrappedValue }, set: { state.wrappedValue = $0; save($0) })
    }

    private func row<C: View>(_ title: String, note: String? = nil, about: String? = nil, tight: Bool = false, quiet: Bool = false,
                              @ViewBuilder _ control: () -> C) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: quiet ? 12 : 13)).foregroundStyle(quiet ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
                        if let about, !about.isEmpty { About(subject: title, text: about) }
                    }
                    if let note { Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle) }
                }
                Spacer(minLength: 12)
                control()
            }
            .padding(.vertical, tight ? 6 : 9)
        }
    }

    private func toggle(_ title: String, _ state: Binding<Bool>, note: String? = nil, about: String? = nil, _ save: @escaping (Bool) -> Void) -> some View {
        row(title, note: note, about: about) { Toggle(title, isOn: saving(state, save)).labelsHidden() }
    }

    private func menu<T: Hashable, C: View>(_ choice: Binding<T>, @ViewBuilder _ choices: () -> C) -> some View {
        Picker("", selection: choice, content: choices).labelsHidden().fixedSize()
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).padding(.top, 14).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
    }

    private func warning(_ text: String, _ button: String? = nil, _ action: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let button { Button(button, action: action) }
        }
        .padding(.bottom, 9)
    }

    private func keyButton(_ text: String, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(.system(.body, design: .rounded).monospacedDigit()).frame(width: 96) }
            .buttonStyle(.bordered).tint(isOn ? .accentColor : nil)
    }

    private var clickHelp: String {
        switch assistant {
        case .grokBot: return "Click Sooty to send Grok Bot's Point and Chat shortcut, which needs Accessibility access."
        case .skydive: return "Click Sooty to open Skydive."
        case nil: return ""
        }
    }

    private var movementHelp: String {
        switch grokMovement {
        case .following: return "Sooty stays near the pointer and never takes focus. After a short pause it glides beside the cursor. Drag it and it stays where you put it: Movement changes to Stagnant."
        case .halfway: return "Sooty stays parked while the pointer is on the same half of the display, and glides over once the pointer crosses to the other half or another display. Drag it and it stays where you put it: Movement changes to Stagnant."
        case .stagnant: return "Sooty stays where you leave it and never takes focus. Drag it to move it; the spot is remembered."
        }
    }

    private var sourceLabel: String {
        switch grokSource {
        case .grokBotConfig: return "Synced from Grok Bot"
        case .custom: return "Your own"
        case .fallback: return "Grok Bot's wasn't found, using ⌥Space"
        }
    }

    // MARK: What the controls do

    private func reload() {
        atLogin = SMAppService.mainApp.status == .enabled
        edgeOn = EdgeWidget.isVisible
        ringOn = MiddleClick.enabled
        grokOn = GrokBotSettings.enabled
        grokDelay = GrokBotSettings.delay
        grokMovement = GrokBotSettings.movement
        grokDistance = GrokBotSettings.distance
        grokColor = GrokBotSettings.color
        refreshGrokShortcut()
        if !(SettingsPage.glint + SettingsPage.sooty(assistants)).contains(page) { page = .general }
    }

    private func refreshGrokShortcut() {
        assistants = given ?? Assistant.available // a recorded shortcut makes Grok Bot count as here
        assistant = GrokBotButton.clickStarts
        let resolved = GrokBotSettings.resolvedShortcut()
        grokShortcut = resolved.shortcut
        grokSource = resolved.source
        grokManual = GrokBotSettings.hasManualShortcut
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        panel.message = "Pick the app the Go-to button and its shortcut should open."
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        setApp(id)
    }

    private func setApp(_ id: String) {
        AppTarget.bundleID = id
        appName = AppTarget.name
        appIcon = AppTarget.icon
        EdgeWidget.reload()
        ActionRing.close()
    }

    private func startRecordingGrok() {
        stopRecording()
        recordingGrok = true
        grokMessage = "Press the shortcut Grok Bot uses for Point and Chat. Esc cancels."
        AppController.shared.unregisterHotkeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stopRecording(); grokMessage = "Cancelled."; return nil }
            guard let s = GrokBotSettings.shortcut(from: e) else {
                grokMessage = "Use at least one modifier (⌃ ⌥ ⇧ ⌘), or an F-key."
                return nil
            }
            if let other = HotkeyAction.allCases.first(where: { HotkeySettings.shared.shortcut($0) == s }) {
                grokMessage = "\(s.display) is already used by \(other.title)."
                return nil
            }
            GrokBotSettings.shortcut = s
            refreshGrokShortcut()
            grokMessage = "Point and Chat override is now \(s.display)."
            stopRecording()
            return nil
        }
    }

    private func startRecording(_ a: HotkeyAction) {
        stopRecording()
        recording = a
        message = "Press the new shortcut for \(a.title). Esc cancels."
        // Global hotkeys would swallow the press, so pause them while recording.
        AppController.shared.unregisterHotkeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stopRecording(); message = "Cancelled."; return nil }
            guard let s = Shortcut(event: e) else {
                message = "Use at least one modifier (⌃ ⌥ ⇧ ⌘), or an F-key."
                return nil
            }
            if let other = settings.conflict(s, excluding: a) {
                message = "\(s.display) is already used by \(other.title)."
                return nil
            }
            settings.set(s, for: a) // also re-registers hotkeys
            message = "\(a.title) is now \(s.display)."
            stopRecording()
            return nil
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = saveDir
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let u = panel.url {
            UserDefaults.standard.set(u.path, forKey: Store.saveFolderKey)
            saveDir = Store.savedDir
        }
    }

    private func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if recording != nil { recording = nil; AppController.shared.registerHotkeys() }
        if recordingGrok { recordingGrok = false; AppController.shared.registerHotkeys() }
    }
}
