// HudKata hud: the HUD, for a person to try: Ctrl+Option+Cmd+H docks the focused window to the top
//   edge, then slides it out and in; Ctrl+C quits, bringing it back.
// HudKata RESULTS_DIR [ROUND]: runs a round's spikes (7 by default; 6; 4, with round 5's; 3; 1 for rounds 1 and 2's) and
//   writes RESULTS_DIR/results.json, with pictures beside it.
import AppKit

let args = CommandLine.arguments

// HudKata --set-icon IMAGE FILE: gives FILE the icon IMAGE, for packaging (the .dmg's text files).
if args.count == 4 && args[1] == "--set-icon" {
    let ok = MainActor.assumeIsolated {
        NSWorkspace.shared.setIcon(NSImage(contentsOfFile: args[2]), forFile: args[3], options: [])
    }
    exit(ok ? 0 : 1)
}
// HudKata --key-panel SECONDS: for round 11, a panel that takes the keyboard without making its app
// the active one, as iTerm2's hotkey window does; gone after SECONDS.
if args.count == 3 && args[1] == "--key-panel" {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let panel = KeyPanel(contentRect: NSRect(x: 180, y: 300, width: 420, height: 180),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "A panel that takes the keyboard"
        panel.level = .floating
        panel.makeKeyAndOrderFront(nil)
        keepPanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(args[2]) ?? 3)) { exit(0) }
        NSApp.run()
    }
}
// HudKata --secure-input KIND SECONDS: for round 12, a process that turns Secure Input on.
if args.count == 4 && args[1] == "--secure-input" {
    MainActor.assumeIsolated { SecureInput.hold(args[2], seconds: Double(args[3]) ?? 60) }
}
let results = URL(fileURLWithPath: args.count > 1 ? args[1] : "results", isDirectory: true)
let round = args.count > 2 ? args[2] : "11"
/// The HUD for a person: `HudKata hud` in a terminal, or HudKata.app opened (no arguments in a bundle).
let bundled = Bundle.main.bundlePath.hasSuffix(".app")
let interactive = (args.count > 1 && args[1] == "hud") || (bundled && args.count == 1)
if !interactive { try? FileManager.default.createDirectory(at: results, withIntermediateDirectories: true) }

// A round that stalls ends here, with what it has logged, rather than at the job's time limit.
if !interactive { DispatchQueue.global().asyncAfter(deadline: .now() + 600) {
    log("watchdog: the round took more than 10 minutes; stopping")
    exit(2)
} }

@MainActor var keepPanel: NSPanel?
var report: [String: Any] = [:]
/// What must live as long as the process: the hotkey, the Ctrl+C handler.
var keep: [Any] = []
/// The HUD the hotkey drives.
@MainActor var activeHud: Hud?

func save() {
    do {
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: results.appendingPathComponent("results.json"))
    } catch {
        log("couldn't write results.json: \(error)")
    }
}

/// The round, or the HUD for a person, run as a task inside AppKit's event loop: hotkeys arrive through
/// that loop, and the round's awaits resume on the main queue it drains. (Round 4 ran the loop from
/// inside an async main, which holds the main queue, so nothing queued on it ever ran.)
@MainActor
func runMain() async {
    report["environment"] = Spikes.environment()
    log("environment: \(report["environment"]!)")

    let permissions = await Spikes.permissions()
    report["permissions"] = permissions
    log("permissions: \(permissions)")

    if interactive {
        guard permissions["accessibility"] as? Bool == true, permissions["screenCaptureKit"] as? Bool == true else {
            if bundled {
                Permissions.ask(accessibility: permissions["accessibility"] as? Bool == true)
            } else {
                log("HudKata needs Accessibility and Screen Recording for the terminal it runs in (poc/README.md)")
            }
            exit(1)
        }
        let manager = HudManager(display: Display.main)
        signal(SIGINT, SIG_IGN)
        let quit = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        quit.setEventHandler {
            MainActor.assumeIsolated { manager.restoreAll() }
            log("brought the windows back; bye")
            exit(0)
        }
        quit.resume()
        log("The prefix (Cmd, Cmd; or Ctrl, Ctrl; or Option, Option), or a click on the HUD window, opens HUD mode: an arrow makes the focused window a HUD on that edge, ⌫ gives it back, 1-9 and a-z slide one in or out, Esc closes. Ctrl+C quits, bringing the windows back.")
        manager.onQuit = {
            manager.restoreAll()
            log("brought the windows back; bye")
            exit(0)
        }
        keep += [manager, quit, StatusMenu(quit: {
            manager.restoreAll()
            exit(0)
        })]
        return
    }

    save()

    guard permissions["accessibility"] as? Bool == true else {
        log("no Accessibility: the spikes that need it are skipped")
        exit(0)
    }

    let display = Display.main
    let note = results.appendingPathComponent("note.txt")
    try? "A HudKata proof-of-concept window.\n".write(to: note, atomically: true, encoding: .utf8)

    let apps: [(String, String, String)] = [
        ("TextEdit", "com.apple.TextEdit", note.path),
        ("Safari", "com.apple.Safari", "https://example.com"),
    ]
    var perApp: [String: Any] = [:]
    if round == "11" {
        report["hudMode"] = await Round11.run(display: display, results: results)
        save()
        Apps.endLaunched()
        log("done")
        exit(0)
    }
    if round == "12" {
        report["secureInput"] = await Round12.run(display: display, results: results)
        save()
        Apps.endLaunched()
        log("done")
        exit(0)
    }
    if round == "7" {
        guard let hotKey = HotKey() else {
            report["error"] = "no hotkey"
            save()
            exit(0)
        }
        keep.append(hotKey)
        HotKey.pressed = { Task { @MainActor in await activeHud?.toggle() } }

        // TextEdit's note, with another window beside it: ten toggles, now that a capture takes only
        // a window on screen, and the picture carries the window's own shadow.
        log("== TextEdit, round 7")
        let note2 = results.appendingPathComponent("note2.txt")
        try? "The other window.\n".write(to: note2, atomically: true, encoding: .utf8)
        if let first = Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note.path),
           Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note2.path) != nil {
            pump(1.0)
            let target = AX.windows(pid: first.app.processIdentifier).first { AX.title($0).hasPrefix("note.txt") } ?? first.window
            first.app.activate()
            AX.raise(target)
            _ = Round6.waitFocused(first.app.processIdentifier)
            pump(0.5)
            let hud = Hud(display: display)
            activeHud = hud
            hud.bind(window: target, pid: first.app.processIdentifier)
            pump(0.5)
            let toggles = await Round6.toggles(hud, name: "TextEdit", toggles: 10, keep: 2, display: display, results: results)
            perApp["TextEdit"] = ["toggles": toggles, "events": hud.events] as [String: Any]
            hud.restore()
        } else {
            perApp["TextEdit"] = ["error": "no windows"]
        }
        report["apps"] = perApp
        save()

        // The Electron app's only window, bound directly (launched by this process, it doesn't take the
        // focus): kept docked when dragged, then out and in at each of the four edges.
        log("== Electron, round 7")
        if let electron = ProcessInfo.processInfo.environment["HUDPOC_ELECTRON"],
           let electronApp = ProcessInfo.processInfo.environment["HUDPOC_ELECTRON_APP"],
           let t = Apps.launch(name: "Electron", executable: electron, arguments: [electronApp]) {
            pump(3.0)
            let hud = Hud(display: display)
            activeHud = hud
            hud.bind(window: t.window, pid: t.app.processIdentifier)
            pump(0.5)
            var r: [String: Any] = ["stayDocked": await Round6.stayDocked(hud, display: display, results: results)]
            var edges: [String: Any] = [:]
            for edge in Edge.allCases {
                hud.edge = edge
                hud.dock()
                pump(0.6)
                edges[edge.rawValue] = ["docked": rect(hud.window.flatMap(AX.frame)),
                                        "toggles": await Round6.toggles(hud, name: "Electron-\(edge.rawValue)", toggles: 1, keep: 2,
                                                                        display: display, results: results)] as [String: Any]
            }
            r["edges"] = edges
            // Round 8: the double-tap chord, on the window docked to the top again.
            hud.edge = .top
            hud.dock()
            pump(0.6)
            r["doubleTap"] = await Round8.doubleTap(hud)
            r["events"] = hud.events
            perApp["Electron"] = r
            hud.restore()
        } else {
            perApp["Electron"] = ["error": "no window"]
        }
        report["apps"] = perApp
        save()
        Apps.endLaunched()
        log("done")
        exit(0)
    }
    if round == "6" {
        guard let hotKey = HotKey() else {
            report["error"] = "no hotkey"
            save()
            exit(0)
        }
        keep.append(hotKey)
        HotKey.pressed = { Task { @MainActor in await activeHud?.toggle() } }

        // TextEdit: the note, with another window beside it. Bound, kept docked, then ten toggles.
        log("== TextEdit, round 6")
        let note2 = results.appendingPathComponent("note2.txt")
        try? "The other window.\n".write(to: note2, atomically: true, encoding: .utf8)
        if let first = Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note.path),
           Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note2.path) != nil {
            pump(1.0)
            let target = AX.windows(pid: first.app.processIdentifier).first { AX.title($0).hasPrefix("note.txt") } ?? first.window
            first.app.activate()
            AX.raise(target)
            AXUIElementSetAttributeValue(target, kAXMainAttribute as CFString, kCFBooleanTrue)
            _ = Round6.waitFocused(first.app.processIdentifier)
            pump(0.5)
            activeHud = Hud(display: display)
            if await Round6.bind(activeHud!) {
                perApp["TextEdit"] = [
                    "stayDocked": await Round6.stayDocked(activeHud!, display: display, results: results),
                    "toggles": await Round6.toggles(activeHud!, name: "TextEdit", toggles: 10, keep: 2, display: display, results: results),
                    "events": activeHud!.events,
                ] as [String: Any]
                activeHud!.restore()
            } else {
                perApp["TextEdit"] = ["error": "didn't bind"]
            }
        } else {
            perApp["TextEdit"] = ["error": "no windows"]
        }
        report["apps"] = perApp
        save()

        // Safari's only window, then an Electron app's: ten toggles each.
        var others: [(String, () -> TestApp?)] = [
            ("Safari", { Apps.open(name: "Safari", bundleID: "com.apple.Safari", argument: "https://example.com") }),
        ]
        if let electron = ProcessInfo.processInfo.environment["HUDPOC_ELECTRON"],
           let electronApp = ProcessInfo.processInfo.environment["HUDPOC_ELECTRON_APP"] {
            others.append(("Electron", { Apps.launch(name: "Electron", executable: electron, arguments: [electronApp]) }))
        }
        for (name, open) in others {
            log("== \(name), round 6")
            guard let t = open() else {
                perApp[name] = ["error": "no window"]
                continue
            }
            pump(3.0)
            t.app.activate()
            AX.raise(t.window)
            let focused = Round6.waitFocused(t.app.processIdentifier)
            pump(0.5)
            activeHud = Hud(display: display)
            if await Round6.bind(activeHud!) {
                perApp[name] = [
                    "focused": focused,
                    "toggles": await Round6.toggles(activeHud!, name: name, toggles: 10, keep: 2, display: display, results: results),
                    "events": activeHud!.events,
                ] as [String: Any]
                activeHud!.restore()
            } else {
                perApp[name] = ["error": "didn't bind", "focused": focused]
            }
            report["apps"] = perApp
            save()
        }
        Apps.endLaunched()
        log("done")
        exit(0)
    }
    if round == "4" {
        // The overlay now below the Dock: Safari's handover again, where round 3's picture covered the Dock.
        log("== Safari, round 4")
        if let safari = Apps.open(name: "Safari", bundleID: "com.apple.Safari", argument: "https://example.com") {
            pump(4.0) // the page loaded, so the picture isn't of a blank page (round 4's was)
            perApp["Safari"] = ["slideAppHidden": await Round3.slide(safari, display: display, away: .appHidden, results: results)]
        } else {
            perApp["Safari"] = ["error": "no window"]
        }
        report["apps"] = perApp
        save()

        // TextEdit with two windows: one out of sight and back while the other stays.
        log("== TextEdit, round 4")
        let note2 = results.appendingPathComponent("note2.txt")
        try? "The other window.\n".write(to: note2, atomically: true, encoding: .utf8)
        guard let first = Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note.path),
              let second = Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note2.path) else {
            log("TextEdit: no windows")
            exit(0)
        }
        pump(1.0)
        let windows = AX.windows(pid: first.app.processIdentifier)
        let target = windows.first { AX.title($0).hasPrefix("note.txt") } ?? first.window
        let other = windows.first { AX.title($0).hasPrefix("note2") } ?? second.window
        report["oneWindow"] = await Round4.oneWindow(app: first.app, target: target, other: other, display: display, results: results)
        save()

        report["captureDuringStream"] = await Round4.captureDuringStream(pid: first.app.processIdentifier,
                                                                        frame: AX.frame(target), display: display)
        save()

        // The HUD, by its hotkey: first TextEdit's note window, with another window beside it, then
        // Safari's only window.
        guard let hotKey = HotKey() else {
            report["hud"] = ["error": "no hotkey"]
            save()
            exit(0)
        }
        keep.append(hotKey)
        HotKey.pressed = { Task { @MainActor in await activeHud?.toggle() } }

        first.app.activate()
        AX.raise(target)
        AXUIElementSetAttributeValue(target, kAXMainAttribute as CFString, kCFBooleanTrue)
        pump(0.5)
        activeHud = Hud(display: display)
        report["hudTextEdit"] = await Round4.driveHud(activeHud!, name: "hud-TextEdit", presses: 5, results: results)
        save()

        if let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first {
            safari.activate()
            pump(0.8)
            activeHud = Hud(display: display)
            report["hudSafari"] = await Round4.driveHud(activeHud!, name: "hud-Safari", presses: 3, results: results)
            save()
        }
        log("done")
        exit(0)
    }
    if round == "3" {
        for (name, bundleID, argument) in apps {
            log("== \(name), round 3")
            guard let t = Apps.open(name: name, bundleID: bundleID, argument: argument) else {
                perApp[name] = ["error": "no window"]
                continue
            }
            var r: [String: Any] = ["title": AX.title(t.window), "frame": rect(AX.frame(t.window))]
            r["axHide"] = await Round3.axHide(t, display: display, results: results)
            r["slideAppHidden"] = await Round3.slide(t, display: display, away: .appHidden, results: results)
            r["slideParkedBottom"] = await Round3.slide(t, display: display, away: .parkedBottom, results: results)
            perApp[name] = r
            report["apps"] = perApp
            save()
        }
        log("done")
        exit(0)
    }
    for (name, bundleID, argument) in apps {
        log("== \(name)")
        guard let t = Apps.open(name: name, bundleID: bundleID, argument: argument) else {
            perApp[name] = ["error": "no window"]
            continue
        }
        var r: [String: Any] = ["title": AX.title(t.window), "frame": rect(AX.frame(t.window))]
        r["axTiming"] = Spikes.axTiming(t)
        log("axTiming: \(r["axTiming"]!)")
        r["walls"] = Spikes.walls(t, display: display)
        log("walls: \(r["walls"]!)")
        r["pictures"] = await Spikes.pictures(t, display: display, results: results)
        log("pictures: \(r["pictures"]!)")
        r["outOfSight"] = await Spikes.outOfSight(t, display: display, results: results)
        log("outOfSight: \(r["outOfSight"]!)")
        perApp[name] = r
        report["apps"] = perApp
        save()
    }
    report["apps"] = perApp
    save()
    log("done")
    exit(0)
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in
        await runMain()
    }
    NSApp.run()
}
