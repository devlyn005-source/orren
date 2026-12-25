import Foundation
import simd

typealias V3 = SIMD3<Double>

/// Two jointed arms. A move says where each wrist goes; the shoulder and elbow follow from that.
/// Positions are in Blender's axes (x his left, y back, z up) and written for his left arm, then mirrored for the right.
struct Arm {
    static let shoulder = V3(0.42, 0.04, 1.06), elbow = V3(0.655, -0.12, 0.69), wrist = V3(0.46, -0.51, 0.45)
    private var at = [CharacterView.Spring](repeating: .init(), count: 9)       // wrist, elbow hint and hand turn, each as a spring from rest
    var busy: Bool { at.contains { abs($0.value) > 0.004 || abs($0.velocity) > 0.02 } }

    struct Pose { var wrist = Arm.wrist, elbow = Arm.elbow, hand = V3() }

    mutating func step(to p: Pose, rate: Double, dt: Double) {
        let g = [p.wrist - Arm.wrist, p.elbow - Arm.elbow, p.hand]
        for i in 0..<9 { at[i].step(to: g[i / 3][i % 3], rate: rate, dt: dt) }
    }

    private static func frame(_ along: V3, _ hinge: V3) -> simd_quatd {
        let x = normalize(along), z = normalize(hinge - x * dot(hinge, x))
        return simd_quatd(simd_double3x3(x, cross(z, x), z))
    }

    /// Local turns for the upper arm, forearm, hand and shoulder guard.
    func turns(right: Bool, shake: V3 = V3(), flap: V3 = V3()) -> [simd_quatd] {
        func v(_ i: Int) -> V3 { V3(at[i].value, at[i + 1].value, at[i + 2].value) }
        let S = Arm.shoulder, a = length(Arm.elbow - S), b = length(Arm.wrist - Arm.elbow)
        var w = Arm.wrist + v(0) + shake - S
        let d = min(max(length(w), abs(a - b) + 0.05), (a + b) * 0.995)
        w = normalize(w) * d
        // Elbow: on the circle both bones can reach, on the side of the hint.
        let k = (a * a - b * b + d * d) / (2 * d), n = normalize(w), hint = Arm.elbow + v(3) - S
        let side = hint - n * dot(hint, n)
        let e = n * k + normalize(side) * max(0, a * a - k * k).squareRoot()
        let restUp = Arm.elbow - S, restLow = Arm.wrist - Arm.elbow
        let r = cross(restUp, restLow), h = cross(e, w - e)
        let up = Self.frame(e, h) * Self.frame(restUp, r).inverse, low = Self.frame(w - e, h) * Self.frame(restLow, r).inverse
        let t = v(6) + flap
        let hand = simd_quatd(angle: t.z, axis: [0, 0, 1]) * simd_quatd(angle: t.y, axis: [0, 1, 0]) * simd_quatd(angle: t.x, axis: [1, 0, 0])
        // The plate only tips up a little as the arm rises, the way a strapped guard would.
        let lift = min(1, max(0, (e.z - restUp.z) / 0.75))
        let out = [up, up.inverse * low, hand, simd_quatd(angle: -0.42 * lift, axis: [0, 1, 0])]
        return right ? out.map { simd_quatd(ix: $0.imag.x, iy: -$0.imag.y, iz: -$0.imag.z, r: $0.real) } : out
    }
}

/// Things he does with his arms now and then.
enum Move: String, CaseIterable {
    case shake = "Shake Out an Arm", hair = "Brush Hair Back", stretch = "Stretch and Yawn", sword = "Check His Sword", chin = "Rest His Chin", neck = "Loosen His Neck", wave = "Wave", leaf = "A Leaf Lands", startle = "Startle"
    static let offered: [Move] = [.shake, .hair, .stretch, .sword, .chin, .neck, .wave, .leaf]

    struct Key { let t: Double; let pose: Arm.Pose }
    private static func key(_ t: Double, _ w: V3, _ e: V3, _ h: V3 = V3()) -> Key { Key(t: t, pose: .init(wrist: w, elbow: e, hand: h)) }
    private static let rest = Arm.Pose()

    var length: Double { switch self { case .shake: return 3.4; case .hair: return 3.6; case .stretch: return 5.4; case .sword: return 4.0; case .chin: return 9.5; case .neck: return 4.2; case .wave: return 3.4; case .leaf: return 8.2; case .startle: return 1.5 } }

    private var keys: [Key] {
        switch self {
        case .shake: return [
            Key(t: 0, pose: Self.rest),
            Self.key(0.55, [0.68, -0.50, 0.84], [0.86, 0.02, 0.72], [-0.15, 0, 0.1]),
            Self.key(2.05, [0.72, -0.50, 0.80], [0.88, 0.02, 0.70], [0.1, 0, 0.1]),
            Self.key(2.45, [0.60, -0.52, 0.62], [0.74, -0.08, 0.70]),
            Key(t: 2.85, pose: Self.rest)]
        case .hair: return [
            Key(t: 0, pose: Self.rest),
            Self.key(0.45, [0.52, -0.66, 0.95], [0.86, -0.22, 0.70]),
            Self.key(0.95, [0.45, -0.68, 1.57], [0.95, -0.40, 0.95], [-0.2, 0, 0.1]),
            Self.key(1.25, [0.47, -0.67, 1.65], [0.98, -0.40, 1.0], [-0.2, 0, 0]),
            Self.key(1.85, [0.72, -0.50, 1.66], [1.05, -0.25, 1.05], [0, 0, -0.45]),
            Self.key(2.35, [0.80, -0.48, 1.20], [0.98, -0.1, 0.9], [0, 0, -0.2]),
            Key(t: 2.95, pose: Self.rest)]
        case .stretch: return [
            Key(t: 0, pose: Self.rest),
            Self.key(0.75, [0.58, -0.56, 1.02], [0.90, -0.05, 0.78]),
            Self.key(1.55, [0.86, -0.22, 1.66], [1.05, 0.05, 1.15]),
            Self.key(2.30, [0.93, -0.02, 1.80], [1.05, 0.12, 1.30], [0.25, 0, 0]),
            Self.key(3.35, [0.95, 0.00, 1.79], [1.06, 0.12, 1.30], [0.25, 0, 0]),
            Self.key(4.00, [0.98, -0.34, 1.10], [0.95, 0, 0.85]),
            Key(t: 4.65, pose: Self.rest)]
        case .sword: return [                                   // up and over the shoulder to the grip
            Key(t: 0, pose: Self.rest),
            Self.key(0.60, [0.78, -0.42, 1.08], [1.02, -0.02, 0.85]),
            Self.key(1.15, [0.90, 0.02, 1.46], [1.16, -0.10, 1.22], [0.2, 0, 0.3]),
            Self.key(1.55, [0.80, 0.18, 1.44], [1.18, -0.08, 1.30], [0.35, 0, 0.5]),
            Self.key(2.35, [0.80, 0.18, 1.42], [1.18, -0.08, 1.30], [0.35, 0, 0.5]),
            Self.key(2.85, [0.88, -0.36, 1.12], [1.04, -0.04, 0.9]),
            Key(t: 3.45, pose: Self.rest)]
        case .chin: return [
            Key(t: 0, pose: Self.rest),
            Self.key(0.90, [0.38, -0.72, 0.90], [0.68, -0.44, 0.62]),
            Self.key(1.40, [0.27, -0.62, 1.03], [0.62, -0.50, 0.60], [-0.15, 0, 0.1]),
            Self.key(7.90, [0.27, -0.62, 1.03], [0.62, -0.50, 0.60], [-0.15, 0, 0.1]),
            Key(t: 8.80, pose: Self.rest)]
        case .wave: return [
            Key(t: 0, pose: Self.rest),
            Self.key(0.60, [0.80, -0.50, 1.18], [0.92, -0.05, 0.80]),
            Self.key(0.95, [0.90, -0.34, 1.46], [0.98, 0, 0.92]),
            Self.key(2.20, [0.90, -0.34, 1.46], [0.98, 0, 0.92]),
            Key(t: 2.90, pose: Self.rest)]
        case .startle: return [
            Key(t: 0, pose: Self.rest),
            Self.key(0.14, [0.60, -0.54, 0.80], [0.84, -0.05, 0.74]),
            Self.key(0.55, [0.58, -0.54, 0.72], [0.82, -0.05, 0.72]),
            Key(t: 1.10, pose: Self.rest)]
        case .neck, .leaf: return [Key(t: 0, pose: Self.rest), Key(t: 1, pose: Self.rest)]
        }
    }

    func pose(_ t: Double) -> Arm.Pose {
        let k = keys
        guard let i = k.firstIndex(where: { $0.t > t }), i > 0 else { return Self.rest }
        let a = k[i - 1], b = k[i], x = (t - a.t) / (b.t - a.t), f = x * x * (3 - 2 * x)
        return .init(wrist: a.pose.wrist + (b.pose.wrist - a.pose.wrist) * f, elbow: a.pose.elbow + (b.pose.elbow - a.pose.elbow) * f, hand: a.pose.hand + (b.pose.hand - a.pose.hand) * f)
    }
}
