# Developing Glint

## Build from source

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
./scripts/dev.sh
```

That generates the Xcode project, builds Debug into `build/dev`, then quits any running Glint and opens `build/dev/Build/Products/Debug/Glint.app`. If the build fails, the Glint you had open keeps running. Pass `--no-open` to skip launching. Set `GLINT_SIGN_ID` to a certificate SHA-1 (or name) to override auto-selection. Otherwise the script picks the first non-revoked `Developer ID Application:` certificate in the keychain, then `Apple Development:`, then ad hoc `-`.

A stable signing identity keeps macOS TCC from treating each rebuild as a new app, so Screen Recording and Accessibility grants survive. Preferring `Developer ID Application` matches installed release builds' TeamIdentifier so existing macOS Accessibility / Screen Recording TCC grants carry over without re-prompting. Ad hoc signatures change every rebuild, and macOS then asks for those permissions again.

You can still generate and build by hand:

```bash
xcodegen && xcodebuild -project Glint.xcodeproj -scheme Glint -derivedDataPath build build
```

The app lands in `build/Build/Products/Debug/Glint.app`. By default it is ad hoc signed, so no Apple developer account is needed. To sign with your own certificate, which keeps the Screen Recording grant across rebuilds, put it in `Config/Local.xcconfig` (see `Config/Signing.xcconfig`).

## Launch flags

Pass these to `Glint.app/Contents/MacOS/Glint`. Tests and demos log to `/tmp/glint-scrolltest.log`.

Put `--off-screen` before `--grok-button-selftest` or `--sooty-selftest` to leave out everything that shows on your screen.

| Flag | What it does |
|---|---|
| `--selftest <dir>` | Runs capture, crop, every annotation tool, OCR, a short recording, GIF export and the stitching tests headlessly |
| `--editor-selftest <png>` | Select, move, resize, recolour, delete, undo and redo on the editor model, plus a framed export |
| `--ring-selftest` | Long press, drag, remove, add and Done on the popup with synthetic mouse events (never touches your saved layout) |
| `--pile-test <dir>` | Takes three made-up screenshots in a row, renders the stacked and fanned-out pile into `<dir>`, clicks it, and logs what a drag and Copy all carry (Copy all goes to a private pasteboard) |
| `--emoji-selftest` | Checks the keystroke the Emoji Picker sends (without sending it), the default shortcuts, and the one-time popup migration that adds new actions |
| `--grok-button-selftest` | Shows the button on screen for about 45 seconds and drives it with a made-up pointer: it must come back after a click and after a Glint capture in all three movement modes, in the right spot, go through its moods (calm, curious when the pointer is close, surprised when clicked, thinking when it comes back, calm again), and use under 1.5% CPU while still. Never sends the shortcut or touches your settings. Also checks the defaults (on only if Grok Bot is installed, 0.5 s, Following, 57 pt circle in an 89 pt panel), Electron accelerator parsing, ⌥Space chord (flagsChanged modifiers, device bits, without sending it), the exact gap at all four distances (12, 30, 60 and 100 pt) with edge clamping and a calm rest at each, circle hit-testing, Following / Halfway / Stagnant movement, drag versus click, idle blink phase and 3.5–6.5 s interval, persistent follow, click / Glint-busy hiding, the right-click menu for every mix of installed assistants (titles, separators, Other Assistants, Movement checkmark, live Point and Chat shortcut), that a click starts the default once even on a double-click, that the menu starts the other one, and what happens when the default or everything is missing, and the character (rest symmetry, eyes and mouth inside the real outline at every angle in every mood, yaw foreshortening, both-eyes blink, spring settle, squash clamp, idle breath bounds, padding fit) |
| `--sooty-selftest [folder]` | What Sooty does by itself: every face stays on the body, the smile when the pointer comes close, the welcome after five minutes away, the squint after a screenshot, room for a window that is dragged past, headphones on a call, fading while somebody types, leaving a filled screen, the offer to copy a screenshot's text, and moving off the line being typed on, all with a made-up clock, pointer, keys, window, screen and call. Then the same on the real button, on screen for about a minute and a half. Never touches your settings. With a folder it saves pictures of every face, lean and the headphones, and the one in the README |
| `--assistant-selftest` | Which assistant a click starts, what counts as installed, and how Skydive is opened. Starts nothing |
| `--settings-selftest [folder]` | Every Settings page with made-up choices: each fits without scrolling, looking changes nothing, and a click on a switch saves. With a folder it saves pictures of them all. Shows nothing |
| `--menu-selftest` | What is in the menu bar menu, and that every row does something. Opens nothing |
| `--awake-selftest` | Keeps the screen on for a few seconds and asks macOS whether it knows, and that it ends by itself. Shows nothing |
| `--skydive-trigger-test` | Opens Skydive once, the way a click does. Its panel has to show, and ChatGPT's window has to stay where it was, minimized included |
| `--grok-button-demo <dir>` | Renders the README walkthrough of the Grok Bot button into `<dir>` as PNG frames, offscreen, with the real drawing and motion code, plus `moods.png` with every color and mood on light and dark |
| `--grok-button-trigger-test` | Posts the Grok Bot Point and Chat shortcut once through the session tap and logs each event's type, keyCode, and flags to `~/Library/Logs/Glint/glint.log` |
| `--trackpad-selftest` | Feeds made-up touches through the trackpad edge gestures and logs what fired, plus whether a trackpad was found |
| `--scrolltest x,y,w,h` | Runs a real auto-scrolling capture on a screen region |
| `--pickertest <window title>` | Runs the real Keep on Top action through the picker and clicks that window |
| `--toptest <App or window title>` | Locks that window on top and logs frames, placement and visibility for 12 s (clicks the live view at 7 s) |
| `--edit <png>` | Opens the editor on an image |
| `--pin <png>` | Pins an image |
| `--frame <in.png> <out.png> <preset>` | Writes the image framed on a background (sunrise, ocean, mint, grape, slate, paper) |
| `--settings`, `--widget-open`, `--ring-open`, `--ring-edit` | Open that surface at launch |
| `--tour`, `--whats-new` | Open the welcome tour or the What's New card (add `-tour.startStep N` to start the tour at step N) |
| `--tour --tour-capture-test -tour.startStep 2` | Runs a real area capture while the tour sits on "Try it" and logs whether the step reacted (logs the saved files so you can remove them) |
| `-onboarding.simulateNewUser YES`, `-onboarding.simulateVersion 0.2.0` | Normal launch, but decide tour / What's New / nothing as a new user or for that version. Logs the decision and writes nothing to your settings |
| `--shots <dir>` | Renders every open Glint window to a PNG |
| `--demo <popup\|capture\|annotate> <scene.png> <x,y,w,h>` | Plays a scripted walkthrough on a stage window, for the README GIFs |

## README GIFs

```bash
docs/demo/record.sh
```

Records the three walkthroughs from `--demo` on a stage window showing a made-up dashboard (`docs/demo/scene.png`), refuses any clip that is cut short or has a frame showing anything but the demo, and writes `docs/popup-edit.gif`, `docs/capture.gif` and `docs/annotate.gif`. Pass `"" popup` (or `capture`, `annotate`) to redo one. Keep hands off the Mac for the minute it runs.

The Grok Bot GIF is rendered instead of recorded, so it needs no screen time:

```bash
Glint.app/Contents/MacOS/Glint --grok-button-demo /tmp/grok
ffmpeg -y -framerate 20 -i /tmp/grok/%03d.png -c:v ffv1 /tmp/grok.mkv && docs/demo/to-gif.sh /tmp/grok.mkv docs/grok-bot.gif 640 20
```

## Cutting a release

Bump `CFBundleShortVersionString` and `CFBundleVersion` in `project.yml` and `version` in `package.json`. If the release has something worth showing, add an entry for the new version to `WhatsNew.notes` in `Sources/Onboarding.swift` (media goes in `Sources/Resources/WhatsNew/`); people updating see it on their first two launches of that version. New users get the welcome tour instead. Commit, then push a version tag:

```bash
git tag v0.1.9 && git push origin v0.1.9
```

The release workflow (`.github/workflows/release.yml`) builds on a macOS runner, signs with the Developer ID, has Apple notarize and staple it, signs the update for Sparkle, and publishes the zip. It then adds the appcast entry and pins the tag and checksum into `bin/RELEASE` and `bin/SHA256`, so the installer fetches exactly that release. `scripts/release.sh` does the build, sign and notarize steps locally.

For a beta, push a tag with a hyphen ending in a number (`v0.2.3-beta.3`). It is signed and notarized the same way, published as a pre-release, and added to the appcast on Sparkle's `beta` channel, so only copies with Settings > General > Get beta builds on are offered it (a beta build has it on by default). It gets build number `<last release build>.<N>`, so leave `project.yml` alone until the real release. The installer pin is not touched.

## Diagnostic log

`defaults write com.barkimchi.glint debug.log -bool YES`, relaunch, and Glint writes each step (shortcuts registered and pressed, actions, picker shown or blocked, selections, Keep on Top locks) to `~/Library/Logs/Glint/glint.log`. Turn it off with `-bool NO`.
