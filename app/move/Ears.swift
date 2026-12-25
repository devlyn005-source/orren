import AppKit
import CoreAudio
import os

/// Finds the beat in sound. It keeps only a few seconds of loudness numbers, never the sound itself.
final class BeatFinder {
    /// last: time of a recent beat. music: it comes from a music app, so it is worth dancing to even when the beat is soft.
    struct Beat { var bpm = 0.0, sure = 0.0, loud = 0.0, bass = 0.0, last = 0.0, music = false }
    private let hop: Int, rate: Double
    private static let edges = [110.0, 260, 700, 2200, 6500], weight = [1.7, 1.0, 0.8, 0.9, 1.0, 1.1]
    private let coef: [Double]
    private var pole = [Double](repeating: 0, count: 5), sum = [Double](repeating: 0, count: 6), before = [[Double]](repeating: [0, 0], count: 6)
    private var n = 0, eAll = 0.0
    private var flux: [Double] = [], level: [Double] = [], bassy: [Double] = []
    private var endTime = 0.0
    private var memory: [Double] = []            // which tempos have fitted lately
    private let lock = NSLock()
    var hopRate: Double { rate / Double(hop) }

    init(rate r: Double) { rate = r; hop = max(1, Int(r / 100)); coef = Self.edges.map { 1 - exp(-2 * Double.pi * $0 / r) } }

    /// Mono samples, with the time their last one was heard.
    func hear(_ x: UnsafeBufferPointer<Float>, stride s: Int = 1, until t: Double) {
        lock.lock()
        defer { lock.unlock() }
        var i = 0
        while i < x.count {
            let v = Double(x[i])
            var under = 0.0
            for b in 0..<5 {                      // split into six bands, deep to bright
                pole[b] += coef[b] * (v - pole[b])
                let d = pole[b] - under
                sum[b] += d * d
                under = pole[b]
            }
            sum[5] += (v - under) * (v - under)
            eAll += v * v
            n += 1
            if n == hop {
                var f = 0.0
                for b in 0..<6 {
                    let l = log(1 + 400 * (sum[b] / Double(hop)).squareRoot())
                    f += max(0, l - max(before[b][0], before[b][1])) * Self.weight[b]
                    before[b] = [before[b][1], l]
                }
                flux.append(f)
                level.append((eAll / Double(hop)).squareRoot())
                bassy.append(eAll > 1e-12 ? min(1, sum[0] / eAll) : 0)
                for b in 0..<6 { sum[b] = 0 }
                eAll = 0
                n = 0
            }
            i += s
        }
        let keep = Int(hopRate * 11)
        if flux.count > keep { let k = flux.count - keep; flux.removeFirst(k); level.removeFirst(k); bassy.removeFirst(k) }
        endTime = t
    }

    func find() -> Beat {
        lock.lock()
        let raw = flux, lv = level, bs = bassy, end = endTime
        lock.unlock()
        var b = Beat()
        guard !lv.isEmpty else { return b }
        let recent = lv.suffix(Int(hopRate * 2))
        b.loud = (recent.map { $0 * $0 }.reduce(0, +) / Double(recent.count)).squareRoot()
        let few = bs.suffix(Int(hopRate * 3))
        b.bass = few.reduce(0, +) / Double(few.count)
        if b.loud < 0.0015 { memory = []; return b }
        guard raw.count > Int(hopRate * 4) else { return b }
        // Keep what stands out from its surroundings, so quiet and loud passages count alike.
        let c = raw.count, half = Int(hopRate * 0.35)
        var add = [Double](repeating: 0, count: c + 1)
        for i in 0..<c { add[i + 1] = add[i] + raw[i] }
        var hits = [Double](repeating: 0, count: c)
        for i in 0..<c { let a = max(0, i - half), z = min(c, i + half + 1), m = (add[z] - add[a]) / Double(z - a); hits[i] = max(0, raw[i] - m) / (m + 0.05) }
        var f = hits
        for i in 0..<c { f[i] = 0.25 * hits[max(0, i - 1)] + 0.5 * hits[i] + 0.25 * hits[min(c - 1, i + 1)] }
        let mean = f.reduce(0, +) / Double(c)
        for i in 0..<c { f[i] -= mean }
        let zero = f.map { $0 * $0 }.reduce(0, +) / Double(c)
        guard zero > 1e-7 else { return b }
        let lo = Int(hopRate * 60 / 185), hi = Int(hopRate * 60 / 58), far = min(hi * 4 + 4, c * 3 / 4)
        var r = [Double](repeating: 0, count: hi * 4 + 6)
        f.withUnsafeBufferPointer { q in
            for l in max(1, lo / 2)..<far { var s = 0.0; for i in l..<c { s += q[i] * q[i - l] }; r[l] = s / Double(c - l) / zero }
        }
        // A true beat keeps matching itself one, two, three and four beats later.
        func fit(_ l: Int) -> Double {
            var s = 0.0, w = 0.0
            for (k, g) in [(1, 1.0), (2, 1.1), (3, 0.6), (4, 1.1)] where k * l + k < far { s += g * (r[(k * l - k / 2)...(k * l + k / 2)].max() ?? 0); w += g }
            return w > 0 ? s / w : 0
        }
        if memory.count != hi + 2 { memory = [Double](repeating: 0, count: hi + 2) }
        var best = -1.0, at = lo
        for l in lo...hi {
            let bpm = 60 * hopRate / Double(l)
            memory[l] = memory[l] * 0.82 + 0.18 * fit(l)
            let s = memory[l] * exp(-0.5 * pow(log2(bpm / 112) / 0.95, 2))
            if s > best { best = s; at = l }
        }
        // Sharpen the tempo from the furthest repeat that is in reach.
        var lag = Double(at)
        for k in [4, 3, 2] where k * at + k + 1 < far {
            let m = ((k * at - k / 2 - 1)...(k * at + k / 2 + 1)).max { r[$0] < r[$1] }!
            let p = r[m - 1], q = r[m], z = r[m + 1], den = p - 2 * q + z
            lag = (Double(m) + (abs(den) > 1e-9 ? max(-0.5, min(0.5, 0.5 * (p - z) / den)) : 0)) / Double(k)
            break
        }
        b.bpm = 60 * hopRate / lag
        b.sure = max(0, min(1, fit(at)))
        // Where in that repeat do the hits land?
        var top = -1.0, shift = 0
        for o in 0..<at {
            var s = 0.0, x = Double(c - 1 - o), w = 1.0
            while x >= 0 { let i = Int(x.rounded()); s += (hits[i] + 0.5 * (hits[max(0, i - 1)] + hits[min(c - 1, i + 1)])) * w; x -= lag; w *= 0.93 }
            if s > top { top = s; shift = o }
        }
        b.last = end - Double(shift) / hopRate
        return b
    }
}

/// Listens to what the Mac is playing, only while something is playing, and only to follow the rhythm.
final class Ears {
    private var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown), proc: AudioDeviceIOProcID?
    private var finder: BeatFinder?
    private var timer: Timer?, quietSince = 0.0, restUntil = 0.0
    private let queue = DispatchQueue(label: "orren.ears", qos: .userInteractive)
    private(set) var listening = false
    var onBeat: ((BeatFinder.Beat) -> Void)?
    private var crowd = Set<String>(), told = 0.0
    private static let log = Logger(subsystem: "local.orren.desktop", category: "music")
    /// Apps that are for listening to or making music. In anything else he waits for a clear beat, so films and talks don't set him off.
    private static let players = ["com.spotify", "com.apple.music", "com.apple.itunes", "com.algoriddim", "com.tidal", "com.amazon.music", "com.deezer", "com.soundcloud", "com.image-line", "com.apple.garageband", "com.apple.logic", "com.ableton", "com.coppertino", "tv.plex.plexamp", "com.roon", "com.native-instruments", "com.serato", "com.pioneerdj", "com.qobuz", "com.bandcamp"]

    /// The names of the apps making sound right now. This hears nothing and needs no permission.
    private static func playing() -> Set<String> {
        func value<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ start: T) -> T {
            var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), v = start, z = UInt32(MemoryLayout<T>.size)
            return AudioObjectGetPropertyData(o, &a, 0, nil, &z, &v) == noErr ? v : start
        }
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), z = UInt32(0)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &z) == noErr, z > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(z) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &z, &list) == noErr else { return [] }
        var out = Set<String>()
        for p in list where value(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 && value(p, kAudioProcessPropertyPID, pid_t(0)) != getpid() {
            var b = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), n: Unmanaged<CFString>?, y = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            if AudioObjectGetPropertyData(p, &b, 0, nil, &y, &n) == noErr, let n { out.insert((n.takeRetainedValue() as String).lowercased()) }
        }
        return out
    }
    var on = false { didSet { if on != oldValue { on ? begin() : end() } } }

    private func begin() {
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func end() { timer?.invalidate(); timer = nil; stop(); onBeat?(.init()) }

    /// Is any app using this device? This can be asked without permission and hears nothing.
    private static func running(_ which: AudioObjectPropertySelector) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: which, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var d = AudioObjectID(kAudioObjectUnknown), z = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &z, &d) == noErr, d != kAudioObjectUnknown else { return false }
        a.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        var r: UInt32 = 0
        z = 4
        return AudioObjectGetPropertyData(d, &a, 0, nil, &z, &r) == noErr && r != 0
    }

    private func check() {
        let now = CACurrentMediaTime()
        // Never while a microphone is in use, so calls stay private.
        let playing = Self.running(kAudioHardwarePropertyDefaultOutputDevice) && !Self.running(kAudioHardwarePropertyDefaultInputDevice)
        if !playing { if listening { stop(); onBeat?(.init()) }; restUntil = 0; return }
        // An app like a DJ deck can hold the speakers open in silence, so a newcomer always gets a fresh listen.
        let here = Self.playing()
        if !here.subtracting(crowd).isEmpty { restUntil = 0; quietSince = now }
        crowd = here
        if !listening { if now > restUntil { start(); quietSince = now }; return }
        guard var b = finder?.find() else { return }
        b.music = here.contains { app in Self.players.contains { app.hasPrefix($0) } }
        if now - told > 5 { told = now; Self.log.notice("tempo \(Int(b.bpm.rounded())) sure \(b.sure, format: .fixed(precision: 2)) loud \(b.loud, format: .fixed(precision: 3)) musicApp \(b.music)") }
        if b.loud > 0.0015 { quietSince = now }
        if now - quietSince > 40 { stop(); restUntil = now + 12; onBeat?(.init()); return }      // something is open but silent
        onBeat?(b)
    }

    private func start() {
        guard #available(macOS 14.2, *) else { return }
        let d = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        d.name = "Orren"
        d.isPrivate = true
        d.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(d, &tap) == noErr else { restUntil = CACurrentMediaTime() + 60; return }
        var a = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var f = AudioStreamBasicDescription(), z = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioObjectGetPropertyData(tap, &a, 0, nil, &z, &f)
        let whole: [String: Any] = [kAudioAggregateDeviceNameKey: "Orren's ears", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
                                    kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]]
        guard AudioHardwareCreateAggregateDevice(whole as CFDictionary, &device) == noErr else { stop(); restUntil = CACurrentMediaTime() + 60; return }
        let find = BeatFinder(rate: f.mSampleRate > 0 ? f.mSampleRate : 48000)
        finder = find
        let made = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let b = list.first, let p = b.mData, b.mNumberChannels > 0 else { return }
            find.hear(UnsafeBufferPointer(start: p.assumingMemoryBound(to: Float.self), count: Int(b.mDataByteSize) / 4), stride: Int(b.mNumberChannels), until: CACurrentMediaTime())
        }
        guard made == noErr, AudioDeviceStart(device, proc) == noErr else { stop(); restUntil = CACurrentMediaTime() + 60; return }
        listening = true
    }

    func stop() {
        if device != kAudioObjectUnknown {
            if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        finder = nil
        listening = false
    }
}
