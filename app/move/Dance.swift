import Foundation
import simd

/// Turns a beat into movement. The tempo, loudness and bass decide how he dances.
struct Dance {
    enum Style: String { case mellow, steady, heavy }
    enum Step: CaseIterable { case nod, sway, drum, pump, roll }
    struct Move { var head = V3(), body = V3(), left = V3(), right = V3(), kickL = 0.0, kickR = 0.0, toe = 0.0, lids = 0.0 }

    private(set) var level = CharacterView.Spring()
    private(set) var style = Style.steady
    private(set) var step = Step.nod
    private(set) var beats = 0.0                 // counts up smoothly, whole numbers on the beat
    private var bpm = 100.0, drive = 0.5, keen = 0, bored = 0, on = false, changeAt = 16.0
    var dancing: Bool { on || level.value > 0.03 }
    var wants: Bool { on }

    /// New from the ears, twice a second. A couple of steady readings start him; several poor ones stop him.
    mutating func hear(_ b: BeatFinder.Beat, now: Double) {
        // From a music app any audible song will do. From elsewhere the beat has to be clear.
        let good = b.bpm > 50 && b.loud > 0.002 && (b.music || b.sure > (on ? 0.13 : 0.20))
        keen = good ? keen + 1 : 0
        bored = good ? 0 : bored + 1
        if !on, keen >= (b.music ? 2 : 4) { on = true; bpm = b.bpm; beats = 0; changeAt = 8; choose(b); step = first() }
        if on, bored >= (b.loud < 0.0015 ? 3 : 8) { on = false }
        guard good, on else { return }
        // When the beat is soft he keeps his own steady time rather than chasing it.
        let trust = min(1, max(0, (b.sure - 0.06) / 0.14))
        guard trust > 0 else { choose(b); return }
        // Follow the tempo gently, but jump if the song changes. Double or half speed counts as the same.
        var seen = b.bpm
        while seen > bpm * 1.5 { seen /= 2 }
        while seen < bpm / 1.5 { seen *= 2 }
        if abs(seen - bpm) / bpm > 0.08 { if keen > 5 { bpm = b.bpm; keen = 0 } } else { bpm += (seen - bpm) * 0.25 * trust }
        // Slide into step with the hits.
        let since = (now - b.last) * bpm / 60, off = (since - beats) - (since - beats).rounded()
        beats += off * 0.35 * trust
        choose(b)
    }

    private mutating func choose(_ b: BeatFinder.Beat) {
        let push = min(1, b.loud * 3.2) * 0.45 + min(1, b.bass * 1.5) * 0.35 + max(0, min(1, (bpm - 70) / 80)) * 0.35
        drive += (push - drive) * (keen < 6 ? 0.6 : 0.15)
        style = drive < 0.42 || bpm < 74 ? .mellow : drive > 0.72 ? .heavy : .steady
    }

    private func first() -> Step { style == .mellow ? .sway : .nod }

    /// A made-up beat, to show the dance without any music.
    mutating func pretend(_ bpm: Double, loud: Double, bass: Double, now: Double) {
        for _ in 0..<3 { hear(.init(bpm: bpm, sure: 1, loud: loud, bass: bass, last: now), now: now) }
    }

    mutating func show(_ s: Step) { step = s; changeAt = beats + 99 }

    mutating func move(dt: Double, allowed: Bool) -> Move {
        level.step(to: on && allowed ? 1 : 0, rate: 2.6, dt: dt)
        beats += dt * bpm / 60
        var m = Move()
        let a = max(0, min(1, level.value))
        guard a > 0.005 else { return m }
        if beats > changeAt {
            changeAt = (beats / 8).rounded(.down) * 8 + 8
            let pool: [Step] = style == .mellow ? [.sway, .roll, .nod] : style == .steady ? [.nod, .sway, .drum, .roll] : [.nod, .drum, .pump, .nod]
            step = pool.filter { $0 != step }.randomElement() ?? .nod
        }
        // Very quick songs are felt at half speed.
        let b = bpm > 138 ? beats / 2 : beats, size = style == .mellow ? 0.65 : style == .steady ? 1.0 : 1.4
        let hit = pow(0.5 + 0.5 * cos(2 * .pi * b), 1.6)              // 1 on the beat, 0 between
        let side = sin(.pi * b), half = sin(.pi * b / 2)
        m.body = V3(0.050 * hit * size, 0.030 * side * size, 0)
        m.head = V3(0, 0.080 * hit * size, 0.035 * side)
        switch step {
        case .nod: m.head += V3(0.08 * half, 0.120 * hit * size, 0)
        case .sway:
            m.head += V3(0.10 * half, 0, 0.19 * half)
            m.body += V3(0, 0.080 * half * size, 0.05 * half)
        case .roll: m.head += V3(0.20 * half, 0.08 * cos(.pi * b / 2), 0.13 * cos(.pi * b / 2))
        case .drum:                                                      // plays along on his knees
            let l = max(0, side), r = max(0, -side)
            m.left = V3(0, 0.02, 0.17) * pow(l, 0.8) * min(1.2, size)
            m.right = V3(0, 0.02, 0.17) * pow(r, 0.8) * min(1.2, size)
            m.head += V3(0.07 * half, 0.04 * hit, 0)
        case .pump:                                                      // one fist up, then the other
            let up = V3(0.24, -0.06, 0.86 - 0.22 * hit), turn = Int((beats / 4).rounded(.down)) % 2 == 0
            if turn { m.right = up } else { m.left = up }
            m.head += V3(0, 0.07 * hit, 0)
        }
        // Boots keep time.
        m.kickL = -0.30 * size * max(0, side)
        m.kickR = -0.30 * size * max(0, -side)
        m.toe = 0.14 * hit * size
        m.lids = style == .mellow ? 0.42 : 0
        m.head *= a; m.body *= a; m.left *= a; m.right *= a; m.kickL *= a; m.kickR *= a; m.toe *= a; m.lids *= a
        return m
    }
}
