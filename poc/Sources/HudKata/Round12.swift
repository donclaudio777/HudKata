// Round 12: Secure Input (the owner, Dec 15): a browser's login page turns it on and may never turn it
// off, and the prefix goes unheard. What clears it, and what works in spite of it. Another process
// (HudKata --secure-input KIND SECONDS) turns it on: "stuck", in the background, never letting go;
// "app", an app in front with a window, never letting go; "field", an app in front whose password
// field has the focus, as AppKit does it, which lets go when it loses the focus.
import AppKit
import Carbon

@MainActor
enum SecureInput {
    static var on: Bool { IsSecureEventInputEnabled() }
    /// The process holding it, which the session's dictionary names (undocumented).
    static var holder: Int? { (CGSessionCopyCurrentDictionary() as? [String: Any])?["kCGSSessionSecureInputPID"] as? Int }
    static var now: [String: Any] { ["on": on, "holder": holder ?? -1] }

    /// The other process: turns it on, and stays for `seconds`.
    static func hold(_ kind: String, seconds: Double) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(kind == "stuck" ? .accessory : .regular)
        if kind != "stuck" {
            let w = NSWindow(contentRect: NSRect(x: 60, y: 120, width: 360, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "Log in"
            let field = NSSecureTextField(frame: NSRect(x: 20, y: 40, width: 320, height: 24))
            w.contentView?.addSubview(field)
            w.makeKeyAndOrderFront(nil)
            if kind == "field" { w.makeFirstResponder(field) }
            keepWindow = w
        }
        if kind != "field" { _ = EnableSecureEventInput() }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
        NSApp.run()
    }
    static var keepWindow: NSWindow?
    /// Which of the modifiers' states showed Cmd down, polled while it was tapped.
    static var polled = Set<String>()
}

@MainActor
enum Round12 {
    static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    static func run(display: Display, results: URL) async -> [String: Any] {
        var out: [String: Any] = [:]
        let note = results.appendingPathComponent("note.txt")
        try? "A HudKata proof-of-concept window.\n".write(to: note, atomically: true, encoding: .utf8)
        guard let text = Apps.open(name: "TextEdit", bundleID: "com.apple.TextEdit", argument: note.path),
              let finder = Apps.open(name: "Finder", bundleID: "com.apple.finder", argument: NSHomeDirectory()),
              let hotKey = HotKey() else { return ["error": "no TextEdit, Finder or hotkey"] }
        keep.append(hotKey)
        let manager = HudManager(display: display)
        keep.append(manager)
        text.app.activate()
        AX.raise(text.window)
        _ = Round6.waitFocused(text.app.processIdentifier)
        await pause(1)
        manager.open()
        await pause(0.5)
        PrefixTaps.key(kVK_UpArrow)
        await pause(1.5)
        guard let hud = manager.huds.first else { return ["error": "didn't bind", "events": manager.events] }

        func toFinder() async {
            finder.app.activate()
            AX.raise(finder.window)
            await pause(1.5)
        }
        func put(_ name: String, _ what: String, _ v: [String: Any]) {
            var r = out[name] as? [String: Any] ?? [:]
            r[what] = v
            out[name] = r
            log("secure \(name), \(what): \(v)")
        }
        /// What works now: each way in, with Finder (or the helper) in front.
        func ways(_ name: String, front: () async -> Void) async {
            // The prefix, what its monitors saw, and the modifiers' state polled meanwhile.
            await front()
            PrefixTaps.seen = []
            SecureInput.polled = []
            let poll = Timer(timeInterval: 0.008, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) { SecureInput.polled.insert("session") }
                    if CGEventSource.flagsState(.hidSystemState).contains(.maskCommand) { SecureInput.polled.insert("hid") }
                    if NSEvent.modifierFlags.contains(.command) { SecureInput.polled.insert("NSEvent") }
                }
            }
            RunLoop.main.add(poll, forMode: .common)
            // Posted off the main thread, which has the monitors and the timer to run.
            await Task.detached {
                PrefixTaps.tap()
                try? await Task.sleep(nanoseconds: 90_000_000)
                PrefixTaps.tap()
            }.value
            await pause(0.6)
            poll.invalidate()
            put(name, "prefix", ["opened": manager.modeOpen, "flagsSeen": PrefixTaps.seen.count, "polled": SecureInput.polled.sorted(),
                                 "hasKeyboard": Hud.keyboardApp() == getpid(), "secure": SecureInput.now])
            if manager.modeOpen { manager.close(giveFocusBack: true) }
            await pause(0.5)
            // A registered hotkey, opening HUD mode with no click.
            await front()
            var heard = 0
            HotKey.pressed = { heard += 1; manager.open() }
            HotKey.press()
            await pause(0.8)
            let keyboard = Hud.keyboardApp() == getpid()
            let before = hud.shown
            PrefixTaps.key(kVK_ANSI_1)
            await pause(2.5)
            put(name, "hotkey", ["heard": heard, "hudModeHadKeyboard": keyboard, "key1Worked": hud.shown != before, "shown": hud.shown,
                                 "hudHasKeyboard": Hud.keyboardApp() == hud.pid, "secure": SecureInput.now])
            if manager.modeOpen { manager.close(giveFocusBack: false) }
            if hud.shown { manager.toggle(1); await pause(2) }
            // A click on the HUD window, then the HUD's key, then typing into the HUD.
            await front()
            await Mouse.click(at: manager.window.center)
            await pause(0.8)
            let opened = manager.modeOpen, has = Hud.keyboardApp() == getpid(), wasShown = hud.shown
            PrefixTaps.key(kVK_ANSI_1)
            await pause(2.5)
            put(name, "click", ["opened": opened, "hudModeHadKeyboard": has, "key1Worked": hud.shown != wasShown, "shown": hud.shown,
                                "hudHasKeyboard": Hud.keyboardApp() == hud.pid,
                                "hudFrontmost": NSWorkspace.shared.frontmostApplication?.processIdentifier == hud.pid,
                                "secure": SecureInput.now])
            if manager.modeOpen { manager.close(giveFocusBack: false) }
            if hud.shown { manager.toggle(1); await pause(2) }
        }

        await toFinder()
        put("off", "state", SecureInput.now)
        await ways("off") { await toFinder() }

        for kind in ["stuck", "app", "field"] {
            guard let exe = Bundle.main.executablePath else { break }
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: exe)
            helper.arguments = ["--secure-input", kind, "150"]
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            guard (try? helper.run()) != nil else { continue }
            await pause(2)
            let app = NSRunningApplication(processIdentifier: helper.processIdentifier)
            func toHelper() async {
                if kind == "stuck" { return await toFinder() }
                app?.activate()
                await pause(1.5)
            }
            await toHelper()
            put(kind, "state", SecureInput.now.merging(["helper": Int(helper.processIdentifier), "helperInFront": app?.isActive ?? false]) { a, _ in a })
            await ways(kind, front: toHelper)
            // What clears it, each from the same start.
            await toHelper()
            put(kind, "clear 0 before", SecureInput.now)
            await toFinder()
            put(kind, "clear 1 another app in front", SecureInput.now)
            await toHelper()
            let d = DisableSecureEventInput()
            await pause(0.3)
            put(kind, "clear 2 disabled by HudKata", SecureInput.now.merging(["err": Int(d)]) { a, _ in a })
            let e = EnableSecureEventInput()
            await pause(0.3)
            let during = SecureInput.now
            let f = DisableSecureEventInput()
            await pause(0.3)
            put(kind, "clear 3 enabled and disabled by HudKata", SecureInput.now.merging(["during": during, "errs": [Int(e), Int(f)]]) { a, _ in a })
            await toHelper()
            await Mouse.click(at: manager.window.center)
            NSApp.activate(ignoringOtherApps: true)
            await pause(1)
            let e2 = EnableSecureEventInput(), f2 = DisableSecureEventInput()
            await pause(0.5)
            put(kind, "clear 4 HudKata clicked, made active, then enabled and disabled",
                SecureInput.now.merging(["hudKataActive": NSApp.isActive, "errs": [Int(e2), Int(f2)]]) { a, _ in a })
            if manager.modeOpen { manager.close(giveFocusBack: false) }
            NSApp.deactivate()
            await pause(0.5)
            helper.terminate()
            await pause(1.5)
            put(kind, "ended", SecureInput.now)
        }
        out["events"] = manager.events
        manager.restoreAll()
        return out
    }
}
