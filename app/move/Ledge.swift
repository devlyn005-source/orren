import AppKit
import SceneKit

/// The lettering on the beam, the board that slides out with messages, and the lantern.
final class Ledge {
    private let root: SCNNode
    private let time = SCNNode(), date = SCNNode(), board = SCNNode(), halo = SCNNode()
    private var pages = [SCNNode(), SCNNode()], front = 0, turned = -9.0
    private var slide = CharacterView.Spring(), glow = CharacterView.Spring()
    private var queue: [Notice] = [], shownAt = 0.0, written = ("", "")
    private(set) var current: Notice?
    private(set) var side = 1.0
    private(set) var unseen = false
    var hold = 5.5
    var showsTime = true
    var isOut: Bool { slide.value > 0.02 }
    var fullyOut: Bool { slide.value > 0.9 }
    var waiting: Int { queue.count }
    var moving: Bool { abs(slide.velocity) > 0.01 }

    static let ink = NSColor(srgbRed: 0.97, green: 0.87, blue: 0.66, alpha: 1)
    /// Luminari comes with macOS; the others are only for a Mac without it.
    static func font(_ size: Double) -> NSFont { NSFont(name: "Luminari-Regular", size: size) ?? NSFont(name: "Cochin-Bold", size: size) ?? .boldSystemFont(ofSize: size) }

    init(_ r: SCNNode) {
        root = r
        for (n, w, h, x, y, z) in [(date, 0.86, 0.196, -0.98, -0.161, 0.546), (time, 0.86, 0.196, 0.94, -0.161, 0.546)] { add(n, to: r, w, h); n.position = SCNVector3(x, y, z) }
        r.addChildNode(board)
        for p in pages { add(p, to: board, 1.84, 0.23); p.opacity = 0 }
        add(halo, to: r, 1.5, 1.5)
        halo.position = SCNVector3(-1.24, 0.27, -0.30)          // behind the lantern, so it lights the air and not his sleeve
        halo.renderingOrder = 2
        halo.geometry!.firstMaterial!.diffuse.contents = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { b in
            let stops = (0...10).map { i -> NSColor in let x = Double(i) / 10; return NSColor(srgbRed: 1, green: 0.42 - 0.24 * x, blue: 0.10 - 0.08 * x, alpha: 0.72 * pow(1 - x, 3.0)) }
            NSGradient(colors: stops)!.draw(in: NSBezierPath(ovalIn: b), relativeCenterPosition: .zero)
            return true
        }
    }

    private func add(_ n: SCNNode, to p: SCNNode, _ w: Double, _ h: Double) {
        let g = SCNPlane(width: w, height: h), m = SCNMaterial()
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.diffuse.contents = NSColor.clear
        g.materials = [m]
        n.geometry = g
        n.castsShadow = false
        n.renderingOrder = 5
        n.name = "Lettering"
        p.addChildNode(n)
    }

    /// Letters as if painted in gold leaf, shrunk and then shortened until they fit.
    private static func write(_ text: String, on n: SCNNode, size: Double, symbol: String? = nil) {
        guard let g = n.geometry as? SCNPlane else { return }
        let k = 560.0, box = NSSize(width: g.width * k, height: g.height * k)
        g.firstMaterial!.diffuse.contents = NSImage(size: box, flipped: false) { _ in
            var icon: NSImage?
            if let symbol { icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size * 0.62, weight: .semibold).applying(.init(paletteColors: [NSColor(srgbRed: 0.93, green: 0.58, blue: 0.22, alpha: 1)]))) }
            let gap = icon.map { $0.size.width + size * 0.34 } ?? 0
            let shade = NSShadow()
            shade.shadowColor = NSColor(srgbRed: 0.05, green: 0.02, blue: 0.01, alpha: 0.9)
            shade.shadowOffset = NSSize(width: 0, height: -3)
            shade.shadowBlurRadius = 3
            var s = size, t = text
            func line() -> NSAttributedString { NSAttributedString(string: t, attributes: [.font: font(s), .foregroundColor: ink, .shadow: shade]) }
            while line().size().width + gap > box.width - 26, s > size * 0.70 { s -= 1 }
            while line().size().width + gap > box.width - 26, t.count > 4 { t = String(t.dropLast(t.hasSuffix("…") ? 2 : 1)).trimmingCharacters(in: .whitespaces) + "…" }
            let l = line(), z = l.size(), x = (box.width - z.width - gap) / 2
            if let icon { icon.draw(at: NSPoint(x: x, y: (box.height - icon.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1) }
            // Luminari sits high in its line, so centre on the letters rather than the line box.
            let f = font(s)
            l.draw(at: NSPoint(x: x + gap, y: box.height / 2 - f.capHeight / 2 + f.descender))
            return true
        }
    }

    func post(_ n: Notice) { if current != n, !queue.contains(n) { queue.append(n) } }
    /// You asked: go through these from the start.
    func browse(_ list: [Notice]) { queue = list; unseen = false; shownAt = -99; browsing = true }
    private var browsing = false
    func skip() { shownAt = -99; unseen = false }
    func noticed() { unseen = false }
    func clear() { queue = []; shownAt = -99 }

    /// Returns true on the moment a new message appears, so he can glance at it.
    func step(_ t: Double, dt: Double, mayShow: Bool, wantSide: Double, drawer: SCNNode?, home: SIMD3<Float>, flame: (node: SCNNode, scale: SCNVector3)?, facing: simd_quatf?) -> Bool {
        var fresh = false
        let now = Date(), lines = showsTime ? (News.day.string(from: now), News.clock.string(from: now)) : ("", "")
        if lines != written {
            written = lines
            Self.write(lines.0, on: date, size: 66)
            Self.write(lines.1, on: time, size: 80)
        }
        if current == nil, !queue.isEmpty, mayShow, !isOut { side = wantSide }
        let up = current != nil
        if up, t - shownAt > hold || !mayShow {
            if mayShow, !queue.isEmpty { turn(queue.removeFirst(), t); fresh = true } else {
                if !mayShow, let c = current, !browsing { queue.insert(c, at: 0) }      // finish telling you later
                if !browsing, mayShow { unseen = true }
                current = nil
                if queue.isEmpty { browsing = false }
            }
        } else if !up, mayShow, !queue.isEmpty, slide.value < 0.05 || slide.velocity >= 0 { turn(queue.removeFirst(), t); fresh = true }
        slide.step(to: current == nil ? 0 : 1, rate: current == nil ? 5.5 : 6.5, damping: 0.95, dt: dt)
        let x = max(0, slide.value) * (side > 0 ? 2.42 : -2.46)
        drawer?.simdPosition = home + SIMD3<Float>(Float(x), 0, 0)
        board.simdPosition = [Float(x + 0.05 * side), -0.160, 0.462]
        board.isHidden = slide.value < 0.02

        // One message slips away to the left as the next comes in from the right.
        func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
        let gone = ease((t - turned) / 0.32), e = ease((t - turned - 0.26) / 0.42)
        pages[front].simdPosition = [Float(0.30 * (1 - e)), 0, 0.001]
        pages[front].opacity = CGFloat(e)
        pages[1 - front].simdPosition = [Float(-0.30 * gone), 0, 0]
        pages[1 - front].opacity = CGFloat(1 - gone)

        // The lantern burns higher while there is news you haven't seen.
        let hour = Calendar.current.component(.hour, from: now), dark = hour >= 18 || hour < 7
        glow.step(to: unseen || current != nil ? 1 : dark ? 0.55 : 0.28, rate: 2.2, dt: dt)
        let flicker = 0.5 * sin(t * 7.3) + 0.3 * sin(t * 12.1 + 1) + 0.2 * sin(t * 19.7 + 2)
        let pulse = unseen ? 0.12 * sin(t * 2.4) : 0
        halo.opacity = CGFloat(max(0, min(1, glow.value * 0.85 + pulse + 0.05 * flicker)))
        let h = Float(0.78 + 0.34 * glow.value + 0.025 * flicker)
        halo.simdScale = [h, h, h]
        if let facing { halo.simdOrientation = facing }
        if let flame {
            let tall = CGFloat(0.9 + 0.28 * glow.value + 0.10 * flicker)
            flame.node.scale = SCNVector3(flame.scale.x * (1 - 0.05 * CGFloat(flicker)), flame.scale.y, flame.scale.z * tall)
        }
        return fresh
    }

    private func turn(_ n: Notice, _ t: Double) {
        let first = current == nil
        front = 1 - front
        Self.write(n.text, on: pages[front], size: 74, symbol: n.symbol)
        current = n
        shownAt = t
        turned = first ? t + 0.15 : t
        if first { pages[1 - front].geometry?.firstMaterial?.diffuse.contents = NSColor.clear }
    }
}
