import AppKit
import IOKit.ps
import SceneKit

enum Mood { case idle, listening, thinking, talking }

/// Draws Orren and animates his parts by name. Part axes are Blender's: x right, y back, z up.
final class CharacterView: SCNView {
    var followCursor = true
    var onMoved: (() -> Void)?
    var onDrag: (() -> Void)?
    var onClick: (() -> Void)?
    var onLedge: (() -> Void)?
    var mayTell: () -> Bool = { true }          // messages wait while you are chatting
    var ledgeSide: () -> Double = { 1 }         // whichever side of him has room
    private(set) var ledge: Ledge?
    // Things he is holding for you
    var held: Held?
    private(set) var offered = false            // something is being held out to him
    private var pulling: String?, pulled: String?, dragsSeen = NSPasteboard(name: .drag).changeCount
    private var glanced = -9.0, nextGreeting: Double?
    // Music
    var dance = Dance()
    var dances = true
    private var groove = Dance.Move()
    func hear(_ b: BeatFinder.Beat) { if dances { dance.hear(b, now: CACurrentMediaTime()) } }
    // Legs
    private var kickL = Spring(), kickR = Spring(), trail = Spring()
    private var swingStart = -1.0, swingFor = 0.0, nextSwing = Double.random(in: 6...14), swinging = Spring()
    private var lastOrigin: NSPoint?, windowSpeed = 0.0
    // A leaf now and then
    var leaves = true
    private var leafNode: SCNNode?, leafSpot: SCNVector3?, lastLeaf = -900.0, leafFrom = V3(), leafOff = V3()
    var mood = Mood.idle { didSet { if mood != oldValue { moodSince = clock; settleAnew() } } }
    var talking = false { didSet { if !talking { voiced = 0 } } }
    var savesPower = true
    var dozes = true
    private(set) var drowse = Spring()
    private var lastCompany = 0.0, onBattery = false, powerChecked = -100.0
    private var moodSince = 0.0, voiced = 0.0, jaw = Spring()
    var menuProvider: (() -> NSMenu)?

    private var parts: [String: (node: SCNNode, rest: simd_quatf, scale: SCNVector3, home: SIMD3<Float>)] = [:]
    private var clock = 0.0
    // Whistling: a made-up phrase of (start, length, height), acted out in silence.
    var whistles = true { didSet { if !whistles { stopWhistling() } } }
    private(set) var phrase: [(at: Double, long: Double, height: Double)] = []
    private var phraseStart = 0.0, nextNote = 0, nextWhistle = Double.random(in: 14...26), lastPuff = -9.0
    private var lips = Spring(), sway = Spring()
    private(set) var notes: Notes?
    private var whistled = false                    // one tune each time he settles, not over and over
    var whistling: Bool { !phrase.isEmpty }
    private func settleAnew() { whistled = false; nextWhistle = clock + Double.random(in: 14...26) }
    private var nextBlink = 1.6, blinkStart = -1.0, blinkLength = 1.0
    // Every moving part is a spring: value and velocity.
    struct Spring {
        var value = 0.0, velocity = 0.0
        mutating func step(to goal: Double, rate: Double, damping: Double = 1, dt: Double) {
            velocity += ((goal - value) * rate * rate - 2 * damping * rate * velocity) * dt
            value += velocity * dt
        }
    }
    private var yaw = Spring(), pitch = Spring(), roll = Spring(), eyes = Spring(), brow = Spring()
    private var torsoYaw = Spring(), torsoLean = Spring(), torsoTip = Spring()
    private var ponySide = Spring(), ponyBack = Spring(), scarfSide = Spring(), scarfLift = Spring()
    private var aim = SIMD3<Double>()                       // eased target, so moves start gently as well as stop gently
    private var idle = SIMD3<Double>(), pace = 3.0, nextIdle = 2.0, lastHabit = 0
    private var dart = 0.0, nextDart = 1.0
    private var lean = SIMD2<Double>(), nextLean = 6.0
    private var breathClock = 0.0, breathDepth = 1.0, breathLength = 4.0
    private var tapStart = -1.0, taps = 0, nextTap = Double.random(in: 14...30)
    private var lastCursor = NSPoint.zero, cursorMoved = -10.0
    private var nod = -1.0
    private var lastTick = 0.0, owed = 0.0, maskAge = 0.0
    private var timer: Timer?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false
    private var mask: NSBitmapImageRep?
    private(set) var missing: [String] = []
    /// Fixed cursor for test frames.
    var testCursor: NSPoint?

    static let animated = ["Body", "Head", "Pony", "BrowL", "BrowR", "LidL", "LidR", "ScarfTail", "Smile", "MouthOpen", "IrisL", "IrisR", "FootL", "FootR", "CalfL", "CalfR", "Flame", "Drawer", "ArmL", "ArmR", "ForeL", "ForeR", "HandL", "HandR", "GuardL", "GuardR"]
        + ["L", "R"].flatMap { s in (1...5).map { "Shut\(s)\($0)" } }

    // MARK: Look

    /// Turns smooth light into two painted tones, tinted like the design sheet.
    private static func toon(_ c0: String, _ c1: String, _ c2: String) -> String {
        """
        float3 base = max(_surface.diffuse.rgb, float3(0.0005));
        float l = dot(_output.color.rgb / base, float3(0.3333));
        float3 t = mix(float3(\(c0)), float3(\(c1)), smoothstep(0.30, 0.36, l));
        t = mix(t, float3(\(c2)), saturate((l - 0.36) / 0.16));
        t = mix(t, float3(1.0), smoothstep(0.52, 0.58, l));
        t = mix(t, float3(1.06, 1.04, 1.0), saturate((l - 0.58) / 0.16));
        _output.color.rgb = base * t;
        """
    }

    private static func style(_ m: SCNMaterial) {
        let name = m.name ?? ""
        for p in [m.emission, m.specular, m.reflective, m.metalness, m.roughness, m.normal, m.ambientOcclusion] { p.contents = nil }
        m.emission.contents = NSColor.black
        m.specular.contents = NSColor.black
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.transparency = 1
        m.isDoubleSided = false
        if name.hasPrefix("Ink") {
            m.lightingModel = .constant
            m.cullMode = .back
            return
        }
        m.isDoubleSided = true
        if ["Shine", "Core", "Dark", "Iris", "Mouth"].contains(where: name.hasPrefix) {
            m.lightingModel = .constant
            return
        }
        m.lightingModel = .lambert
        m.locksAmbientWithDiffuse = true
        let ramp = name.hasPrefix("Skin") ? toon("0.80,0.60,0.57", "0.88,0.73,0.69", "0.90,0.76,0.72")
            : name.hasPrefix("Hair") ? toon("0.42,0.42,0.44", "0.66,0.66,0.68", "0.72,0.72,0.74")
            : toon("0.36,0.33,0.46", "0.62,0.59,0.68", "0.68,0.65,0.72")
        m.shaderModifiers = [.fragment: ramp]
    }

    func load(_ url: URL) throws {
        let s = try SCNScene(url: url)
        scene = s
        backgroundColor = .clear
        s.background.contents = NSColor.clear
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = 60
        autoenablesDefaultLighting = false

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera!.fieldOfView = 26.5
        cam.camera!.projectionDirection = .vertical
        cam.camera!.zNear = 5
        cam.camera!.zFar = 16
        cam.position = SCNVector3(1.3, 1.95, 9.4)
        cam.look(at: SCNVector3(0.08, 0.84, 0))
        s.rootNode.addChildNode(cam)
        pointOfView = cam

        func sun(_ intensity: CGFloat, _ from: SCNVector3, shadow: Bool) {
            let n = SCNNode()
            let l = SCNLight()
            l.type = .directional
            l.intensity = intensity
            if shadow {
                l.castsShadow = true
                l.shadowMode = .forward
                l.shadowColor = NSColor.black
                l.shadowRadius = 1.5
                l.shadowSampleCount = 8
                l.shadowMapSize = CGSize(width: 2048, height: 2048)
                l.automaticallyAdjustsShadowProjection = false
                l.orthographicScale = 2.4
                l.zNear = 1
                l.zFar = 20
                l.shadowBias = 4
            }
            n.light = l
            n.position = from
            n.look(at: SCNVector3(0, 0.9, 0))
            s.rootNode.addChildNode(n)
        }
        sun(830, SCNVector3(-4, 6.7, 6), shadow: true)
        sun(220, SCNVector3(5, 3.7, -4), shadow: false)
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light!.type = .ambient
        amb.light!.intensity = 220
        s.rootNode.addChildNode(amb)

        s.rootNode.enumerateHierarchy { n, _ in
            n.geometry?.materials.forEach(Self.style)
        }
        for name in Self.animated {
            if let n = s.rootNode.childNode(withName: name, recursively: true) {
                parts[name] = (n, n.simdOrientation, n.scale, n.simdPosition)
            } else { missing.append(name) }
        }
        notes = Notes(s.rootNode)
        ledge = Ledge(s.rootNode)
        held = Held(s.rootNode)
        registerForDraggedTypes(Held.types)
        pose(dt: 0)
    }

    // MARK: Life

    func startAnimating() {
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refreshMask() }
    }

    /// Is anything moving quickly enough to need every frame?
    private var lively: Bool {
        blinkStart >= 0 || talking || whistling || move != nil || dance.dancing || ledge?.moving == true || held?.moving == true || offered || swinging.value > 0.05 || abs(trail.velocity) > 0.05 || armL.busy || armR.busy || (notes?.count ?? 0) > 0 || nod >= 0 || tapStart >= 0 || dragStart != nil
            || abs(yaw.velocity) > 0.05 || abs(pitch.velocity) > 0.04 || abs(roll.velocity) > 0.04
    }

    private func tick() {
        let now = CACurrentMediaTime()
        owed += min(now - lastTick, 0.1)
        lastTick = now
        guard let w = window, w.isVisible, w.occlusionState.contains(.visible) else { owed = 0; return }
        // Full rate while he moves, half rate while he only breathes.
        if clock - powerChecked > 20 {
            powerChecked = clock
            onBattery = ProcessInfo.processInfo.isLowPowerModeEnabled
                || (IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())?.takeUnretainedValue() as String?) == kIOPMBatteryPowerKey
        }
        let thrifty = savesPower && onBattery
        if owed < (lively ? (thrifty ? 0.030 : 0) : (thrifty ? 0.064 : 0.030)) { return }
        let steps = max(1, Int((owed / 0.02).rounded(.up)))
        for _ in 0..<steps { pose(dt: owed / Double(steps)) }
        owed = 0
        // Clicks on the empty space around him go to whatever is behind.
        if dragStart == nil, NSEvent.pressedMouseButtons == 0 {
            let m = NSEvent.mouseLocation
            if w.frame.contains(m), clock - maskAge > 1.5 { refreshMask() }
            w.ignoresMouseEvents = !touches(m)
            dragsSeen = NSPasteboard(name: .drag).changeCount
        } else if dragStart == nil, NSPasteboard(name: .drag).changeCount != dragsSeen {
            // You are carrying something from another app, so he is easier to reach than for a click.
            w.ignoresMouseEvents = !near(NSEvent.mouseLocation)
        }
    }

    private func near(_ m: NSPoint) -> Bool { ((window as? DesktopWindow)?.figure ?? window?.frame ?? .zero).insetBy(dx: 30, dy: 20).contains(m) || touches(m) }

    func refreshMask() {
        maskAge = clock
        guard let t = snapshot().tiffRepresentation else { return }
        mask = NSBitmapImageRep(data: t)
    }

    func touches(_ screen: NSPoint) -> Bool {
        guard let w = window, w.frame.contains(screen), let mask else { return false }
        let x = (screen.x - w.frame.minX) / w.frame.width, y = 1 - (screen.y - w.frame.minY) / w.frame.height
        let c = mask.colorAt(x: min(Int(x * Double(mask.pixelsWide)), mask.pixelsWide - 1),
                             y: min(max(Int(y * Double(mask.pixelsHigh)), 0), mask.pixelsHigh - 1))
        return (c?.alphaComponent ?? 0) > 0.1
    }

    private func turn(_ name: String, x: Double = 0, y: Double = 0, z: Double = 0) {
        guard let p = parts[name] else { return }
        p.node.simdOrientation = p.rest * simd_quatf(angle: Float(z), axis: [0, 0, 1])
            * simd_quatf(angle: Float(y), axis: [0, 1, 0]) * simd_quatf(angle: Float(x), axis: [1, 0, 0])
    }

    // Arms
    private var armL = Arm(), armR = Arm()
    private(set) var move: Move?
    private var moveStart = 0.0, moveRight = true, lastMove: Move?, nextMove = Double.random(in: 18...35)
    private var yawn = Spring()

    /// He finishes one thing before starting another, and never repeats himself straight away.
    func perform(_ m: Move, right: Bool? = nil) {
        company()
        stopWhistling()
        move = m
        moveStart = clock
        moveRight = m == .hair || m == .sword ? true : right ?? Bool.random()
        if m == .leaf { dropLeaf() } else { leafNode?.removeFromParentNode(); leafNode = nil }
        lastMove = m
    }

    private func chooseMove(_ t: Double, sleepy: Double) {
        guard move == nil, t > nextMove else { return }
        guard mood == .idle, sleepy < 0.05, !whistling, !dance.dancing, nod < 0, dragStart == nil else { nextMove = t + 6; return }
        let late = { $0 >= 22 || $0 < 6 }(Calendar.current.component(.hour, from: Date()))
        var bag: [Move] = [.shake, .shake, .hair, .hair, .neck, .neck, .chin, .chin, .sword, .stretch] + (late ? [.stretch, .stretch] : [])
        if held?.isEmpty == false { bag = [.hair, .neck, .neck, .sword] }      // one hand always stays on what he is holding
        if leaves, t - lastLeaf > 600 { bag += [.leaf, .leaf] }
        bag.removeAll { $0 == lastMove }
        let c = lastCompany
        perform(bag.randomElement()!)
        lastCompany = c                     // his own fidgeting doesn't keep him awake
    }

    /// Returns what the rest of him does along with his arms: head turn, lean back, and how shut his eyes are.
    private func armStep(_ t: Double, dt: Double) -> (head: V3, tip: Double, shut: Double) {
        let still = offered ? Held.reach : held?.isEmpty == false ? Held.grip : Arm.Pose()
        var l = still, r = still, shake = V3(), flap = V3(), head = V3(), tip = 0.0, shut = 0.0, gape = 0.0
        func bump(_ k: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
            func s(_ x: Double) -> Double { let c = max(0, min(1, x)); return c * c * (3 - 2 * c) }
            return s((k - a) / (b - a)) * (1 - s((k - c) / (d - c)))
        }
        if let m = move {
            let k = t - moveStart
            if k > m.length || mood != .idle || dragStart != nil { move = nil; nextMove = t + Double.random(in: 25...60) } else {
                let p = m.pose(k), side = moveRight ? -1.0 : 1.0
                switch m {
                case .shake:
                    if moveRight { r = p } else { l = p }
                    let e = bump(k, 0.5, 0.75, 1.5, 2.1)
                    shake = V3(0.045 * sin(k * 30), 0.015 * sin(k * 30 + 1), 0.062 * sin(k * 30 + 0.6)) * e
                    flap = V3(0.55 * sin(k * 30 - 0.9), 0, 0.28 * sin(k * 30 - 0.4)) * e
                    head = V3(0.26 * side, 0.11, 0.05 * side) * bump(k, 0.1, 0.6, 2.2, 2.9)
                case .hair:
                    r = p
                    head = V3(-0.10, 0.20, -0.09) * bump(k, 0.4, 1.0, 1.3, 1.9) + V3(0.16, -0.06, 0.07) * bump(k, 1.35, 1.85, 2.3, 3.2)
                    shut = 0.7 * bump(k, 0.85, 1.1, 1.5, 1.8)
                case .stretch:
                    l = p
                    r = p
                    let hold = bump(k, 0.9, 2.1, 3.3, 4.0)
                    head = V3(0.05, -0.17, 0.05) * hold
                    tip = -0.055 * hold
                    shut = bump(k, 1.2, 1.9, 3.3, 3.9)
                    gape = bump(k, 1.3, 2.0, 3.0, 3.6)
                    shake = V3(0, 0, 0.005 * sin(k * 41)) * bump(k, 2.2, 2.5, 3.0, 3.3)
                case .sword:
                    r = p
                    head = V3(-0.34, 0.02, -0.05) * bump(k, 0.5, 1.2, 2.3, 3.1)
                    shake = V3(0, 0.02 * sin(k * 9), 0.02 * sin(k * 9)) * bump(k, 1.55, 1.7, 2.2, 2.35)      // a tug, to be sure
                case .chin:
                    if moveRight { r = p } else { l = p }
                    let on = bump(k, 0.8, 1.7, 7.7, 8.5)
                    head = V3(0.10 * side + 0.10 * sin(k * 0.55), 0.10, 0.10 * side) * on
                    tip = 0.03 * on
                    shut = 0.3 * bump(k, 3.2, 3.8, 5.6, 6.2)
                case .neck:
                    head = V3(0.05, 0.05, 0.27) * bump(k, 0.2, 0.9, 1.4, 1.9) + V3(-0.05, 0.05, -0.27) * bump(k, 1.7, 2.4, 2.9, 3.6)
                    shut = bump(k, 0.4, 0.8, 2.9, 3.3)
                case .wave:
                    if moveRight { r = p } else { l = p }
                    let e = bump(k, 0.8, 1.05, 1.9, 2.3)
                    shake = V3(0.10 * sin(k * 11), 0, 0) * e
                    flap = V3(0, 0.28 * sin(k * 11 - 0.7), 0) * e
                    head = V3(0.14, 0.02, 0.07 * side) * bump(k, 0.2, 0.7, 2.4, 3.1)
                case .startle:
                    l = p
                    r = p
                    head = V3(0.14, -0.10, 0) * bump(k, 0, 0.12, 0.7, 1.3)
                    tip = -0.03 * bump(k, 0, 0.12, 0.6, 1.2)
                case .leaf:
                    // Feels it land, looks up, then shakes it off.
                    head = V3(0, -0.15, 0.05) * bump(k, 3.1, 3.7, 5.0, 5.3) + V3(0.30 * sin((k - 5.3) * 15), 0.10, 0) * bump(k, 5.2, 5.4, 6.0, 6.4)
                    shut = bump(k, 5.2, 5.4, 6.0, 6.3)
                    stepLeaf(k)
                }
            }
        }
        if dragged, dragStart != nil {                                  // holds on while you carry him
            l = .init(wrist: [0.68, -0.40, 0.14], elbow: [0.90, -0.02, 0.62], hand: [-0.35, 0, 0])
            r = l
        }
        yawn.step(to: gape, rate: 11, dt: dt)
        armL.step(to: l, rate: 15, dt: dt)
        armR.step(to: r, rate: 15, dt: dt)
        for (arm, s, right) in [(armL, "L", false), (armR, "R", true)] {
            let mine = move == .stretch || (move != nil && right == moveRight)
            let q = arm.turns(right: right, shake: (mine ? shake : V3()) + (right ? groove.right : groove.left), flap: mine ? flap : V3())
            for (name, turn) in zip(["Arm", "Fore", "Hand", "Guard"], q) {
                guard let p = parts[name + s] else { continue }
                p.node.simdOrientation = p.rest * simd_quatf(ix: Float(turn.imag.x), iy: Float(turn.imag.y), iz: Float(turn.imag.z), r: Float(turn.real))
            }
        }
        return (head, tip, shut)
    }

    private static let leafArt = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { _ in
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 18, y: 22))
        p.curve(to: NSPoint(x: 108, y: 108), controlPoint1: NSPoint(x: 14, y: 78), controlPoint2: NSPoint(x: 62, y: 110))
        p.curve(to: NSPoint(x: 18, y: 22), controlPoint1: NSPoint(x: 112, y: 58), controlPoint2: NSPoint(x: 76, y: 16))
        NSColor(srgbRed: 0.75, green: 0.36, blue: 0.13, alpha: 1).setFill()
        p.fill()
        let v = NSBezierPath()
        v.move(to: NSPoint(x: 8, y: 12)); v.line(to: NSPoint(x: 96, y: 96))
        for (a, b, c, d) in [(42.0, 45.0, 40.0, 72.0), (42, 45, 70, 42), (62, 65, 62, 92), (62, 65, 92, 62)] { v.move(to: NSPoint(x: a, y: b)); v.line(to: NSPoint(x: c, y: d)) }
        NSColor(srgbRed: 0.25, green: 0.10, blue: 0.06, alpha: 1).setStroke()
        v.lineWidth = 4; v.stroke()
        p.lineWidth = 6; p.stroke()
        return true
    }

    private func dropLeaf() {
        leafNode?.removeFromParentNode()
        guard let head = parts["Head"]?.node, let root = scene?.rootNode else { return }
        lastLeaf = clock
        let g = SCNPlane(width: 0.27, height: 0.27)
        g.firstMaterial!.lightingModel = .constant
        g.firstMaterial!.isDoubleSided = true
        g.firstMaterial!.diffuse.contents = Self.leafArt
        let n = SCNNode(geometry: g)
        n.castsShadow = false
        n.renderingOrder = 30
        root.addChildNode(n)
        leafNode = n
        // Rests where a line straight down first meets his hair.
        let hits = root.hitTestWithSegment(from: SCNVector3(0.10, 4, 0.28), to: SCNVector3(0.10, 1.5, 0.28), options: [SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue])
        let top = hits.first?.worldCoordinates ?? SCNVector3(0.1, 2.65, 0.28)
        leafSpot = head.convertPosition(SCNVector3(top.x, top.y + 0.05, top.z + 0.04), from: nil)
        leafFrom = V3(-0.7, 3.5, 0.5)
    }

    private func stepLeaf(_ k: Double) {
        guard let n = leafNode, let spot = leafSpot, let head = parts["Head"]?.node else { return }
        let w = head.convertPosition(spot, to: nil), rest = V3(Double(w.x), Double(w.y), Double(w.z))
        var p = rest, spin = 0.5, tilt = -0.9
        if k < 3 {
            let f = k / 3, sway = (1 - f) * 0.34 * sin(k * 3.4)
            p = leafFrom + (rest - leafFrom) * f + V3(sway, 0, 0)
            p.y = leafFrom.y + (rest.y - leafFrom.y) * (f * 0.8 + f * f * 0.2)
            spin = 0.5 + 1.1 * (1 - f) * cos(k * 3.4)
            tilt = -0.9 + 0.7 * (1 - f)
        } else if k > 5.55 {
            let f = k - 5.55
            if leafOff == V3() { leafOff = rest }
            p = leafOff + V3(0.75 * f, 0.35 * f - 0.62 * f * f, 0.45 * f) + V3(0.10 * sin(f * 5), 0, 0)
            spin = 0.5 + f * 2.2
            n.opacity = CGFloat(max(0, min(1, (2.3 - f) / 0.6)))
            if f > 2.3 { n.removeFromParentNode(); leafNode = nil; leafOff = V3() }
        }
        n.simdPosition = SIMD3<Float>(p)
        n.simdOrientation = simd_quatf(angle: Float(tilt), axis: [1, 0, 0]) * simd_quatf(angle: Float(spin), axis: [0, 0, 1])
    }

    /// Hanging legs: a lazy swing now and then, and they trail behind when he is carried.
    private func legStep(_ t: Double, dt: Double, sleepy: Double, toe: Double) {
        if swingStart < 0, t > nextSwing { swingStart = t; swingFor = .random(in: 5...10) }
        if swingStart >= 0, t - swingStart > swingFor { swingStart = -1; nextSwing = t + .random(in: 12...35) }
        swinging.step(to: swingStart >= 0 && sleepy < 0.2 ? 1 : 0, rate: 2.2, dt: dt)
        if let o = window?.frame.origin {
            if dt > 0, let l = lastOrigin { windowSpeed += (max(-1800, min(1800, (o.x - l.x) / dt)) - windowSpeed) * min(1, dt * 9) }
            lastOrigin = o
        }
        trail.step(to: max(-0.42, min(0.42, windowSpeed * 0.0007)), rate: 7.5, damping: 0.22, dt: dt)
        // The beam is right behind his calves, so they only swing forward.
        let a = swinging.value * 0.40 * (dance.dancing ? 0 : 1)
        kickL.step(to: -a * (0.5 - 0.5 * cos(t * 3.0)) - 0.02 + groove.kickL, rate: 14, damping: 0.8, dt: dt)
        kickR.step(to: -a * (0.5 + 0.5 * cos(t * 3.0)) - 0.02 + groove.kickR, rate: 14, damping: 0.8, dt: dt)
        turn("CalfL", x: min(0.03, kickL.value), y: trail.value)
        turn("CalfR", x: min(0.03, kickR.value), y: trail.value * 0.94)
        turn("FootL", x: -groove.toe + kickL.velocity * 0.06)
        turn("FootR", x: -toe * 1.5 - groove.toe + kickR.velocity * 0.06)
    }

    /// Where a hand is on screen right now, for checking the pose.
    func handPlace(_ s: String) -> SIMD3<Float> { parts["Hand" + s]!.node.simdWorldPosition }

    private func stretch(_ name: String, x: Double = 1, y: Double = 1, z: Double = 1) {
        guard let p = parts[name] else { return }
        p.node.scale = SCNVector3(p.scale.x * CGFloat(x), p.scale.y * CGFloat(y), p.scale.z * CGFloat(z))
    }

    /// How shut his eyes are, 0 open to 5 closed: quick to close, slower to open.
    private func lids(_ t: Double) -> Int {
        if t >= nextBlink, blinkStart < 0 {
            blinkStart = t
            blinkLength = Double.random(in: 0...1) < 0.15 ? 1.7 : Double.random(in: 0.9...1.15)   // now and then a slow one
        }
        guard blinkStart >= 0 else { return 0 }
        let k = (t - blinkStart) / blinkLength
        let close = 0.085, hold = 0.045, open = 0.19
        if k < close + hold + open {
            let shut = k < close ? k / close : k < close + hold ? 1 : 1 - (k - close - hold) / open
            let eased = shut * shut * (3 - 2 * shut)
            return Int((eased * 5).rounded())
        }
        blinkStart = -1
        nextBlink = t + (Double.random(in: 0...1) < 0.12 ? 0.14 : Double.random(in: 2.6...6.5))
        return 0
    }

    /// Someone is here: wake up if he was dozing.
    func company() {
        if drowse.value > 0.35 { settleAnew(); nextBlink = clock + 0.35; idle = [0.14, -0.02, 0]; pace = 3; nextIdle = clock + 2.5 }
        lastCompany = clock
    }

    func nodHello() { if drowse.value > 0.5 { perform(.startle) }; company(); settleAnew(); nod = clock; nextBlink = clock + 0.16 }

    /// Casual things to do with his head: yaw, pitch (down is positive), roll, how long to hold, how briskly to move.
    private static let habits: [(SIMD3<Double>, ClosedRange<Double>, Double)] = [
        ([0, 0.01, 0], 2.5...5.5, 2.7),            // straight ahead
        ([-0.42, 0.02, 0.03], 2.2...5, 2.9),       // off to one side
        ([0.42, 0.03, -0.03], 2.2...5, 2.9),       // and the other
        ([0.18, -0.17, -0.05], 2.5...5, 2.3),      // up at the sky
        ([-0.10, 0.22, 0.02], 2.2...4.5, 2.4),     // down at his hands
        ([0.08, 0.03, 0.12], 2...4, 2.5),          // tilt
        ([-0.12, 0.02, -0.12], 2...4, 2.5),        // tilt the other way
        ([-0.26, -0.08, -0.04], 2.2...4.5, 2.5),   // off into the distance
        ([0.32, 0.12, 0.04], 0.9...1.6, 3.8)       // quick check
    ]

    private func wander(_ t: Double) {
        guard t > nextIdle else { return }
        if Double.random(in: 0...1) < 0.4 {        // often he only resettles where he is already looking
            idle += SIMD3(.random(in: -0.09...0.09), .random(in: -0.04...0.04), .random(in: -0.035...0.035))
            idle = simd_clamp(idle, [-0.5, -0.2, -0.15], [0.5, 0.25, 0.15])
            pace = 2.3
            nextIdle = t + Double.random(in: 1.6...3.6)
            return
        }
        var i = Int.random(in: 0..<Self.habits.count)
        if i == lastHabit { i = (i + 1) % Self.habits.count }
        lastHabit = i
        let h = Self.habits[i]
        let goal = h.0 * Double.random(in: 0.75...1.1) + SIMD3(.random(in: -0.05...0.05), .random(in: -0.02...0.02), .random(in: -0.015...0.015))
        if abs(goal.x - idle.x) > 0.35, blinkStart < 0, Double.random(in: 0...1) < 0.6 { nextBlink = t + 0.06 }   // people blink on big turns
        idle = goal
        pace = h.2
        nextIdle = t + Double.random(in: h.1) + 0.9
    }

    func whistle() {
        company()
        var at = 0.35, height = 0.5
        phrase = []
        for line in 0..<Int.random(in: 2...3) {
            if line > 0 { at += 0.55 }                                  // takes a breath
            for _ in 0..<Int.random(in: 4...6) {
                let long = [0.28, 0.28, 0.56, 0.56, 0.84].randomElement()!
                height = max(0, min(1, height + .random(in: -0.4...0.4)))
                phrase.append((at, long - 0.07, height))
                at += long
            }
            phrase[phrase.count - 1].long += 0.6                        // holds the last one
            at += 0.6
        }
        phraseStart = clock
        nextNote = 0
        whistled = true
    }

    func stopWhistling() {
        phrase = []
    }

    /// How firmly his lips are pursed right now, 0 when he isn't whistling.
    private func whistleStep(_ t: Double, sleepy: Double) -> (purse: Double, height: Double) {
        if whistles, !whistled, !whistling, move == nil, !dance.dancing, t > nextWhistle {
            if mood == .idle, sleepy < 0.05, t - lastCompany < 240 { let c = lastCompany; whistle(); lastCompany = c } else { nextWhistle = t + 12 }
        }
        guard let end = phrase.last else { return (0, 0.5) }
        if mood != .idle || sleepy > 0.3 { stopWhistling(); return (0, 0.5) }
        let k = t - phraseStart
        if k > end.at + end.long + 0.25 { stopWhistling(); return (0, 0.5) }
        if nextNote < phrase.count, k >= phrase[nextNote].at {
            if t - lastPuff > 0.42, let m = parts["MouthOpen"]?.node {
                let p = m.presentation.simdWorldPosition
                notes?.puff(from: [Double(p.x) - 0.10, Double(p.y), Double(p.z) + 0.12], height: phrase[nextNote].height, at: t)
                lastPuff = t
            }
            nextNote += 1
        }
        guard let now = phrase.last(where: { $0.at <= k }) else { return (0.8, 0.5) }
        return (k < now.at + now.long ? 1 : 0.72, now.height)
    }

    var motionLine: String {
        String(format: "%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f", yaw.value, pitch.value, roll.value, eyes.value, torsoYaw.value, ponySide.value, shutNow, handPlace("L").x, handPlace("L").y, handPlace("L").z, handPlace("R").x, handPlace("R").y, handPlace("R").z)
    }
    private var shutNow = 0

    func pose(dt: Double) {
        clock += dt
        let t = clock
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        defer { SCNTransaction.commit() }

        // Where he wants to look.
        wander(t)
        var want = idle, rate = pace
        if followCursor, let w = window {
            let m = testCursor ?? NSEvent.mouseLocation
            if hypot(m.x - lastCursor.x, m.y - lastCursor.y) > 3 { cursorMoved = t; lastCursor = m }
            let dx = m.x - w.frame.midX, dy = m.y - (w.frame.minY + w.frame.height * 0.72)
            if t - cursorMoved < 1.8, hypot(dx, dy) < 420 {
                want = [max(-0.5, min(0.5, dx / 440)), max(-0.17, min(0.2, -dy / 1150)), 0]
                rate = 3.8
                if t - lastCompany > 900, drowse.value > 0.35 || !dozes, move == nil { nextGreeting = t + 1.2 }
                company()
            }
        }

        if let g = nextGreeting, t > g { nextGreeting = nil; if move == nil, mood == .idle { perform(.wave) } }

        groove = dance.move(dt: dt, allowed: dances && mood == .idle && move == nil && dragStart == nil)
        if dance.wants, dances { if whistling { stopWhistling() }; company() }      // nobody sleeps through a good song

        // Left alone he nods off: after five minutes by day, two late at night.
        if mood != .idle { company() }
        let hour = Calendar.current.component(.hour, from: Date())
        let asleep = dozes && t - lastCompany > (hour >= 22 || hour < 6 ? 120 : 300)
        drowse.step(to: asleep ? 1 : 0, rate: asleep ? 0.55 : 3.2, dt: dt)
        let sleepy = max(0, min(1, drowse.value))
        if sleepy > 0.02 { want = want * (1 - sleepy) + SIMD3(-0.07, 0.25 + 0.012 * sin(t * 0.5), 0.09) * sleepy; rate = asleep ? 1.3 : 3.2 }

        // In conversation he faces you. The camera stands slightly to one side, hence the 0.14.
        let s = t - moodSince
        switch mood {
        case .idle: break
        case .listening: want = [0.14, 0.02, 0.10]; rate = 3.2
        case .thinking: want = [-0.16 + 0.05 * sin(s * 0.7), -0.13, -0.05]; rate = 2.6
        case .talking: want = [0.14 + 0.07 * sin(s * 0.9) + 0.04 * sin(s * 2.1), 0.02 + 0.035 * sin(s * 1.7) + 0.03 * voiced, 0.035 * sin(s * 1.15)]; rate = 3.4
        }

        if offered { want = [0.10, 0.20, 0.03]; rate = 4 }              // looks at what you are handing him

        let tune = whistleStep(t, sleepy: sleepy)
        lips.step(to: tune.purse, rate: 22, dt: dt)
        sway.step(to: whistling ? 1 : 0, rate: 3, dt: dt)
        notes?.step(t, facing: pointOfView?.simdWorldOrientation)
        if sway.value > 0.01 {                                          // rocks gently with the tune, chin lifting on high notes
            let k = t - phraseStart
            let turn: Double = 0.035 * sin(k * 2.8)
            let lift: Double = -0.03 - 0.05 * (tune.height - 0.5)
            let tip: Double = 0.05 * sin(k * 2.8 + 0.6)
            want += SIMD3<Double>(turn, lift, tip) * sway.value
        }

        if let ledge, let d = parts["Drawer"] {
            let quiet = mood == .idle && mayTell() && dragStart == nil
            if ledge.step(t, dt: dt, mayShow: quiet, wantSide: ledgeSide(), drawer: d.node, home: d.home, flame: parts["Flame"].map { ($0.node, $0.scale) }, facing: pointOfView?.simdWorldOrientation) { glanced = t }
            if t - glanced < 1.9, sleepy < 0.3, move == nil { want = [0.42 * ledge.side, 0.19, 0.03 * ledge.side]; rate = 3.4 }
        }
        chooseMove(t, sleepy: sleepy)
        let act = armStep(t, dt: dt)
        if move != nil { want = want * 0.35 + act.head; rate = max(rate, 3.4) }

        // Eyes go first, then the head, then the shoulders.
        aim += (want - aim) * (1 - exp(-dt * rate * 2.2))
        yaw.step(to: aim.x, rate: rate * 1.35, dt: dt)
        pitch.step(to: aim.y, rate: rate * 1.25, dt: dt)
        roll.step(to: aim.z - yaw.value * 0.06, rate: rate * 1.05, dt: dt)
        if t > nextDart {
            dart = Double.random(in: 0...1) < 0.45 ? 0 : Double.random(in: -0.016...0.016)
            nextDart = t + Double.random(in: 0.7...2.8)
        }
        eyes.step(to: max(-0.036, min(0.036, (want.x - yaw.value) * 0.12 + dart)), rate: 24, dt: dt)
        let raise = mood == .listening ? 0.014 : mood == .talking ? 0.010 * voiced : 0
        brow.step(to: max(-0.012, min(0.024, -pitch.value * 0.10 + abs(roll.value) * 0.05 + raise + 0.012 * sway.value)), rate: 6, dt: dt)

        // Shifts his weight now and again.
        if t > nextLean {
            lean = [.random(in: -0.018...0.018), .random(in: -0.012...0.016)]
            nextLean = t + Double.random(in: 7...16)
        }
        torsoYaw.step(to: yaw.value * 0.07, rate: 2.4, dt: dt)
        torsoLean.step(to: lean.x - yaw.value * 0.012, rate: 1.5, dt: dt)
        torsoTip.step(to: lean.y + pitch.value * 0.05 + act.tip, rate: move == .stretch ? 3 : 1.6, dt: dt)

        // Breath: in, a small pause, a longer way out. No two quite alike, and sometimes a deep one.
        breathClock += dt / (breathLength * (1 + 0.45 * sleepy))
        if breathClock >= 1 {
            breathClock -= 1
            let deep = Double.random(in: 0...1) < 0.1
            breathDepth = deep ? 1.6 : Double.random(in: 0.85...1.1)
            breathLength = deep ? 5.2 : Double.random(in: 3.6...4.4)
        }
        let b = breathClock
        func ease(_ x: Double) -> Double { let c = max(0, min(1, x)); return c * c * c * (c * (c * 6 - 15) + 10) }
        let breath = breathDepth * (b < 0.38 ? ease(b / 0.38) : b < 0.44 ? 1 : 1 - ease((b - 0.44) / 0.50))

        var dip = 0.0
        if nod >= 0 {
            let k = (t - nod) / 0.85
            if k < 1 { dip = 0.2 * pow(sin(k * .pi), 2) } else { nod = -1 }
        }

        stretch("Body", x: 1 + 0.009 * breath, y: 1 + 0.024 * breath, z: 1 + 0.015 * breath)
        turn("Body", x: torsoTip.value - 0.006 * breath + groove.body.x, y: torsoLean.value + groove.body.y, z: torsoYaw.value + groove.body.z)
        turn("Head", x: groove.head.y + pitch.value + dip - 0.012 * breath - torsoTip.value * 0.8,
             y: groove.head.z + roll.value - torsoLean.value * 0.8 + 0.006 * sin(t * 0.47), z: groove.head.x + yaw.value - torsoYaw.value + 0.008 * sin(t * 0.71))
        for s in ["L", "R"] {
            turn("Iris" + s, z: eyes.value)
            turn("Brow" + s, y: (s == "L" ? 0.24 : -0.24) * sleepy)      // the frown goes when he sleeps
            if let p = parts["Brow" + s] { p.node.simdPosition = p.home + SIMD3<Float>(0, 0, Float(brow.value)) }
        }

        // Hair and scarf are dragged along by the movement and settle after it, with a light breeze.
        let breeze = 0.5 * sin(t * 0.9) + 0.3 * sin(t * 1.63 + 1) + 0.2 * sin(t * 2.7 + 2)
        let gust = pow(max(0, sin(t * 0.21 + 0.8)), 6)
        ponySide.step(to: -groove.head.z * 0.9 - yaw.velocity * 0.16 - roll.value * 0.5 + 0.022 * breeze, rate: 6.5, damping: 0.42, dt: dt)
        ponyBack.step(to: -pitch.velocity * 0.14 - pitch.value * 0.5 - dip * 0.6 + 0.012 * breeze, rate: 6, damping: 0.45, dt: dt)
        turn("Pony", x: ponyBack.value, y: ponySide.value)
        scarfSide.step(to: -torsoYaw.velocity * 0.5 + 0.045 * breeze + 0.05 * gust, rate: 3.6, damping: 0.5, dt: dt)
        scarfLift.step(to: 0.05 * sin(t * 1.17 + 1) - 0.09 * gust, rate: 3.2, damping: 0.55, dt: dt)
        turn("ScarfTail", x: 0.03 * sin(t * 0.83), y: scarfLift.value, z: scarfSide.value)

        // A few absent-minded taps of the foot.
        if tapStart < 0, t > nextTap, sleepy < 0.1, !dance.dancing { tapStart = t; taps = Int.random(in: 3...6) }
        var toe = 0.0
        if tapStart >= 0 {
            let k = (t - tapStart) / 0.52
            if k < Double(taps) { toe = 0.17 * pow(sin(k.truncatingRemainder(dividingBy: 1) * .pi), 2) } else { tapStart = -1; nextTap = t + Double.random(in: 25...60) }
        }
        legStep(t, dt: dt, sleepy: sleepy, toe: toe)

        shutNow = max(lids(t), Int((sleepy * 5.2).rounded(.down)))
        shutNow = min(5, max(shutNow, Int((max(act.shut, groove.lids) * 5).rounded())))
        if let held, !held.isEmpty {
            let busy = move != nil || dragged, a = V3(handPlace("L")), b = V3(handPlace("R"))
            held.step(dt: dt, lifted: busy ? nil : (a + b) / 2, facing: pointOfView?.simdWorldOrientation)
        }

        for side in ["L", "R"] {
            for k in 1...5 { parts["Shut\(side)\(k)"]?.node.isHidden = k != shutNow }
            parts["Lid" + side]?.node.isHidden = shutNow != 0
            parts["Iris" + side]?.node.isHidden = shutNow >= 4
        }

        // The mouth opens on each spoken word and closes in the gaps.
        voiced *= exp(-dt * 4.2)
        let shape = 0.45 + 0.55 * abs(sin(t * 13.1) * 0.7 + sin(t * 8.3 + 1) * 0.3)
        jaw.step(to: talking ? min(1, voiced * 1.5) * shape : 0, rate: 34, dt: dt)
        let open = max(0, min(1, max(jaw.value, yawn.value * 0.95)))
        let purse = open < 0.12 ? max(0, min(1, lips.value)) : 0
        parts["MouthOpen"]?.node.isHidden = open < 0.12 && purse < 0.3
        parts["Smile"]?.node.isHidden = open >= 0.12 || purse >= 0.3
        if purse >= 0.3 { stretch("MouthOpen", x: 0.68 - 0.26 * purse - 0.05 * tune.height, z: 0.24 + 0.40 * purse) }   // a small round o
        else { stretch("MouthOpen", x: 1.05 - 0.22 * open, z: 0.2 + 0.8 * open) }
    }

    /// Called as each word is spoken.
    func say(letters: Int) { voiced = min(1, 0.62 + Double(letters) * 0.06) }

    // MARK: Mouse

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        guard let w = window else { return }
        dragStart = (NSEvent.mouseLocation, w.frame.origin)
        dragged = false
        pulling = heldUnder(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let d = dragStart, let w = window else { return }
        let m = NSEvent.mouseLocation
        if !dragged, hypot(m.x - d.mouse.x, m.y - d.mouse.y) < 4 { return }
        if let id = pulling { dragStart = nil; pull(id, with: event); return }
        dragged = true
        w.setFrameOrigin(NSPoint(x: d.origin.x + m.x - d.mouse.x, y: d.origin.y + m.y - d.mouse.y))
        onDrag?()
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil
        if dragged { dragged = false; settleAnew(); onMoved?(); return }
        if let id = pulling, let t = held?.things.first(where: { $0.id == id }) {      // a tap on it tells you what it is
            pulling = nil
            company()
            tell(t)
            return
        }
        // Below or beside him is the ledge; anything else is him.
        if let h = hitTest(convert(event.locationInWindow, from: nil), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first,
           ["Base", "Drawer", "Flame", "Lettering"].contains(h.node.name ?? h.node.parent?.name ?? "") || ["Base", "Drawer", "Flame"].contains(h.node.parent?.name ?? ""),
           h.worldCoordinates.y < 0.02 || abs(h.worldCoordinates.x) > 0.85 { onLedge?(); return }
        nodHello()
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let m = menuProvider?() { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }

    // MARK: Handing things over

    private func heldUnder(_ event: NSEvent) -> String? {
        guard held?.isEmpty == false else { return nil }
        let hit = hitTest(convert(event.locationInWindow, from: nil), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first
        return hit?.node.name.flatMap { $0.hasPrefix("Held:") ? String($0.dropFirst(5)) : nil }
    }

    private func tell(_ t: Held.Thing) {
        guard let held else { return }
        ledge?.browse([Notice(id: "held" + t.id, symbol: held.symbol(t), text: held.name(t))])
    }

    private func pull(_ id: String, with event: NSEvent) {
        pulling = nil
        company()
        guard let files = held?.files(id) else {
            held?.release(id)
            ledge?.browse([Notice(id: "gone", symbol: "questionmark.folder.fill", text: "That file is gone")])
            return
        }
        let at = convert(event.locationInWindow, from: nil), art = held?.picture(id), size = NSSize(width: 96, height: 87)
        let items = files.enumerated().map { i, f -> NSDraggingItem in
            let d = NSDraggingItem(pasteboardWriter: f as NSURL)
            d.setDraggingFrame(NSRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), contents: i == 0 ? art : nil)
            return d
        }
        pulled = id
        beginDraggingSession(with: items, event: event, source: self)
    }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        guard s.draggingSource as? CharacterView !== self else { return [] }          // back into his own hands: nothing changes
        if !offered { company(); settleAnew(); stopWhistling(); move = nil; offered = true }
        return answer(s)
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { s.draggingSource as? CharacterView === self ? [] : answer(s) }
    override func draggingExited(_ s: NSDraggingInfo?) { offered = false }
    override func draggingEnded(_ s: NSDraggingInfo) { offered = false }
    override func prepareForDragOperation(_ s: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        offered = false
        guard held?.take(s.draggingPasteboard) == true else { return false }
        nod = clock
        return true
    }

    /// Never a move: whoever is handing it over keeps the original.
    private func answer(_ s: NSDraggingInfo) -> NSDragOperation {
        for o in [NSDragOperation.copy, .generic, .link] where s.draggingSourceOperationMask.contains(o) { return o }
        return []
    }
}

extension CharacterView: NSDraggingSource {
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { [.copy, .move, .link, .generic] }

    /// If it was put down somewhere he lets go of it. If not, it goes back to his hands.
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        if !operation.isEmpty, let id = pulled { held?.release(id) }
        pulled = nil
    }
}
