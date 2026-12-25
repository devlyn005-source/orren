import AppKit
import ServiceManagement

final class DesktopWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Him and his seat. The window is wider, to leave room for the message board on either side.
    var figure: NSRect { frame.insetBy(dx: max(0, (frame.width - frame.height * AppDelegate.figure.width / AppDelegate.figure.height) / 2), dy: 0) }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static let figure = NSSize(width: 310, height: 420), wing = 212.0
    let news = News(), ears = Ears()
    let store = UserDefaults.standard
    var window: DesktopWindow!
    var view: CharacterView!
    let chat = Chat()
    var talk: ChatWindow!

    func applicationDidFinishLaunching(_ n: Notification) {
        store.register(defaults: ["scale": 1.0, "onTop": true, "follow": true, "dozes": true, "whistles": true, "thrift": true, "clock": true, "battery": true, "leaves": true, "dances": true])
        window = DesktopWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.title = "Orren"
        window.animationBehavior = .none      // a locked screen can freeze the opening animation halfway
        view = CharacterView(frame: NSRect(origin: .zero, size: size))
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        view.layer?.isOpaque = false
        window.contentView = view
        view.followCursor = store.bool(forKey: "follow") && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        view.dozes = store.bool(forKey: "dozes")
        view.whistles = store.bool(forKey: "whistles")
        view.savesPower = store.bool(forKey: "thrift")
        guard let url = Bundle.main.url(forResource: "orren", withExtension: "usdz") else { fail("His model file is missing."); return }
        do { try view.load(url) } catch { fail(error.localizedDescription); return }
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel("Orren, a small silver-haired swordsman sitting on a stone")
        view.menuProvider = { [weak self] in self?.menu() ?? NSMenu() }
        view.onMoved = { [weak self] in self?.savePosition(); self?.talk.follow() }
        view.onDrag = { [weak self] in self?.talk.follow() }
        view.onClick = { [weak self] in self?.talk.toggle() }
        view.onLedge = { [weak self] in self?.tapLedge() }
        view.mayTell = { [weak self] in self?.talk?.shown != true }
        view.ledgeSide = { [weak self] in
            guard let w = self?.window, let s = (w.screen ?? NSScreen.main)?.visibleFrame else { return 1 }
            return w.frame.maxX <= s.maxX + 12 || w.frame.minX < s.minX - 12 ? 1 : -1
        }
        view.leaves = store.bool(forKey: "leaves")
        view.ledge?.showsTime = store.bool(forKey: "clock")
        news.onNotice = { [weak self] in self?.view.ledge?.post($0) }
        chat.body = view
        talk = ChatWindow(chat: chat, figure: window)
        view.held?.onChange = { [weak self] in DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.view.refreshMask() } }
        applyLevel()
        place()

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--frames"), args.count > i + 1 { frames(args[i + 1]); return }
        if let i = args.firstIndex(of: "--selftest"), args.count > i + 1 { SelfTest(self).run(args[i + 1]); return }
        news.start()
        view.dances = store.bool(forKey: "dances")
        ears.onBeat = { [weak self] in if self?.previewing != true { self?.view.hear($0) } }
        ears.on = view.dances
        mainMenu()
        window.orderFrontRegardless()
        view.startAnimating()
#if SHARED
        if !store.bool(forKey: "met") { store.set(true, forKey: "met"); talk.show() }      // introduces himself once
#endif
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensChanged), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    var size: NSSize { let k = store.double(forKey: "scale"); return NSSize(width: (Self.figure.width + 2 * Self.wing) * k, height: Self.figure.height * k) }

    func fail(_ why: String) {
        let a = NSAlert()
        a.messageText = "Orren couldn't appear"
        a.informativeText = why
        a.runModal()
        NSApp.terminate(nil)
    }

    // MARK: Position

    func place() {
        let k = store.double(forKey: "scale"), wing = Self.wing * k, him = NSSize(width: Self.figure.width * k, height: Self.figure.height * k)
        let saved = (store.object(forKey: "x") as? Double).flatMap { x in (store.object(forKey: "y") as? Double).map { NSPoint(x: x, y: $0) } }
        var at = NSPoint.zero
        if let p = saved, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(NSRect(origin: p, size: him).insetBy(dx: 60, dy: 60)) }) { at = p }
        else if let s = NSScreen.main?.visibleFrame { at = NSPoint(x: s.maxX - him.width - 24, y: s.minY - him.height * 0.03) }
        window.setFrame(NSRect(x: at.x - wing, y: at.y, width: size.width, height: size.height), display: true)
    }

    func savePosition() {
        store.set(Double(window.figure.minX), forKey: "x")
        store.set(Double(window.frame.minY), forKey: "y")
    }

    @objc func screensChanged() { place(); talk.follow() }

    func applyLevel() {
        let top = store.bool(forKey: "onTop")
        window.level = top ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }

    // MARK: Menus

    func menu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Chat", action: #selector(openChat), keyEquivalent: "").target = self
        m.addItem(withTitle: "New Conversation", action: #selector(forget), keyEquivalent: "").target = self
        let minds = NSMenu()
        for (t, k) in [("Quick", "haiku"), ("Balanced", "sonnet"), ("Deep", "opus")] {
            let i = minds.addItem(withTitle: t, action: #selector(think(_:)), keyEquivalent: "")
            i.representedObject = k
            i.target = self
        }
        m.addItem(withTitle: "Answers", action: nil, keyEquivalent: "").submenu = minds
        m.addItem(.separator())
        m.addItem(withTitle: "Whistle Now", action: #selector(whistleNow), keyEquivalent: "").target = self
        let shows = NSMenu()
        shows.addItem(withTitle: "Show What's Next", action: #selector(tellMe), keyEquivalent: "").target = self
        shows.addItem(.separator())
        for (t, k) in [("Time and Date", "clock"), ("Calendar", "calendar"), ("Reminders", "reminders"), ("Battery Warnings", "battery")] {
            let i = shows.addItem(withTitle: t, action: #selector(toggleSource(_:)), keyEquivalent: "")
            i.representedObject = k
            i.target = self
        }
        m.addItem(withTitle: "On the Ledge", action: nil, keyEquivalent: "").submenu = shows
        if let held = view.held, !held.isEmpty {
            let hands = NSMenu()
            for t in held.things.reversed() {
                let i = hands.addItem(withTitle: held.name(t), action: #selector(showHeld(_:)), keyEquivalent: "")
                i.representedObject = t.id
                i.target = self
                i.toolTip = "Show in Finder"
            }
            hands.addItem(.separator())
            hands.addItem(withTitle: "Put Everything Down", action: #selector(putDown), keyEquivalent: "").target = self
            m.addItem(withTitle: "In His Hands", action: nil, keyEquivalent: "").submenu = hands
        }
        let moves = NSMenu()
        moves.addItem(withTitle: "Dance", action: #selector(danceNow), keyEquivalent: "").target = self
        for a in Move.offered {
            let i = moves.addItem(withTitle: a.rawValue, action: #selector(tryMove(_:)), keyEquivalent: "")
            i.representedObject = a.rawValue
            i.target = self
        }
        m.addItem(withTitle: "Try a Move", action: nil, keyEquivalent: "").submenu = moves
        let sizes = NSMenu()
        for (t, k) in [("Small", 0.75), ("Medium", 1.0), ("Large", 1.4)] {
            let i = sizes.addItem(withTitle: t, action: #selector(resize(_:)), keyEquivalent: "")
            i.representedObject = k
            i.target = self
        }
        m.addItem(withTitle: "Size", action: nil, keyEquivalent: "").submenu = sizes
        for (t, a) in [("Dance to Music", #selector(toggleDance)), ("Falling Leaves", #selector(toggleLeaves)), ("Watch My Cursor", #selector(toggleFollow)), ("Stay in Front of Windows", #selector(toggleTop)), ("Whistle When Idle", #selector(toggleWhistle)), ("Doze When Left Alone", #selector(toggleDoze)), ("Save Power on Battery", #selector(toggleThrift)), ("Open at Login", #selector(toggleLogin)), ("Return to Corner", #selector(corner))] {
            m.addItem(withTitle: t, action: a, keyEquivalent: "").target = self
        }
        m.addItem(.separator())
#if SHARED
        m.addItem(withTitle: "Remove API Key", action: #selector(removeKey), keyEquivalent: "").target = self
#endif
        m.addItem(withTitle: "Quit Orren", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(resize(_:)): i.state = (i.representedObject as? Double) == store.double(forKey: "scale") ? .on : .off
        case #selector(think(_:)): i.state = (i.representedObject as? String) == chat.model ? .on : .off
        case #selector(forget): return !chat.lines.isEmpty || chat.claude.sessionID != nil
#if SHARED
        case #selector(removeKey): return ClaudeClient.key != nil
#endif
        case #selector(toggleSource(_:)): i.state = store.bool(forKey: i.representedObject as? String ?? "") ? .on : .off
        case #selector(toggleDance): i.state = view.dances ? .on : .off
        case #selector(danceNow): return !view.dance.dancing
        case #selector(toggleLeaves): i.state = view.leaves ? .on : .off
        case #selector(toggleFollow): i.state = store.bool(forKey: "follow") ? .on : .off
        case #selector(toggleDoze): i.state = view.dozes ? .on : .off
        case #selector(toggleWhistle): i.state = view.whistles ? .on : .off
        case #selector(tryMove(_:)): return view.mood == .idle && view.move == nil
        case #selector(whistleNow): return view.mood == .idle && !view.whistling
        case #selector(toggleThrift): i.state = view.savesPower ? .on : .off
        case #selector(toggleLogin): i.state = SMAppService.mainApp.status == .enabled ? .on : .off
        case #selector(toggleTop): i.state = store.bool(forKey: "onTop") ? .on : .off
        default: break
        }
        return true
    }

    func mainMenu() {
        let bar = NSMenu()
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = menu()
        let edit = NSMenu(title: "Edit")
        for (t, a, k) in [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: t, action: a, keyEquivalent: k)
        }
        bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = bar
    }

    @objc func resize(_ i: NSMenuItem) {
        guard let k = i.representedObject as? Double else { return }
        let old = window.frame
        store.set(k, forKey: "scale")
        window.setFrame(NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height), display: true)
        savePosition()
        talk.follow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.view.refreshMask() }
    }
    @objc func toggleFollow() { store.set(!store.bool(forKey: "follow"), forKey: "follow"); view.followCursor = store.bool(forKey: "follow") }
    /// First tap shows what's next; more taps move along.
    func tapLedge() { if let l = view.ledge, l.current != nil { l.skip() } else { tellMe() } }
    @objc func tellMe() { view.company(); view.ledge?.browse(news.next()) }
    private var previewing: Bool { Date() < previewEnd }
    private var previewEnd = Date.distantPast
    /// A short dance to an imaginary song, so you can see it without music.
    @objc func danceNow() {
        view.dances = true
        previewEnd = Date() + 14
        let began = CACurrentMediaTime()
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self, self.previewing else { t.invalidate(); self?.view.dance.hear(.init(), now: 0); for _ in 0..<8 { self?.view.dance.hear(.init(), now: 0) }; self?.view.dances = self?.store.bool(forKey: "dances") ?? true; return }
            let now = CACurrentMediaTime(), beat = 60.0 / 104
            self.view.hear(.init(bpm: 104, sure: 1, loud: 0.15, bass: 0.4, last: began + ((now - began) / beat).rounded(.down) * beat))
        }
    }
    @objc func toggleDance() { view.dances.toggle(); store.set(view.dances, forKey: "dances"); ears.on = view.dances }
    @objc func toggleLeaves() { view.leaves.toggle(); store.set(view.leaves, forKey: "leaves") }
    @objc func toggleSource(_ i: NSMenuItem) {
        guard let k = i.representedObject as? String else { return }
        let on = !store.bool(forKey: k)
        if on, k == "calendar" || k == "reminders" {
            NSApp.activate(ignoringOtherApps: true)
            news.turnOn(k) { ok in
                if ok { return }
                let a = NSAlert()
                a.messageText = "Orren can't see your \(k)"
                a.informativeText = "Turn it on for Orren in System Settings, under Privacy & Security, then try again."
                a.runModal()
            }
            return
        }
        store.set(on, forKey: k)
        if k == "clock" { view.ledge?.showsTime = on }
        news.refresh()
    }
    @objc func showHeld(_ i: NSMenuItem) {
        if let id = i.representedObject as? String, let f = view.held?.files(id) { NSWorkspace.shared.activateFileViewerSelecting(f) }
    }
    @objc func putDown() {
        guard let stuck = view.held?.putDown(), !stuck.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Orren is still holding \(stuck.count == 1 ? stuck[0] : "\(stuck.count) things")"
        a.informativeText = "He couldn't put it on your desktop. Drag it off him to where you want it."
        a.runModal()
    }
    @objc func openChat() { talk.show() }
#if SHARED
    @objc func removeKey() { chat.removeKey() }
#endif
    @objc func forget() { chat.forget() }
    @objc func think(_ i: NSMenuItem) { if let k = i.representedObject as? String { chat.model = k } }
    @objc func toggleDoze() { view.dozes.toggle(); store.set(view.dozes, forKey: "dozes") }
    @objc func tryMove(_ i: NSMenuItem) { if let k = i.representedObject as? String, let m = Move(rawValue: k) { view.perform(m) } }
    @objc func whistleNow() { view.whistle() }
    @objc func toggleWhistle() { view.whistles.toggle(); store.set(view.whistles, forKey: "whistles") }
    @objc func toggleThrift() { view.savesPower.toggle(); store.set(view.savesPower, forKey: "thrift") }
    @objc func toggleLogin() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { NSAlert(error: error).runModal() }
    }
    @objc func toggleTop() { store.set(!store.bool(forKey: "onTop"), forKey: "onTop"); applyLevel(); window.orderFrontRegardless() }
    @objc func corner() { store.removeObject(forKey: "x"); store.removeObject(forKey: "y"); place() }

    func applicationWillTerminate(_ n: Notification) { ears.stop(); chat.stop(); chat.claude.stopSignIn() }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool {
        window.orderFrontRegardless()
        view.nodHello()
        talk.show()
        return false
    }

    // MARK: Test frames, rendered by the same code that draws him on screen

    func frames(_ dir: String) {
        window.setFrame(NSRect(x: 100, y: 100, width: 1101, height: 630), display: true)
        view.ledgeSide = { 1 }
        view.ledge?.hold = 3.4
        print("missing parts:", view.missing)
        view.testCursor = NSPoint(x: -5000, y: 0)
        // Two minutes of movement as numbers, to judge smoothness.
        var csv = "yaw,pitch,roll,eyes,lean,pony,shut,lx,ly,lz,rx,ry,rz\n"
        for _ in 0..<7200 { view.pose(dt: 1.0 / 60); csv += view.motionLine + "\n" }
        try? csv.write(toFile: dir + "/motion.csv", atomically: true, encoding: .utf8)
        for i in 0..<3640 {
            if i == 50 { for (y, t) in [("calendar", "Studio session in 15 min"), ("bell.fill", "Water the plants"), ("battery.25", "Battery at 20%")] { view.ledge?.post(Notice(id: t, symbol: y, text: t)) } }
            if i == 790 { view.perform(.wave, right: true) }
            if i == 1010 { view.perform(.sword) }
            if i == 1270 { view.perform(.leaf) }
            if i >= 2200, i % 30 == 0 {                        // three songs: slow, steady, heavy
                let song = (i - 2200) / 480, tempo = [72.0, 100, 128][min(2, song)], now = Double(i) / 60
                view.dance.hear(.init(bpm: tempo, sure: 0.9, loud: [0.03, 0.12, 0.32][min(2, song)], bass: [0.1, 0.35, 0.7][min(2, song)], last: (now * tempo / 60).rounded(.down) * 60 / tempo), now: now)
            }
            if i == 1780 { view.perform(.chin, right: false) }
            view.pose(dt: 1.0 / 60)
            guard i % 2 == 0, let d = view.snapshot().tiffRepresentation, let r = NSBitmapImageRep(data: d), let png = r.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "f%04d.png", i / 2)))
        }
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
