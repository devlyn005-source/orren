import AppKit
import simd
import SceneKit
import SwiftUI

/// Exercises chat, sign-in detection, voice and the window without an account or a microphone.
final class SelfTest {
    let app: AppDelegate
    var out = ""
    init(_ a: AppDelegate) { app = a }

    func check(_ name: String, _ ok: Bool, _ note: String = "") { print(ok ? "PASS" : "FAIL", name, note) }
    func wait(_ s: Double, until done: () -> Bool) { let end = Date() + s; while Date() < end, !done() { RunLoop.main.run(until: Date() + 0.02) } }

    func picture(_ name: String) {
        RunLoop.main.run(until: Date() + 0.35)
        guard let v = app.talk.panel.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    }

    func run(_ dir: String) {
        out = dir
        let chat = app.chat, savedSession = chat.claude.sessionID, savedLines = UserDefaults.standard.array(forKey: "lines")
        chat.lines = []
        chat.claude.sessionID = nil
        app.talk.panel.setFrameOrigin(NSPoint(x: 40, y: 200))

#if SHARED
        // Anthropic itself, with a made-up key it must refuse.
        chat.account = .signedOut
        picture("1-signin")
        chat.code = "not a key"
        chat.signIn()
        check("rejects a key with spaces", chat.account == .signedOut && chat.problem != nil, chat.problem ?? "")
        chat.code = "sk-ant-made-up-for-testing"
        chat.signIn()
        wait(20) { chat.account != .signingIn }
        check("Anthropic refuses a wrong key and it isn't kept", chat.account == .signedOut && ClaudeClient.key == nil, chat.problem ?? "")
        picture("2-code")
        ClaudeClient.testKey = "sk-ant-made-up-for-testing"
        chat.account = .ready
        chat.problem = nil
        chat.send("Hello")
        wait(20) { !chat.busy }
        check("a refused key returns to the key screen and keeps the text", chat.account == .signedOut && chat.draft == "Hello" && chat.lines.isEmpty, chat.problem ?? "")
        chat.draft = ""
        chat.problem = nil
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StandIn.self]
        ClaudeClient.testSession = URLSession(configuration: c)
#else
        // The real Claude, which is not signed in for this app.
        check("finds Claude", ClaudeClient.locate() != nil)
        chat.refresh()
        wait(10) { chat.account != .checking }
        let signedOut = chat.account == .signedOut
        check("reads sign-in state", chat.account == .signedOut || chat.account == .ready, "\(chat.account)")
        picture("1-signin")
        if signedOut {
            chat.account = .ready
            chat.send("Hello")
            wait(20) { !chat.busy }
            check("unsigned message returns to sign-in and keeps the text", chat.account == .signedOut && chat.draft == "Hello" && chat.lines.isEmpty)
        }
        chat.draft = ""
        chat.account = .signingIn
        picture("2-code")

        // From here a stand-in answers in Claude's format.
        ClaudeClient.testExecutable = URL(fileURLWithPath: dir + "/fake-claude")
#endif
        chat.account = .ready
        chat.send("Who are you?")
        var grew = Set<Int>()
        var sawThinking = false
        wait(10) { grew.insert(chat.lines.last?.text.count ?? 0); if app.view.mood == .thinking { sawThinking = true }; return !chat.busy }
        check("reply arrives", chat.lines.count == 2 && chat.lines[1].text == "Orren. I sit here. You talk, I listen.", chat.lines.last?.text ?? "")
        check("reply streams in pieces", grew.count > 3, "\(grew.count) sizes")
        check("lips move while the words appear", app.view.talking)
        wait(10) { app.view.mood == .idle }
        check("lips stop when he is done", !app.view.talking)
        check("thinks while waiting, then settles", sawThinking && app.view.mood == .idle)
        check("remembers the conversation", chat.claude.sessionID != nil)
        chat.send("And after that?")
        wait(10) { !chat.busy }
        check("continues the same conversation", chat.lines.last?.text.contains("resumed") == true, chat.lines.last?.text ?? "")
        picture("3-chat")
        chat.send("slow please")
        wait(1) { false }
        chat.stop()
        check("stop button works", !chat.busy)
        chat.send("break")
        wait(10) { !chat.busy }
        check("shows an error and keeps the text", chat.problem != nil && chat.draft == "break", chat.problem ?? "")
        picture("4-error")
        check("remembers the chat after a restart", Chat().lines.map(\.text) == chat.lines.map(\.text) && !chat.lines.isEmpty)
        chat.forget()
        check("new conversation clears memory", chat.lines.isEmpty && chat.claude.sessionID == nil)

        // The chat window must stay on screen and off his face wherever he sits.
        if let s = NSScreen.main?.visibleFrame {
            var bad: [String] = []
            for scale in [0.75, 1.0, 1.4] {
                let z = NSSize(width: 310 * scale, height: 420 * scale)
                for x in [s.minX - 20, s.midX - z.width / 2, s.maxX - z.width] { for y in [s.minY - 25, s.midY - z.height / 2, s.maxY - z.height] {
                    app.window.setFrame(NSRect(x: x, y: y, width: z.width, height: z.height), display: false)
                    app.talk.follow()
                    let c = app.talk.panel.frame
                    let face = NSRect(x: x + z.width * 0.27, y: y + z.height * 0.58, width: z.width * 0.42, height: z.height * 0.38)
                    if !s.contains(c) || c.intersects(face) { bad.append("\(scale) \(Int(x)),\(Int(y))") }
                } }
            }
            check("chat window stays on screen and clear of his face", bad.isEmpty, bad.joined(separator: "; "))
        }

        check("sounds are included", NSSound(named: "listen") != nil && NSSound(named: "done") != nil)

        // Mouth
        app.window.setFrame(NSRect(x: 200, y: 100, width: 465, height: 630), display: true)
        let v = app.view!
        v.testCursor = NSPoint(x: -5000, y: 0)
        func shot(_ n: String) { try? NSBitmapImageRep(data: v.snapshot().tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/\(n).png")) }
        v.mood = .listening
        for _ in 0..<150 { v.pose(dt: 1.0 / 60) }
        shot("5-listening")
        v.mood = .thinking
        for _ in 0..<150 { v.pose(dt: 1.0 / 60) }
        shot("6-thinking")
        v.mood = .talking
        v.talking = true
        for i in 0..<96 { if i % 18 == 0 { v.say(letters: 6) }; v.pose(dt: 1.0 / 60); if i % 6 == 0, i >= 48 { shot(String(format: "7-talk%02d", i)) } }
        v.talking = false
        for _ in 0..<30 { v.pose(dt: 1.0 / 60) }
        // Whistling, which must be silent, drop everything for a chat, and clear up after itself.
        v.mood = .idle
        func run(_ s: Double) { for _ in 0..<Int(s * 60) { v.pose(dt: 1.0 / 60) } }
        v.company()
        var began = false, most = 0
        for _ in 0..<(60 * 100) where !began { v.pose(dt: 1.0 / 60); began = v.whistling }
        check("starts whistling by himself", began)
        for _ in 0..<180 { v.pose(dt: 1.0 / 60); most = max(most, v.notes?.count ?? 0) }
        check("music notes float up", most >= 2, "\(most) at once")
        v.mood = .listening
        run(0.1)
        check("stops whistling when you talk to him", !v.whistling)
        run(4)
        check("notes clear away", v.notes?.count == 0)
        v.mood = .idle
        v.whistles = false
        v.company()
        var stray = false
        for _ in 0..<(60 * 120) { v.pose(dt: 1.0 / 60); if v.whistling { stray = true } }
        check("menu switch turns whistling off", !stray)
        v.whistles = true
        func tunes(_ seconds: Int) -> Int {
            var n = 0, was = v.whistling
            for _ in 0..<(60 * seconds) { v.pose(dt: 1.0 / 60); if v.whistling, !was { n += 1 }; was = v.whistling }
            return n
        }
        v.mood = .listening
        run(0.2)
        v.mood = .idle
        let first = tunes(200)
        check("whistles only once while idle", first == 1, "\(first) in 200 s")
        v.nodHello()
        let again = tunes(100)
        check("whistles once more after you click him", again == 1, "\(again) in 100 s")
        // Arm moves: each one lifts his hands and brings them exactly back.
        // Measure from rest: he may be in the middle of a fidget of his own.
        v.mood = .listening
        run(2.5)
        v.mood = .idle
        run(0.1)
        let home = (v.handPlace("L"), v.handPlace("R"))
        for m in [Move.shake, .hair, .stretch, .sword, .chin, .wave, .startle] {
            v.perform(m, right: true)
            var far: Float = 0
            for _ in 0..<Int((m.length + 1.6) * 60) { v.pose(dt: 1.0 / 60); far = max(far, simd_distance(v.handPlace("R"), home.1)) }
            let back = max(simd_distance(v.handPlace("L"), home.0), simd_distance(v.handPlace("R"), home.1))
            check("\(m.rawValue): moves and returns", v.move == nil && far > 0.3 && back < 0.06, String(format: "reach %.2f, off by %.3f", far, back))
        }
        v.perform(.stretch)
        run(1.8)
        v.mood = .listening
        run(1.2)
        check("puts his arms down when you talk to him", v.move == nil && simd_distance(v.handPlace("R"), home.1) < 0.12)
        v.mood = .idle
        var seen: [Move] = [], was: Move? = nil
        for _ in 0..<(60 * 420) { v.company(); v.pose(dt: 1.0 / 60); if let m = v.move, was == nil { seen.append(m) }; was = v.move }
        check("fidgets by himself and never repeats straight away", (5...16).contains(seen.count) && !zip(seen, seen.dropFirst()).contains { $0 == $1 }, "\(seen.count) in 7 min")
        // The ledge: messages one at a time, held back while you chat.
        let l = v.ledge!
        var clear = true
        v.mayTell = { clear }
        for n in ["one", "two", "three"] { l.post(Notice(id: n, symbol: "bell.fill", text: n)) }
        l.post(Notice(id: "two", symbol: "bell.fill", text: "two"))
        var order: [String] = []
        for _ in 0..<(60 * 24) { v.pose(dt: 1.0 / 60); if let c = l.current?.id, order.last != c { order.append(c) } }
        check("messages take turns, no repeats", order == ["one", "two", "three"], "\(order)")
        check("the board closes and the lantern stays bright", !l.isOut && l.unseen)
        l.browse([Notice(id: "a", symbol: "bell.fill", text: "a"), Notice(id: "b", symbol: "bell.fill", text: "b")])
        run(1.5)
        let firstUp = l.current?.id
        l.skip()
        run(0.2)
        check("a tap moves to the next message", firstUp == "a" && l.current?.id == "b" && !l.unseen)
        clear = false
        run(1.5)
        l.post(Notice(id: "later", symbol: "bell.fill", text: "later"))
        run(3)
        let held = !l.isOut
        clear = true
        run(1)
        check("messages wait while you chat", held && l.current?.id == "later")
        run(9)
        var told = Set<String>()
        let now = Date(), e = [News.Item(id: "m", title: "Meeting", at: now.addingTimeInterval(870), reminder: false), News.Item(id: "r", title: "Stretch", at: now.addingTimeInterval(870), reminder: true)]
        let a1 = News.due(e, now: now, told: &told).map(\.text), a2 = News.due(e, now: now.addingTimeInterval(20), told: &told), a3 = News.due(e, now: now.addingTimeInterval(865), told: &told).map(\.text)
        check("events warn ahead and at the time, reminders when due", (a1 == ["Meeting in 14 min"] || a1 == ["Meeting in 15 min"]) && a2.isEmpty && a3 == ["Meeting, now", "Stretch"], "\(a1) \(a3)")
        var w = Set<String>()
        check("battery warns once at 20 and once at 10", News.warn(30, charging: false, told: &w) == nil && News.warn(20, charging: false, told: &w) != nil && News.warn(19, charging: false, told: &w) == nil && News.warn(9, charging: false, told: &w) != nil && News.warn(9, charging: true, told: &w) == nil)
        check("medieval lettering is on this Mac", Ledge.font(20).fontName == "Luminari-Regular")
        testHeld(v, run, shot)
        // Hearing the beat: made-up drums at known tempos, then talking and hiss, which must not set him off.
        func listen(_ seconds: Double, _ make: (Double) -> Float) -> BeatFinder.Beat {
            let f = BeatFinder(rate: 48000)
            var t = 0.0
            while t < seconds { let chunk = (0..<512).map { make(t + Double($0) / 48000) }; t += 512.0 / 48000; chunk.withUnsafeBufferPointer { f.hear($0, until: t) } }
            return f.find()
        }
        var seed: UInt32 = 7
        func hiss() -> Double { seed = seed &* 1664525 &+ 1013904223; return Double(seed) / Double(UInt32.max) * 2 - 1 }
        for bpm in [74.0, 92, 104, 128, 150] {
            let gap = 60 / bpm
            let b = listen(9) { t in
                let k = (t - 0.11).truncatingRemainder(dividingBy: gap), n = Int((t - 0.11) / gap), h = (t - 0.11).truncatingRemainder(dividingBy: gap / 2)
                if t < 0.11 { return 0 }
                let kick = 0.5 * sin(2 * .pi * (50 * k + 6 * (1 - exp(-k * 30)))) * exp(-k * 9), snare = n % 2 == 1 ? 0.25 * hiss() * exp(-k * 18) : 0, hat = 0.06 * hiss() * exp(-h * 60)
                return Float(kick + snare + hat + 0.05 * sin(2 * .pi * 220 * t))
            }
            let ratio = [0.5, 1, 2].map { abs(b.bpm / (bpm * $0) - 1) }.min()!, late = (b.last - 0.11) / gap, miss = abs(late - late.rounded()) * gap
            check("hears \(Int(bpm)) beats a minute", ratio < 0.02 && b.sure > 0.2 && miss < 0.07, String(format: "%.1f, sure %.2f, off by %.0f ms", b.bpm, b.sure, miss * 1000))
        }
        var word = 0.0, wordEnd = 0.0, gapEnd = 0.0
        var worst = 0.0
        for _ in 0..<4 {
            word = 0; wordEnd = 0; gapEnd = 0
            let b = listen(8) { t in
                if t > gapEnd { word = t; wordEnd = t + 0.12 + 0.30 * abs(hiss()); gapEnd = wordEnd + 0.03 + 0.35 * abs(hiss()) }
                return t < wordEnd ? Float(0.2 * sin(.pi * (t - word) / (wordEnd - word)) * (sin(2 * .pi * 140 * t) + 0.4 * hiss())) : 0
            }
            worst = max(worst, b.sure)
        }
        check("ignores talking", worst < 0.20, String(format: "%.2f", worst))
        check("ignores silence and hiss", listen(8) { _ in 0 }.sure == 0 && listen(8) { _ in Float(0.05 * hiss()) }.sure < 0.20)
        // Dancing: starts, keeps to the beat, differs by song, stops with the music.
        func song(_ bpm: Double, _ loud: Double, _ bass: Double, _ secs: Int) -> Dance {
            v.dance = Dance()
            var worst = 0.0
            for i in 0..<(secs * 60) {
                let now = Double(i) / 60
                if i % 30 == 0 { v.dance.hear(.init(bpm: bpm, sure: 0.8, loud: loud, bass: bass, last: (now * bpm / 60).rounded(.down) * 60 / bpm), now: now) }
                v.pose(dt: 1.0 / 60)
                if secs > 6, i > 360 { let e = v.dance.beats - (now + 1.0 / 60) * bpm / 60; worst = max(worst, abs(e - e.rounded())) }
            }
            drift = worst
            return v.dance
        }
        var drift = 0.0
        v.mood = .idle
        let slow = song(68, 0.03, 0.1, 8), mid = song(100, 0.10, 0.35, 8), hard = song(128, 0.35, 0.7, 8)
        check("dances differently to different music", slow.style == .mellow && mid.style == .steady && hard.style == .heavy && hard.dancing, "\(slow.style) \(mid.style) \(hard.style)")
        check("stays on the beat", drift < 0.08, String(format: "%.3f of a beat", drift))
        app.window.setFrame(NSRect(x: 100, y: 100, width: 1101, height: 630), display: true)
        v.ledgeSide = { -1 }
        l.post(Notice(id: "left", symbol: "bell.fill", text: "Water the plants"))
        for d in Dance.Step.allCases { v.dance.show(d); run(2.37); shot("d-\(d)") }
        for _ in 0..<4 { v.dance.hear(.init(), now: 0) }
        run(4)
        check("stops when the music stops", !v.dance.dancing)
        // A soft song from a music app still gets him going; the same sound from anywhere else doesn't.
        func soft(_ app: Bool) -> Bool { v.dance = Dance(); for i in 0..<360 { if i % 30 == 0 { v.dance.hear(.init(bpm: 90, sure: 0.05, loud: 0.02, bass: 0.2, last: 0, music: app), now: Double(i) / 60) }; v.pose(dt: 1.0 / 60) }; return v.dance.dancing }
        let fromPlayer = soft(true), fromElsewhere = soft(false)
        check("dances to soft music from a music app only", fromPlayer && !fromElsewhere)
        v.dance = Dance()
        // Left alone, then disturbed.
        v.company()
        for _ in 0..<(60 * 330) { v.pose(dt: 1.0 / 60) }
        check("dozes off when left alone", v.drowse.value > 0.95 && !v.whistling)
        shot("8-asleep")
        v.company()
        for _ in 0..<150 { v.pose(dt: 1.0 / 60) }
        check("wakes when you come back", v.drowse.value < 0.05)
        shot("9-awake")
        UserDefaults.standard.set(savedLines, forKey: "lines")
        chat.claude.sessionID = savedSession
        NSApp.terminate(nil)
    }

    /// Files handed to him, held, and taken back, with a pretend mouse and a folder of their own.
    private func testHeld(_ v: CharacterView, _ run: (Double) -> Void, _ shot: (String) -> Void) {
        let fm = FileManager.default, base = URL(fileURLWithPath: out).appendingPathComponent("held-\(UUID().uuidString)"), box = base.appendingPathComponent("his"), key = "held-test"
        let real = v.held, folder = base.appendingPathComponent("Holiday Photos"), note = base.appendingPathComponent("Budget.txt"), old = UserDefaults.standard.object(forKey: key)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("Rent 100\nFood 50\n".utf8).write(to: note)
        let art = NSImage(size: NSSize(width: 320, height: 200), flipped: false) { r in NSGradient(starting: .systemTeal, ending: .systemOrange)!.draw(in: r, angle: 60); return true }
        let png = NSBitmapImageRep(data: art.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let brief = fm.temporaryDirectory.appendingPathComponent("Screenshot \(UUID().uuidString.prefix(4)).png")
        try? png.write(to: brief)
        UserDefaults.standard.removeObject(forKey: key)
        let root = v.scene!.rootNode, h = Held(root, folder: box, key: key)
        let hidden = real?.things.map(\.id) ?? []
        root.childNodes.filter { n in hidden.contains { n.name == "Held:" + $0 } }.forEach { $0.isHidden = true }
        v.held = h
        func hand(_ fill: (NSPasteboard) -> Void) -> Bool {
            let p = NSPasteboard.withUniqueName()
            p.clearContents()
            fill(p)
            let s = PretendDrag(p)
            let said = v.draggingEntered(s)
            let looked = v.offered
            run(0.4)
            let took = v.performDragOperation(s)
            v.draggingEnded(s)
            p.releaseGlobally()
            return took && looked && said == .copy && !v.offered
        }
        v.mood = .idle
        v.company()
        run(1)
        let lap = v.handPlace("L").y
        check("takes a folder", hand { $0.writeObjects([folder as NSURL]) } && h.things.count == 1)
        run(1.5)
        check("lifts his hands to hold it", v.handPlace("L").y - lap > 0.1, String(format: "%.2f higher", v.handPlace("L").y - lap))
        shot("h-1-folder")
        check("your file stays where it is", h.files(h.things[0].id)?.map { $0.resolvingSymlinksInPath().path } == [folder.resolvingSymlinksInPath().path] && fm.fileExists(atPath: folder.path))
        check("takes a screenshot and keeps his own copy", hand { $0.writeObjects([brief as NSURL]) } && h.things.count == 2 && h.isOurs(h.things[1].files[0]))
        try? fm.removeItem(at: brief)
        check("still has it after macOS clears the original", h.files(h.things[1].id) != nil)
        wait(3) { false }
        run(1.5)
        shot("h-2-screenshot")
        check("takes a copied picture", hand { $0.setData(png, forType: .png) } && h.things.count == 3)
        check("two files together stay together", hand { $0.writeObjects([note as NSURL, folder as NSURL]) } && h.things.last?.files.count == 2)
        check("turns away plain text", !hand { $0.setString("hello", forType: .string) } && h.things.count == 4)
        run(1.5)
        wait(1) { false }
        shot("h-3-several")
        v.perform(.wave, right: true)
        run(1.4)
        shot("h-4-wave")
        run(4)
        let again = Held(SCNNode(), folder: box, key: key)
        check("remembers after a restart", again.things.map { $0.files.map(\.lastPathComponent) } == h.things.map { $0.files.map(\.lastPathComponent) })
        let top = h.things.last!.id
        h.release(top)
        check("lets go when you take something", h.things.count == 3 && fm.fileExists(atPath: note.path) && fm.fileExists(atPath: folder.path))
        try? fm.moveItem(at: folder, to: base.appendingPathComponent("Moved"))
        check("finds a folder you moved, after a restart", Held(SCNNode(), folder: box, key: key).things.first?.files.first?.lastPathComponent == "Moved")
        for t in h.things { h.release(t.id) }
        run(2)
        check("hands go back to his lap", h.isEmpty && abs(v.handPlace("L").y - lap) < 0.05)
        check("never writes over a file", Held.free("Budget.txt", in: base).lastPathComponent == "Budget 2.txt")
        v.held = real
        if let old { UserDefaults.standard.set(old, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }
}

/// Just enough of a drag for the self test.
final class PretendDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ p: NSPasteboard) { draggingPasteboard = p }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to p: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

#if SHARED
/// Answers in the format of Anthropic's streaming API, without the internet.
final class StandIn: URLProtocol {
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped = true }
    override func startLoading() {
        var d = request.httpBody ?? Data()
        if let s = request.httpBodyStream {
            s.open()
            var b = [UInt8](repeating: 0, count: 4096)
            while true { let n = s.read(&b, maxLength: b.count); if n <= 0 { break }; d.append(contentsOf: b[0..<n]) }
        }
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        let m = j?["messages"] as? [[String: String]] ?? [], last = m.last?["content"] ?? ""
        let bad = last == "break"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: bad ? 429 : 200, httpVersion: "HTTP/1.1", headerFields: ["content-type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        if bad { client?.urlProtocol(self, didLoad: Data(#"{"type":"error","error":{"type":"rate_limit_error","message":"limit"}}"#.utf8)); client?.urlProtocolDidFinishLoading(self); return }
        let words = (m.count > 1 ? "Still here. (resumed)" : "Orren. I sit here. You talk, I listen.").split(separator: " ", omittingEmptySubsequences: false)
        let gap = last.hasPrefix("slow") ? 0.8 : 0.06
        for (i, w) in words.enumerated() {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3 + gap * Double(i)) { [self] in
                if stopped { return }
                let e = ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": (i == 0 ? "" : " ") + w]] as [String: Any]
                client?.urlProtocol(self, didLoad: Data("event: content_block_delta\ndata: ".utf8) + (try! JSONSerialization.data(withJSONObject: e)) + Data("\n\n".utf8))
                if i == words.count - 1 { client?.urlProtocol(self, didLoad: Data("event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n".utf8)); client?.urlProtocolDidFinishLoading(self) }
            }
        }
    }
}
#endif
