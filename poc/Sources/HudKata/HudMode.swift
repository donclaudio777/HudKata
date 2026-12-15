// HUD mode (the owner's design, Dec 13; LCARS, Dec 14): the HUD window, always in the corner of the
// right-most display with HudKata's mark; the prefix (Cmd, Cmd; or Ctrl, Ctrl or Option, Option), or a
// click on it, turns it into a navy quarter-disc, the HUDs on LCARS rings round it (name and app icon),
// and it takes the keyboard: 1–9 and a–z slide that HUD in or out, an arrow makes the window that had
// the focus a HUD on that edge (or moves it there), ⌫ gives it back, Esc, a click elsewhere or a
// pause closes it. Every key of HudKata's follows the prefix, as tmux's do. A HUD in view has a frame
// on its three free sides, and a round tab at a far corner, with its name, that alone resizes it.
import AppKit
import Carbon
import QuartzCore

// MARK: Shapes

enum Shapes {
    /// HudKata's mark, about `r` round, centered on (0, 0), y up: a visor's arc over a window docked to
    /// its edge, and a chevron.
    static func mark(_ r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: CGPoint(x: 0, y: -r * 0.1), radius: r, startAngle: .pi * 20 / 180, endAngle: .pi * 160 / 180, clockwise: false)
        let body = CGRect(x: -r * 0.62, y: -r * 0.38, width: r * 1.24, height: r * 0.8)
        p.addPath(CGPath(roundedRect: body, cornerWidth: r * 0.12, cornerHeight: r * 0.12, transform: nil))
        p.move(to: CGPoint(x: -r * 0.62, y: r * 0.16))
        p.addLine(to: CGPoint(x: r * 0.62, y: r * 0.16))
        p.move(to: CGPoint(x: -r * 0.3, y: -r * 0.78))
        p.addLine(to: CGPoint(x: 0, y: -r * 0.55))
        p.addLine(to: CGPoint(x: r * 0.3, y: -r * 0.78))
        return p
    }

    /// A rectangle rounded on its left corners only (its right and bottom are a display's edges).
    static func tab(_ r: CGRect, radius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + radius, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY + radius), radius: radius)
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - radius))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX + radius, y: r.maxY), radius: radius)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

enum Palette {
    /// A HUD's color, by its number, round the six (HUD n takes color (n - 1) mod 6): the LCARS palette
    /// the owner settled on (Dec 14, 11:30 PM), for HUD mode, the frame and its round tab alike.
    static let colors: [NSColor] = [
        hex(0x5F94D5),  // blue (lcars.png)
        hex(0xE2B149),  // amber (lcars.png's gold, moved toward amber)
        hex(0x8EB4C8),  // pale blue (lcars.png's, darkened 20%)
        hex(0x65809E),  // slate (lcars.png)
        hex(0xBC6D68),  // rose (lcars-swatch.png)
        hex(0x718DA8),  // grey-blue (lcars.png)
    ]

    /// HUD mode's HudKata window, and the sectors' numbers: lcars.png's navy.
    static let navy = hex(0x192137)

    static func hex(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    static let orange = NSColor(srgbRed: 1.0, green: 0.55, blue: 0.10, alpha: 1)
    static let idle = NSColor(srgbRed: 0.10, green: 0.106, blue: 0.13, alpha: 0.94)
    /// The color, darkened toward the night: the round tab's fill.
    static func muted(_ c: NSColor) -> NSColor {
        let n = c.usingColorSpace(.sRGB) ?? c
        let dark = (r: 0.086, g: 0.094, b: 0.157)
        return NSColor(srgbRed: n.redComponent * 0.38 + dark.r * 0.62, green: n.greenComponent * 0.38 + dark.g * 0.62,
                       blue: n.blueComponent * 0.38 + dark.b * 0.62, alpha: 0.94)
    }
}

// MARK: The HUD window

/// A panel that takes the keyboard without making HudKata the active app.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The HUD window's content: every click in it is its, the first one too, and while it is the key
/// window, the keys.
final class HudView: NSView {
    var onClick: (() -> Void)?
    var onKey: ((NSEvent) -> Void)?
    var onMenu: ((NSEvent, NSView) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onMenu?(event, self) }
    override func keyDown(with event: NSEvent) { onKey?(event) }
}

@MainActor
final class HudWindow: NSObject, NSWindowDelegate {
    private let panel: KeyPanel
    private let view = HudView()
    private let body = CAShapeLayer()
    private let markLayer = CAShapeLayer()
    private let drops: NSPanel
    private var dropLayers: [CALayer] = []
    /// The tab, idle, in the panel (points, y up from the panel's bottom), and its center on the
    /// display (Accessibility's coordinates).
    private var tabRect = CGRect.zero
    private(set) var center = CGPoint.zero
    private(set) var screenRect = CGRect.zero
    private(set) var active = false
    /// The body and the mark, idle (the tab) and in HUD mode (a quarter-disc on the corner), set by layOut.
    private var idleBody: CGPath?, activeBody: CGPath?, idleMark: CGPath?, activeMark: CGPath?
    var onClick: (() -> Void)?
    var onKey: ((NSEvent) -> Void)?
    var onResign: (() -> Void)?
    var onMenu: ((NSEvent, NSView) -> Void)?
    var onDropClick: ((Int) -> Void)?
    var onDropMenu: ((Int, NSEvent, NSView) -> Void)?
    /// HUD mode's rings (the owner, Dec 14, LCARS; mockup 2): quarter-circles from 12 to 9 o'clock
    /// round the HUD window's bottom-right corner, the first starting at the HUD window's quarter-disc
    /// (108 points), each 64 deep, touching; each holds as many HUDs as keep their sectors 52 points
    /// across at its middle (4, 6, 8, 10, 11, ...), the rest going outward; a ring is split evenly among
    /// its HUDs, the first nearest 12 o'clock. Each sector: a ring's index, its radii and its angles (y up).
    static let quarter: CGFloat = 108, band: CGFloat = 64, leastArc: CGFloat = 52
    static func rings(count n: Int) -> [(ring: Int, r0: CGFloat, r1: CGFloat, a0: CGFloat, a1: CGFloat)] {
        var out: [(ring: Int, r0: CGFloat, r1: CGFloat, a0: CGFloat, a1: CGFloat)] = []
        var left = n, k = 0
        while left > 0 {
            let r0 = quarter + CGFloat(k) * band, r1 = r0 + band
            let fit = max(1, Int((.pi / 2) * (r0 + r1) / 2 / leastArc))
            let here = min(fit, left)
            let part = (.pi / 2) / CGFloat(here)
            for j in 0..<here {
                let a0 = .pi / 2 + part * CGFloat(j)
                out.append((k, r0, r1, a0, a0 + part))
            }
            left -= here
            k += 1
        }
        return out
    }

    /// The sectors last laid out: their HUDs' numbers and places, for clicks and the round.
    private var sectors: [(number: Int, r0: CGFloat, r1: CGFloat, a0: CGFloat, a1: CGFloat)] = []
    /// How many HUDs each ring held, last time, for the round.
    var ringCounts: [Int] {
        var counts: [Int: Int] = [:]
        for s in sectors { counts[Int(((s.r0 - Self.quarter) / Self.band).rounded()), default: 0] += 1 }
        return counts.keys.sorted().map { counts[$0]! }
    }
    /// The rings' center in their panel: its bottom right, the HUD window's bottom-right corner (y up).
    private var ringCenter: CGPoint { CGPoint(x: drops.frame.width, y: 0) }
    var dropsOnDisplay: CGRect {
        let f = drops.frame
        return CGRect(x: f.minX, y: Hud.mainHeight - f.maxY, width: f.width, height: f.height)
    }

    private func dropAt(_ p: CGPoint) -> Int? {
        let c = ringCenter
        let r = hypot(p.x - c.x, p.y - c.y)
        var a = atan2(p.y - c.y, p.x - c.x)
        if a < 0 { a += 2 * .pi }
        return sectors.first { r >= $0.r0 && r < $0.r1 && a >= $0.a0 && a < $0.a1 }?.number
    }

    /// HUD `n`'s sector's middle on the display (Accessibility's coordinates), for the round's clicks.
    func dropOnScreen(_ n: Int) -> CGPoint? {
        guard let s = sectors.first(where: { $0.number == n }) else { return nil }
        let rm = (s.r0 + s.r1) / 2, am = (s.a0 + s.a1) / 2
        let f = drops.frame
        let c = ringCenter
        return CGPoint(x: f.minX + c.x + rm * cos(am), y: Hud.mainHeight - (f.minY + c.y + rm * sin(am)))
    }

    override init() {
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 140), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        drops = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()
        for p in [panel, drops] as [NSPanel] {
            // The overlay's level: above other windows (parked ones too), below the Dock and the menu bar.
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        }
        panel.becomesKeyOnlyIfNeeded = false
        panel.delegate = self
        // The teardrops take clicks in HUD mode (a click toggles that HUD, a right click picks its
        // edge); the clear rest of the panel passes them through. It never takes the keyboard
        // (borderless). Closed, the panel is off the screen: a clear window still takes the mouse's
        // moves, and the hover of the apps under it stopped (the owner's Mac, Dec 14).
        drops.ignoresMouseEvents = true
        view.wantsLayer = true
        view.onClick = { [weak self] in self?.onClick?() }
        view.onKey = { [weak self] e in self?.onKey?(e) }
        view.onMenu = { [weak self] e, v in self?.onMenu?(e, v) }
        // The panel holds the view: idle, the panel is the tab alone and the view, the pop's size,
        // reaches out past its left and top (fitPanel).
        let holder = NSView()
        holder.wantsLayer = true
        holder.addSubview(view)
        panel.contentView = holder
        let dropsView = DropsView()
        dropsView.wantsLayer = true
        dropsView.hit = { [weak self] p in self?.dropAt(p) }
        dropsView.onClick = { [weak self] n in self?.onDropClick?(n) }
        dropsView.onMenu = { [weak self] n, e, v in self?.onDropMenu?(n, e, v) }
        drops.contentView = dropsView
        body.shadowColor = NSColor.black.cgColor
        body.shadowOpacity = 0.45
        body.shadowRadius = 10
        body.shadowOffset = CGSize(width: -2, height: 0)
        markLayer.fillColor = nil
        markLayer.lineWidth = 3
        markLayer.lineCap = .round
        markLayer.lineJoin = .round
        view.layer?.addSublayer(body)
        view.layer?.addSublayer(markLayer)
    }

    /// Its size, fixed: over what macOS keeps on screen of a window parked in the corner (87 points tall
    /// at the bottom, 40 wide at the side) and its shadow (R10.1).
    static let size = CGSize(width: 64, height: 108)
    /// Where it is (Accessibility's coordinates), and where the Dock was when it was placed.
    private(set) var spot = CGRect.zero
    private(set) var dockSeen: CGRect?
    private var watch: Timer?
    private var screens: NSObjectProtocol?

    /// The Dock's window, as the window server has it: its rectangle shows the display it's on, its side,
    /// and how far it reaches; none when it's hidden (auto-hide) or gone.
    static func dockRect() -> CGRect? {
        // Not from the window list: the Dock draws itself in a display-sized window at its level, the
        // only one there (round 11). Accessibility has the Dock's bar as its list (AXList), with its
        // place and size; while it is hidden (auto-hide), that is off every display.
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        let children = (AX.attribute(app, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        for child in children where (AX.attribute(child, kAXRoleAttribute) as? String) == (kAXListRole as String) {
            if let f = AX.frame(child), f.width > 20, f.height > 20,
               NSScreen.screens.contains(where: { s in
                   CGRect(x: s.frame.minX, y: Hud.mainHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height).intersects(f)
               }) {
                return f
            }
        }
        return nil
    }

    /// The Dock's windows at the Dock's level, for dockRect and the round's log.
    static func dockWindows() -> [CGRect] {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        let level = Int(CGWindowLevelForKey(.dockWindow))
        return list.compactMap { w in
            guard (w[kCGWindowOwnerName as String] as? String) == "Dock", (w[kCGWindowLayer as String] as? Int) == level,
                  let b = w[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: b)
        }
    }

    /// The bottom-right corner of the right-most display, unless the Dock lies over that spot: then just
    /// above a Dock along the bottom, or just left of one on the right. Its size never changes.
    static func spotFor(dock: CGRect?) -> CGRect {
        let corner = Hud.parkingCorner()
        var r = CGRect(x: corner.x - size.width, y: corner.y - size.height, width: size.width, height: size.height)
        if let dock, dock.intersects(r.insetBy(dx: -2, dy: -2)) {
            if dock.width >= dock.height { r.origin.y = dock.minY - size.height } else { r.origin.x = dock.minX - size.width }
        }
        return r
    }

    /// Places the HUD window (R10.1), and keeps it placed: again when the displays change, and when the
    /// Dock has moved, which a look every 3 seconds sees.
    func place() {
        layOut(Self.spotFor(dock: Self.dockRect()), dock: Self.dockRect())
        if watch == nil {
            watch = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.replaceIfMoved() }
            }
            screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.replaceIfMoved() }
            }
        }
    }

    private func replaceIfMoved() {
        guard !active else { return }
        let dock = Self.dockRect()
        let s = Self.spotFor(dock: dock)
        if s != spot {
            log("hud window: moved for the Dock (\(rect(dock))): \(rect(spot)) -> \(rect(s))")
            layOut(s, dock: dock)
        }
    }

    private func layOut(_ s: CGRect, dock: CGRect?) {
        spot = s
        dockSeen = dock
        screenRect = s
        let corner = Hud.parkingCorner()
        let flush = abs(s.maxX - corner.x) < 0.5 && abs(s.maxY - corner.y) < 0.5
        let w = s.width, h = s.height
        // In HUD mode the HUD window is a quarter-disc on its bottom-right corner, as deep as the tab is
        // tall (108 points), under the rings (R10.2); the panel is that square, the tab in its corner.
        let q = Self.quarter
        let pw = max(w, q), ph = max(h, q)
        view.frame = NSRect(x: 0, y: 0, width: pw, height: ph)
        fitPanel(popped: active)
        tabRect = CGRect(x: pw - w, y: 0, width: w, height: h)
        // The mark: idle, in the tab's middle; in HUD mode, on the center of the largest circle in the
        // quarter-disc, q / (1 + root 2) from both edges, and larger. Its drawing reaches 0.9 r above
        // its origin and 0.78 r below, so it goes 0.06 r lower to look centered.
        let markCenter = CGPoint(x: tabRect.midX, y: h / 2 - 18 * 0.06)
        let inset = q / (1 + CGFloat(2).squareRoot())
        var ti = CGAffineTransform(translationX: markCenter.x, y: markCenter.y)
        var ta = CGAffineTransform(translationX: pw - inset, y: inset - 24 * 0.06)
        idleMark = Shapes.mark(18).copy(using: &ti)
        activeMark = Shapes.mark(24).copy(using: &ta)
        let disc = CGMutablePath()
        disc.move(to: CGPoint(x: pw, y: 0))
        disc.addLine(to: CGPoint(x: pw - q, y: 0))
        disc.addArc(center: CGPoint(x: pw, y: 0), radius: q, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
        disc.closeSubpath()
        activeBody = disc
        center = CGPoint(x: s.midX, y: s.midY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Grow from its bottom right: the body's anchor is the tab's bottom right.
        body.frame = view.bounds
        body.anchorPoint = CGPoint(x: 1, y: 0)
        body.position = CGPoint(x: view.bounds.maxX, y: 0)
        body.bounds = view.bounds
        // Flush with the display's corner, rounded on its open side; elsewhere (by the Dock), all round.
        idleBody = flush ? Shapes.tab(tabRect, radius: 14)
                         : CGPath(roundedRect: tabRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        body.path = active ? activeBody : idleBody
        markLayer.frame = view.bounds
        markLayer.anchorPoint = CGPoint(x: 1, y: 0)
        markLayer.position = CGPoint(x: view.bounds.maxX, y: 0)
        markLayer.bounds = view.bounds
        markLayer.path = active ? activeMark : idleMark
        CATransaction.commit()
        look(active: active, animated: false)
        // The drops' panel: the quarter of the display the HUD window opens onto, from its bottom right.
        let side: CGFloat = 620
        drops.setFrame(NSRect(x: s.maxX - side, y: Hud.mainHeight - s.maxY, width: side, height: side), display: false)
        drops.contentView?.frame = NSRect(x: 0, y: 0, width: side, height: side)
        panel.orderFrontRegardless()
    }

    /// Idle: the dark tab. HUD mode: the navy quarter-disc, popping out from the corner. The mark is
    /// orange in both (the owner, Dec 14), moving to the disc's middle.
    private func look(active: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.path = active ? activeBody : idleBody
        body.fillColor = (active ? Palette.navy : Palette.idle).cgColor
        body.strokeColor = active ? nil : NSColor(white: 1, alpha: 0.18).cgColor
        body.lineWidth = 1
        markLayer.strokeColor = Palette.orange.cgColor
        let from = markLayer.presentation()?.path ?? markLayer.path
        markLayer.path = active ? activeMark : idleMark
        for layer in [body, markLayer] { layer.setValue(1.0, forKeyPath: "transform.scale") }
        CATransaction.commit()
        guard animated else { return }
        let move = CASpringAnimation(keyPath: "path")
        move.fromValue = from
        move.toValue = markLayer.path
        move.damping = 16
        move.stiffness = 260
        move.duration = move.settlingDuration
        markLayer.add(move, forKey: "move")
        if active {
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.8
            pop.toValue = 1
            pop.damping = 13
            pop.stiffness = 240
            pop.duration = pop.settlingDuration
            body.add(pop, forKey: "pop")
        }
    }

    /// The panel: the pop's size in HUD mode; idle, the tab alone, so its clear room for the pop
    /// doesn't take the mouse from the apps under it. The view stays put on the display.
    private func fitPanel(popped: Bool) {
        let s = spot
        let pw = view.frame.width, ph = view.frame.height
        let frame = popped ? NSRect(x: s.maxX - pw, y: Hud.mainHeight - s.maxY, width: pw, height: ph)
                           : NSRect(x: s.minX, y: Hud.mainHeight - s.maxY, width: s.width, height: s.height)
        panel.setFrame(frame, display: true)
        view.setFrameOrigin(NSPoint(x: popped ? 0 : -(pw - s.width), y: 0))
    }

    /// The panels' frames, for the round: the HUD window's, and the teardrops' panel's while on screen.
    var panelFrame: CGRect { panel.frame }
    var dropsOnScreen: Bool { drops.isVisible }

    /// The prefix: the navy quarter-disc, the HUDs out on the rings round it, and the keyboard.
    func activate(huds: [Hud]) {
        active = true
        fitPanel(popped: true)
        look(active: true, animated: true)
        showDrops(huds)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    func deactivate() {
        guard active else { return }
        active = false
        look(active: false, animated: true)
        hideDrops()
        if panel.isKeyWindow { panel.resignKey() }
        panel.orderFrontRegardless()
        // Back to the tab alone once the pop has settled, unless HUD mode opened again.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !active { fitPanel(popped: false) }
        }
    }

    var isKey: Bool { panel.isKeyWindow }
    /// HUD mode, or the HUD window pressed, which takes the keyboard before the click that opens HUD mode.
    var hasKeyboard: Bool { active || panel.isKeyWindow }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated { onResign?() }
    }

    // MARK: The rings

    private func showDrops(_ huds: [Hud]) {
        hideDrops(animated: false)
        guard let root = drops.contentView?.layer else { return }
        let c = ringCenter
        let laid = Self.rings(count: huds.count)
        for (i, hud) in huds.enumerated() {
            let s = laid[i]
            sectors.append((hud.number, s.r0, s.r1, s.a0, s.a1))
            let layer = sector(for: hud, s.r0, s.r1, s.a0, s.a1, center: c)
            root.addSublayer(layer)
            dropLayers.append(layer)
            // Out from the HUD window: each ring a moment after the one inside it.
            let grow = CASpringAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.6
            grow.toValue = 1
            grow.damping = 16
            grow.stiffness = 260
            grow.duration = grow.settlingDuration
            grow.beginTime = CACurrentMediaTime() + Double(s.ring) * 0.05
            grow.fillMode = .backwards
            layer.add(grow, forKey: "grow")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.16
            fade.beginTime = grow.beginTime
            fade.fillMode = .backwards
            layer.add(fade, forKey: "fade")
        }
        drops.ignoresMouseEvents = false
        drops.orderFrontRegardless()
        panel.orderFrontRegardless()
    }

    /// A HUD's sector: its color, a 1-point black line round it (2 pixels; neighbors share theirs), its
    /// app's icon centered in it, and its number (1 to 9, then a to z) on the inner edge in the corner
    /// nearest 9 o'clock, in navy.
    private func sector(for hud: Hud, _ r0: CGFloat, _ r1: CGFloat, _ a0: CGFloat, _ a1: CGFloat, center c: CGPoint) -> CALayer {
        let container = CALayer()
        container.frame = drops.contentView?.bounds ?? .zero
        container.anchorPoint = CGPoint(x: c.x / max(1, container.bounds.width), y: 0)
        container.position = c
        let shape = CAShapeLayer()
        let path = CGMutablePath()
        path.addArc(center: c, radius: r1, startAngle: a0, endAngle: a1, clockwise: false)
        path.addArc(center: c, radius: r0, startAngle: a1, endAngle: a0, clockwise: true)
        path.closeSubpath()
        shape.path = path
        shape.fillColor = hud.color.cgColor
        shape.strokeColor = NSColor.black.cgColor
        shape.lineWidth = 1
        container.addSublayer(shape)
        let rm = (r0 + r1) / 2, am = (a0 + a1) / 2
        let side = min(Self.band * 0.5, (a1 - a0) * rm * 0.5).rounded()
        let icon = CALayer()
        icon.contents = NSRunningApplication(processIdentifier: hud.pid)?.icon
        icon.contentsGravity = .resizeAspect
        icon.frame = CGRect(x: c.x + rm * cos(am) - side / 2, y: c.y + rm * sin(am) - side / 2, width: side, height: side)
        container.addSublayer(icon)
        let number = CATextLayer()
        number.string = Hud.label(hud.number)
        number.font = NSFont.boldSystemFont(ofSize: 14)
        number.fontSize = 14
        number.foregroundColor = Palette.navy.cgColor
        number.alignmentMode = .center
        number.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        let rn = r0 + 10, an = a1 - 9 / rn
        number.frame = CGRect(x: c.x + rn * cos(an) - 10, y: c.y + rn * sin(an) - 9, width: 20, height: 18)
        container.addSublayer(number)
        return container
    }

    private func hideDrops(animated: Bool = true) {
        let leaving = dropLayers
        dropLayers = []
        sectors = []
        drops.ignoresMouseEvents = true
        // Off the screen once they've gone, unless HUD mode opened again meanwhile.
        let offScreen = { [weak self] in
            guard let self, !self.active else { return }
            self.drops.orderOut(nil)
        }
        guard animated, !leaving.isEmpty else {
            leaving.forEach { $0.removeFromSuperlayer() }
            if animated { offScreen() }
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock {
            leaving.forEach { $0.removeFromSuperlayer() }
            MainActor.assumeIsolated { offScreen() }
        }
        for layer in leaving {
            layer.opacity = 0
            layer.setValue(0.6, forKeyPath: "transform.scale")
        }
        CATransaction.commit()
    }

    /// Where the drops are on the display, for the round's log.
    var dropCount: Int { dropLayers.count }
}

/// The teardrops' panel's content: a click on a teardrop is its HUD's, and the first one counts;
/// a click elsewhere passes through (the panel is clear there).
final class DropsView: NSView {
    var hit: ((CGPoint) -> Int?)?
    var onClick: ((Int) -> Void)?
    var onMenu: ((Int, NSEvent, NSView) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { hit?(point) != nil ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if let n = hit?(convert(event.locationInWindow, from: nil)) { onClick?(n) }
    }
    override func rightMouseDown(with event: NSEvent) {
        if let n = hit?(convert(event.locationInWindow, from: nil)) { onMenu?(n, event, self) }
    }
}

/// A menu item's action, as a closure.
final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func go() { run() }
}

// MARK: The frame around a HUD in view

/// A panel that takes the clicks over a strip of a HUD's window's edge: macOS's resize zones are there,
/// so the window can't be resized by its own edges.
final class StripView: NSView {
    var onDrag: ((CGSize) -> Void)?
    var onMenu: ((NSEvent, NSView) -> Void)?
    override func rightMouseDown(with event: NSEvent) { onMenu?(event, self) }
    private var last: NSPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The tab's: a circle filling the view, less where the window lies over it (`cut`, the view's
    /// coordinates); nil for a strip, which takes all of itself.
    var round: (cut: CGRect, radius: CGFloat)?
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        guard let round else { return self }
        let p = convert(point, from: superview)
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        if hypot(p.x - c.x, p.y - c.y) > bounds.width / 2 { return nil }
        if CGPath(roundedRect: round.cut, cornerWidth: round.radius, cornerHeight: round.radius, transform: nil).contains(p) { return nil }
        return self
    }
    /// The cursor over it: a hand that grabs on the tab (it drags), the arrow over a strip (not macOS's
    /// resize cursor for the window's edge, which doesn't resize). HudKata is never the active app, and
    /// cursor rects work only in the active app's key window, so a tracking area that works always sets
    /// it as the mouse enters and moves.
    private var tracking: NSTrackingArea?
    private var wanted: NSCursor { onDrag == nil ? .arrow : (last == nil ? .openHand : .closedHand) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
    /// How often the mouse was heard coming in and moving, for the round.
    static var heard = (entered: 0, moved: 0)
    override func mouseEntered(with event: NSEvent) {
        StripView.heard.entered += 1
        wanted.set()
    }
    override func mouseMoved(with event: NSEvent) {
        StripView.heard.moved += 1
        wanted.set()
    }
    override func mouseExited(with event: NSEvent) { if last == nil { NSCursor.arrow.set() } }
    override func mouseDown(with event: NSEvent) {
        last = NSEvent.mouseLocation
        wanted.set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let onDrag, let l = last else { return }
        let p = NSEvent.mouseLocation
        onDrag(CGSize(width: p.x - l.x, height: l.y - p.y))  // y down, as Accessibility's
        last = p
    }
    override func mouseUp(with event: NSEvent) {
        last = nil
        wanted.set()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: wanted) }
}

/// The window server lets an app that isn't the active one set the cursor only when its connection
/// says so: "SetsCursorInBackground", a private property (no public way exists; menu bar utilities use
/// it). Looked up at run time, so a macOS without it only loses the cursor. A2.11.
enum BackgroundCursor {
    private(set) static var result: String = "not tried"
    static func allow() {
        guard result == "not tried" else { return }
        typealias Default = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
        guard let d = dlsym(h, "_CGSDefaultConnection"), let s = dlsym(h, "CGSSetConnectionProperty") else {
            result = "not found"
            return
        }
        let cid = unsafeBitCast(d, to: Default.self)()
        let err = unsafeBitCast(s, to: SetProperty.self)(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        result = err == 0 ? "set" : "error \(err)"
    }
}

@MainActor
final class Decoration {
    /// The three strips (the sides not on the edge), and the tab.
    private var panels: [NSPanel] = []
    private var lines: [CAShapeLayer] = []
    private let tabNumber = CATextLayer()
    var resize: ((CGSize) -> Void)?
    /// A right click on the tab: its HUD's menu, as its teardrop's (R4.9, R10.3).
    var menu: ((NSEvent, NSView) -> Void)?
    private(set) var tabScreenRect = CGRect.zero

    init() {
        BackgroundCursor.allow()
        for i in 0..<4 {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
            p.isOpaque = false
            // Not quite clear: macOS passes a click on a window's fully clear pixels through to the
            // window under it, and a clear strip let the HUD's window be resized by its own edge.
            p.backgroundColor = NSColor(white: 0, alpha: 0.01)
            p.hasShadow = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let v = StripView()
            v.wantsLayer = true
            if i == 3 {
                // The round tab takes clicks only where it's drawn (StripView.round); its clear rest,
                // where the window cuts it, passes them on.
                p.backgroundColor = .clear
                v.onDrag = { [weak self] by in self?.resize?(by) }
                v.onMenu = { [weak self] e, view in self?.menu?(e, view) }
            }
            p.contentView = v
            let line = CAShapeLayer()
            line.fillColor = nil
            line.lineWidth = 3
            v.layer?.addSublayer(line)
            panels.append(p)
            lines.append(line)
        }
        tabNumber.fontSize = 18
        tabNumber.font = NSFont.boldSystemFont(ofSize: 18)
        tabNumber.foregroundColor = NSColor.white.cgColor
        tabNumber.alignmentMode = .center
        tabNumber.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        panels[3].contentView?.layer?.addSublayer(tabNumber)
    }

    /// Where the tab goes for each edge (R4.9): at the far side's corner, hanging off the bottom line
    /// (or standing on the top line, for the bottom edge), so its number reads upright.
    static func tabCorner(_ edge: Edge) -> (right: Bool, below: Bool) {
        switch edge {
        case .top: return (true, true)
        case .left: return (true, true)
        case .right: return (false, true)
        case .bottom: return (true, false)
        }
    }

    /// Frames the window at `f` (Accessibility's coordinates), docked to `edge` (no line on that side),
    /// in `color`, with the tab showing `number` at the corner tabCorner names.
    func show(around f: CGRect, edge: Edge, number: Int, color: NSColor, mainHeight: CGFloat) {
        let strip: CGFloat = 12, pad: CGFloat = 3, radius: CGFloat = 14
        func ns(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height) }
        // The line: around the window, `pad` out, open on the docked side, where it meets the edge.
        let minX = edge == .left ? f.minX : f.minX - pad, maxX = edge == .right ? f.maxX : f.maxX + pad
        let minY = edge == .top ? f.minY : f.minY - pad, maxY = edge == .bottom ? f.maxY : f.maxY + pad
        let line = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        // Its corners, clockwise from the top left; the open side is the one the edge names.
        let tl = CGPoint(x: line.minX, y: line.minY), tr = CGPoint(x: line.maxX, y: line.minY)
        let br = CGPoint(x: line.maxX, y: line.maxY), bl = CGPoint(x: line.minX, y: line.maxY)
        let run: [CGPoint]
        switch edge {
        case .top: run = [tl, bl, br, tr]
        case .right: run = [tr, tl, bl, br]
        case .bottom: run = [bl, tl, tr, br]
        case .left: run = [tl, tr, br, bl]
        }
        let path = CGMutablePath()  // Accessibility's coordinates
        path.move(to: run[0])
        path.addArc(tangent1End: run[1], tangent2End: run[2], radius: radius)
        path.addArc(tangent1End: run[2], tangent2End: run[3], radius: radius)
        path.addLine(to: run[3])
        // The strips, over the three sides the line runs along (where macOS's resize zones are).
        let h = strip / 2
        var sides: [CGRect] = []
        if edge != .left { sides.append(CGRect(x: line.minX - h, y: line.minY - h, width: strip, height: line.height + strip)) }
        if edge != .right { sides.append(CGRect(x: line.maxX - h, y: line.minY - h, width: strip, height: line.height + strip)) }
        if edge != .top { sides.append(CGRect(x: line.minX - h, y: line.minY - h, width: line.width + strip, height: strip)) }
        if edge != .bottom { sides.append(CGRect(x: line.minX - h, y: line.maxY - h, width: line.width + strip, height: strip)) }
        // The tab: a teardrop's round end (the owner, Dec 14, mockup 6): 38 points across, 45 degrees out
        // from the line's corner, its center half its radius past the corner curve's midpoint, so the
        // curve runs into its border; under the window, which cuts its corner out of it.
        let tabR: CGFloat = 19
        let corner = Self.tabCorner(edge)
        let out = CGPoint(x: corner.right ? 1 : -1, y: corner.below ? 1 : -1)  // away from the window (y down)
        let square = CGPoint(x: corner.right ? line.maxX : line.minX, y: corner.below ? line.maxY : line.minY)
        let k = CGFloat(0.5).squareRoot()
        let mid = CGPoint(x: square.x - out.x * radius + out.x * radius * k, y: square.y - out.y * radius + out.y * radius * k)
        let tabCenter = CGPoint(x: mid.x + out.x * tabR * 0.5 * k, y: mid.y + out.y * tabR * 0.5 * k)
        let tab = CGRect(x: tabCenter.x - tabR, y: tabCenter.y - tabR, width: tabR * 2, height: tabR * 2)
        tabScreenRect = tab
        let rects = sides + [tab]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, r) in rects.enumerated() {
            panels[i].setFrame(ns(r), display: false)
            panels[i].contentView?.frame = NSRect(origin: .zero, size: r.size)
            lines[i].frame = CGRect(origin: .zero, size: r.size)
            lines[i].strokeColor = color.cgColor
            lines[i].fillColor = nil
            if i < 3 {
                // The whole line, in this strip's own coordinates (y up); the strip shows its part.
                var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -r.minX, ty: r.maxY)
                lines[i].path = path.copy(using: &t)
            }
        }
        // The tab: the muted fill, a 4-point border in the bright color, the number in it; masked
        // where the window lies over it (the window's rect, in the tab's coordinates, y up).
        lines[3].path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: tabR * 2 - 4, height: tabR * 2 - 4), transform: nil)
        lines[3].fillColor = Palette.muted(color).cgColor
        lines[3].strokeColor = color.cgColor
        lines[3].lineWidth = 4
        let cut = CGRect(x: f.minX - tab.minX, y: tab.maxY - f.maxY, width: f.width, height: f.height)
        let windowRadius: CGFloat = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 16 : 10
        let mask = CAShapeLayer()
        let m = CGMutablePath()
        m.addRect(CGRect(x: 0, y: 0, width: tabR * 2, height: tabR * 2))
        m.addPath(CGPath(roundedRect: cut, cornerWidth: windowRadius, cornerHeight: windowRadius, transform: nil))
        mask.path = m
        mask.fillRule = .evenOdd
        panels[3].contentView?.layer?.mask = mask
        (panels[3].contentView as? StripView)?.round = (cut, windowRadius)
        tabNumber.string = Hud.label(number)
        tabNumber.foregroundColor = color.cgColor
        tabNumber.frame = CGRect(x: 0, y: tabR - 12, width: tabR * 2, height: 22)
        CATransaction.commit()
        for p in panels {
            p.invalidateCursorRects(for: p.contentView!)
            p.orderFrontRegardless()
        }
    }

    func hide() { panels.forEach { $0.orderOut(nil) } }

    var visible: Bool { panels.first?.isVisible ?? false }
}

// MARK: The prefix

/// The prefix: two taps of one modifier (Cmd, Ctrl or Option, either side), each pressed and let go
/// alone within 250 ms, the second begun within half a second of the first. Seen through global and
/// local event monitors, which need Accessibility and drop nothing (A2.1). Settings picks one modifier
/// and a side; with no Settings, the proof of concept takes any of the three, either side.
@MainActor
final class PrefixTaps {
    var fired: ((String) -> Void)?
    private var monitors: [Any] = []
    private var downAt: UInt64 = 0
    private var down: String?
    private var keyBetween = false
    private var lastTap: (modifier: String, end: UInt64)?
    private static let modifiers: [(String, NSEvent.ModifierFlags)] = [("Cmd", .command), ("Ctrl", .control), ("Option", .option)]

    init() {
        let flags: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.flagsChanged(e) } }
        let key: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.key() } }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: key) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { e in flags(e); return e }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in key(e); return e }) { monitors.append(m) }
    }

    private func key() {
        keyBetween = true
        lastTap = nil
    }

    /// Every modifier change seen, for the round's log.
    static var seen: [String] = []

    private func flagsChanged(_ e: NSEvent) {
        let f = e.modifierFlags.intersection([.command, .control, .option, .shift, .function])
        if PrefixTaps.seen.count < 200 {
            PrefixTaps.seen.append("key \(e.keyCode) flags \(String(e.modifierFlags.rawValue, radix: 16)) -> \(String(f.rawValue, radix: 16))")
        }
        if let alone = PrefixTaps.modifiers.first(where: { f == $0.1 }) {
            downAt = now()
            down = alone.0
            keyBetween = false
        } else if f.isEmpty, let which = down {
            let t = now()
            let tap = !keyBetween && Double(t - downAt) / 1e9 < 0.25
            down = nil
            guard tap else { lastTap = nil; return }
            if let last = lastTap, last.modifier == which, Double(t - last.end) / 1e9 < 0.5 {
                lastTap = nil
                fired?(which)
            } else {
                lastTap = (which, t)
            }
        } else {
            down = nil
            lastTap = nil
        }
    }

    /// A modifier pressed and let go, as a person would, for the round: Cmd, Ctrl or Option.
    nonisolated static func tap(_ modifier: String = "Cmd") {
        let code: Int
        let flag: CGEventFlags
        switch modifier {
        case "Ctrl": (code, flag) = (kVK_Control, .maskControl)
        case "Option": (code, flag) = (kVK_Option, .maskAlternate)
        default: (code, flag) = (kVK_Command, .maskCommand)
        }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            e?.type = .flagsChanged
            e?.flags = down ? flag : []
            e?.post(tap: .cghidEventTap)
            usleep(40_000)
        }
    }

    /// A key pressed and let go with no modifiers, as a person would, for the round.
    static func key(_ code: Int, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
    }
}

// MARK: The HUDs, and HUD mode

@MainActor
final class HudManager {
    let display: Display
    private(set) var huds: [Hud] = []
    let window = HudWindow()
    private let taps = PrefixTaps()
    /// The window that had the focus when HUD mode opened, and its app.
    private var remembered: (pid: pid_t, window: AXUIElement)?
    private var closeTimer: Timer?
    /// What happened, for the round's log.
    var events: [String] = []

    init(display: Display) {
        self.display = display
        window.place()
        window.onClick = { [weak self] in self?.window.active == true ? self?.close(giveFocusBack: true) : self?.open() }
        window.onKey = { [weak self] e in self?.key(e) }
        window.onResign = { [weak self] in
            guard let self, self.window.active else { return }
            self.note("HUD window lost the keyboard")
            self.close(giveFocusBack: false)
        }
        window.onDropClick = { [weak self] n in
            guard let self else { return }
            self.note("teardrop \(n) clicked")
            self.close(giveFocusBack: false)
            self.toggle(n)
        }
        window.onDropMenu = { [weak self] n, event, view in self?.popEdgeMenu(n, event: event, in: view, from: "teardrop") }
        window.onMenu = { [weak self] event, view in
            guard let self else { return }
            if self.window.active { self.close(giveFocusBack: true) }
            self.note("HUD window: its menu")
            NSMenu.popUpContextMenu(self.hudWindowMenu(), with: event, for: view)
        }
        taps.fired = { [weak self] which in
            self?.note("prefix: \(which), \(which)")
            if self?.window.active == true { self?.close(giveFocusBack: true) } else { self?.open() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.note("another Space")
                self.huds.forEach { $0.spaceChanged() }
            }
        }
    }

    private func note(_ s: String) {
        events.append(s)
        log("hud mode: \(s)")
    }

    /// The focused window of the app that has the keyboard, if it is on this Space. A click on the HUD
    /// window gives HudKata the keyboard before HUD mode opens: then it's the frontmost app's, which
    /// HudKata never is.
    private func rememberFocused() {
        let ours = ProcessInfo.processInfo.processIdentifier
        remembered = nil
        var holder = Hud.keyboardApp()
        if holder == nil || holder == ours { holder = NSWorkspace.shared.frontmostApplication?.processIdentifier }
        guard let p = holder, p != ours else { return }
        let app = AXUIElementCreateApplication(p)
        guard let w = (AX.attribute(app, kAXFocusedWindowAttribute) ?? AX.attribute(app, kAXMainWindowAttribute)).map({ $0 as! AXUIElement }),
              Hud.onScreen(w, pid: p) != nil else { return }
        remembered = (p, w)
    }

    /// The prefix (or a click on the HUD window, its equal): HUD mode.
    func open() {
        rememberFocused()
        window.activate(huds: huds)
        note("open (\(huds.count) HUDs; remembered \(remembered.map { AX.title($0.window) } ?? "nothing"))")
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.note("a pause")
                self?.close(giveFocusBack: true)
            }
        }
    }

    func close(giveFocusBack: Bool) {
        closeTimer?.invalidate()
        guard window.active else { return }
        window.deactivate()
        // Not to a window on another Space, if the user went to this one meanwhile: macOS would go back.
        if giveFocusBack, let r = remembered, Hud.onScreen(r.window, pid: r.pid) != nil {
            AX.raise(r.window)
            NSRunningApplication(processIdentifier: r.pid)?.activate()
        }
        note("close")
    }

    private func key(_ e: NSEvent) {
        let chars = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])  // not .function: arrows have it
        if mods == .command, chars == "q" {
            close(giveFocusBack: true)
            quit()
        } else if !mods.isEmpty {
            note("key \(chars) with \(mods.rawValue) does nothing")
        } else if e.keyCode == UInt16(kVK_Escape) {
            close(giveFocusBack: true)
        } else if let n = Hud.number(ofLabel: chars) {
            close(giveFocusBack: false)
            toggle(n)
        } else if e.keyCode == UInt16(kVK_Delete) || e.keyCode == UInt16(kVK_ForwardDelete) {
            close(giveFocusBack: false)
            giveBackRemembered()
        } else if let edge = [kVK_UpArrow: Edge.top, kVK_DownArrow: .bottom, kVK_LeftArrow: .left,
                              kVK_RightArrow: .right][Int(e.keyCode)] {
            close(giveFocusBack: false)
            bindOnEdge(edge)
        } else {
            note("key \(chars) does nothing yet")
        }
    }

    /// HUD `n` in or out, or, shown on another Space, the user to it (R6.3); when it goes out, the focus goes back to the window that had it.
    func toggle(_ n: Int) {
        guard let hud = huds.first(where: { $0.number == n }) else { return note("no HUD \(n)") }
        Task { @MainActor in
            let wasShown = hud.shown
            await hud.toggle()
            let out = wasShown && !hud.shown
            note("HUD \(n) \(out ? "out" : "in")")
            if out, let r = remembered, hud.window.map({ !CFEqual($0, r.window) }) ?? true {
                NSRunningApplication(processIdentifier: r.pid)?.activate()
            }
        }
    }

    /// H: the remembered window becomes a HUD, or, a HUD already, is given back as it was.
    /// An arrow in HUD mode (R10.4): the remembered window a HUD on that edge, or, if it is one
    /// already, moved there.
    /// An arrow in HUD mode (R10.4): the remembered window a HUD on that edge, or, if it is one
    /// already, moved there.
    func bindOnEdge(_ edge: Edge) {
        guard let r = remembered else { return note("\(edge.rawValue): no window") }
        if let hud = huds.first(where: { $0.window.map { CFEqual($0, r.window) } ?? false }) {
            return moveHud(hud.number, to: edge)
        }
        let used = Set(huds.map(\.number))
        guard let n = (1...Hud.most).first(where: { !used.contains($0) }) else { return note("\(Hud.most) HUDs already") }
        let hud = Hud(display: display)
        hud.number = n
        hud.color = Palette.colors[(n - 1) % Palette.colors.count]
        hud.edge = edge
        hud.hudKataHasKeyboard = { [weak self] in self?.window.hasKeyboard ?? false }
        let did = hud.bind(window: r.window, pid: r.pid)
        hud.onTabMenu = { [weak self, weak hud] event, view in
            guard let self, let hud else { return }
            self.popEdgeMenu(hud.number, event: event, in: view, from: "tab")
        }
        huds.append(hud)
        huds.sort { $0.number < $1.number }
        note("HUD \(Hud.label(n)) (\(edge.rawValue)): \(did)")
    }

    /// ⌫ in HUD mode (R2.5, R10.4): the remembered window's HUD given back.
    func giveBackRemembered() {
        guard let r = remembered else { return note("give back: no window") }
        guard let hud = huds.first(where: { $0.window.map { CFEqual($0, r.window) } ?? false }) else {
            return note("give back: not a HUD")
        }
        giveBack(hud.number)
    }

    /// HUD `n` given back (R2.5): its window back as it was, its number free again.
    func giveBack(_ n: Int) {
        guard let i = huds.firstIndex(where: { $0.number == n }) else { return }
        close(giveFocusBack: false)
        let hud = huds.remove(at: i)
        note("HUD \(Hud.label(n)) given back: \(hud.unbind())")
    }

    /// HUD `n`'s menu, on a right click on its sector or its frame's tab: Left, Top, Right, Bottom, its
    /// edge checked, a choice moving it there; and Remove from HUD, giving it back.
    private var menuActions: [MenuAction] = []
    private func popEdgeMenu(_ n: Int, event: NSEvent, in view: NSView, from: String) {
        guard let menu = edgeMenu(for: n) else { return }
        note("\(from) \(n): its menu")
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    func edgeMenu(for n: Int) -> NSMenu? {
        guard let hud = huds.first(where: { $0.number == n }) else { return nil }
        let menu = NSMenu(title: "HUD \(Hud.label(n))")
        menuActions = []
        for (title, e) in [("Left", Edge.left), ("Top", .top), ("Right", .right), ("Bottom", .bottom)] {
            let action = MenuAction { [weak self] in self?.moveHud(n, to: e) }
            menuActions.append(action)
            let item = NSMenuItem(title: title, action: #selector(MenuAction.go), keyEquivalent: "")
            item.target = action
            item.state = hud.edge == e ? .on : .off
            menu.addItem(item)
        }
        // Giving it back (R2.5; the owner, Dec 14, 11:37 PM).
        menu.addItem(.separator())
        let remove = MenuAction { [weak self] in self?.giveBack(n) }
        menuActions.append(remove)
        let item = NSMenuItem(title: "Remove from HUD", action: #selector(MenuAction.go), keyEquivalent: "")
        item.target = remove
        menu.addItem(item)
        return menu
    }

    /// HUD `n` to `edge`, on that edge's display, capped to 90% of it (R4.1).
    func moveHud(_ n: Int, to edge: Edge) {
        guard let hud = huds.first(where: { $0.number == n }) else { return }
        close(giveFocusBack: false)
        Task { @MainActor in note("HUD \(n): \(await hud.setEdge(edge))") }
    }

    /// Every HUD back in view, as quitting must (R7.3).
    func restoreAll() { huds.forEach { $0.restore() } }

    /// Quitting (R7.3, R10.4): what main gives it (every HUD back in view, then exit); the round
    /// counts it instead.
    var onQuit: (() -> Void)?
    private(set) var quitsAsked = 0
    func quit() {
        quitsAsked += 1
        note("quit")
        onQuit?()
    }

    /// The HUD window's own menu, on a right click (R10.1): Quit HudKata.
    private var hudMenuActions: [MenuAction] = []
    func hudWindowMenu() -> NSMenu {
        let menu = NSMenu(title: "HudKata")
        let action = MenuAction { [weak self] in self?.quit() }
        hudMenuActions = [action]
        let item = NSMenuItem(title: "Quit HudKata", action: #selector(MenuAction.go), keyEquivalent: "q")
        item.keyEquivalentModifierMask = .command
        item.target = action
        menu.addItem(item)
        return menu
    }

    var modeOpen: Bool { window.active }
    var dropCount: Int { window.dropCount }
}
