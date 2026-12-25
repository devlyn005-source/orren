import AppKit
import SceneKit

/// Little drawn music notes that float up when he whistles. There is no sound.
final class Notes {
    private struct Note { let node: SCNNode; let from: SIMD3<Double>; let born, life, side, sway, tilt, size: Double }
    private var alive: [Note] = []
    private weak var root: SCNNode?
    private var last = 0
    var count: Int { alive.count }
    init(_ r: SCNNode) { root = r }

    /// Cream notes with a dark ink edge, so they read on any wallpaper.
    private static let art: [NSImage] = (0..<3).map { kind in
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
            func head(_ x: Double, _ y: Double) -> NSBezierPath {
                let p = NSBezierPath(ovalIn: NSRect(x: -36, y: -26, width: 72, height: 52))
                p.transform(using: AffineTransform(rotationByDegrees: 22))
                p.transform(using: AffineTransform(translationByX: x, byY: y))
                return p
            }
            func shape(_ pts: [(Double, Double)]) -> NSBezierPath {
                let p = NSBezierPath()
                for (i, q) in pts.enumerated() { let n = NSPoint(x: q.0, y: q.1); if i == 0 { p.move(to: n) } else { p.line(to: n) } }
                p.close()
                return p
            }
            var parts: [NSBezierPath] = []
            if kind == 1 {                               // beamed pair
                parts = [head(72, 62), head(172, 80), shape([(92, 66), (106, 66), (106, 204), (92, 204)]), shape([(192, 84), (206, 84), (206, 222), (192, 222)]),
                         shape([(92, 170), (206, 188), (206, 222), (92, 204)])]
            } else {
                parts = [head(104, 62), shape([(124, 66), (138, 66), (138, 222), (124, 222)])]
                if kind == 0 {                           // a flag
                    let f = NSBezierPath()
                    f.move(to: NSPoint(x: 134, y: 222))
                    f.curve(to: NSPoint(x: 186, y: 122), controlPoint1: NSPoint(x: 140, y: 180), controlPoint2: NSPoint(x: 204, y: 172))
                    f.curve(to: NSPoint(x: 134, y: 176), controlPoint1: NSPoint(x: 184, y: 152), controlPoint2: NSPoint(x: 156, y: 164))
                    f.close()
                    parts.append(f)
                }
            }
            NSColor(srgbRed: 0.10, green: 0.08, blue: 0.11, alpha: 1).set()
            for p in parts { p.lineWidth = 22; p.lineJoinStyle = .round; p.stroke() }
            NSColor(srgbRed: 0.97, green: 0.91, blue: 0.78, alpha: 1).set()
            parts.forEach { $0.fill() }
            return true
        }
    }

    /// height: 0 low to 1 high, so the notes rise and fall like a tune.
    func puff(from p: SIMD3<Double>, height: Double, at t: Double) {
        guard let root else { return }
        last = (last + Int.random(in: 1...2)) % 3
        let plane = SCNPlane(width: 1, height: 1), m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = Self.art[last]
        m.diffuse.mipFilter = .linear
        m.writesToDepthBuffer = false
        m.blendMode = .alpha
        plane.materials = [m]
        let n = SCNNode(geometry: plane)
        n.castsShadow = false
        n.renderingOrder = 50
        n.constraints = nil
        n.opacity = 0
        root.addChildNode(n)
        alive.append(Note(node: n, from: p + [0, 0.10 * (height - 0.5), 0], born: t, life: .random(in: 2.6...3.3), side: .random(in: 0.62...0.92),
                          sway: .random(in: 0...6.28), tilt: .random(in: -0.16...0.16), size: .random(in: 0.29...0.36)))
    }

    func step(_ t: Double, facing: simd_quatf?) {
        alive.removeAll { n in
            let k = (t - n.born) / n.life
            if k >= 1 { n.node.removeFromParentNode(); return true }
            let out = 1 - pow(1 - k, 2.4)               // leaves his lips quickly, then drifts
            let wobble = 0.05 * sin(n.sway + (t - n.born) * 2.6) * min(1, k * 4)
            n.node.simdPosition = SIMD3<Float>(Float(n.from.x - n.side * out + wobble), Float(n.from.y + 0.92 * k * k + 0.16 * k), Float(n.from.z + 0.35 * out))
            let grow = min(1, k / 0.16), pop = grow * grow * (3 - 2 * grow)
            let s = Float(n.size * (0.25 + 0.75 * pop))
            n.node.simdScale = [s, s, s]
            if let facing { n.node.simdOrientation = facing * simd_quatf(angle: Float(n.tilt + wobble * 2.4), axis: [0, 0, 1]) }
            n.node.opacity = CGFloat(min(1, k / 0.10) * min(1, (1 - k) / 0.32))
            return false
        }
    }
}
