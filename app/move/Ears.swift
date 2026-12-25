import AppKit
import CoreAudio

/// Finds the beat in sound. It keeps only a few seconds of loudness numbers, never the sound itself.
final class BeatFinder {
    struct Beat { var bpm = 0.0, sure = 0.0, loud = 0.0, bass = 0.0, last = 0.0 }      // last: time of a recent beat
    private let hop: Int, rate: Double
    private var n = 0, low = 0.0, low2 = 0.0, eLow = 0.0, eAll = 0.0, eHigh = 0.0, prev = 0.0
    private var pLow = 0.0, pHigh = 0.0
    private var flux: [Double] = [], level: [Double] = [], bassy: [Double] = []
    private var endTime = 0.0
    private let lock = NSLock()
    var hopRate: Double { rate / Double(hop) }

    init(rate r: Double) { rate = r; hop = max(1, Int(r / 100)) }

    /// Mono samples, with the time their last one was heard.
    func hear(_ x: UnsafeBufferPointer<Float>, stride s: Int = 1, until t: Double) {
        let a = 1 - exp(-2 * Double.pi * 140 / rate)
        lock.lock()
        defer { lock.unlock() }
        var i = 0
        while i < x.count {
            let v = Double(x[i])
            low += a * (v - low)
            low2 += a * (low - low2)
            eLow += low2 * low2
            eAll += v * v
            let d = v - prev
            prev = v
            eHigh += d * d
            n += 1
            if n == hop {
                let l = log(1 + 900 * (eLow / Double(hop)).squareRoot()), h = log(1 + 300 * (eHigh / Double(hop)).squareRoot())
                flux.append(max(0, l - pLow) * 1.6 + max(0, h - pHigh))
                level.append((eAll / Double(hop)).squareRoot())
                bassy.append(eAll > 1e-12 ? min(1, eLow / eAll) : 0)
                pLow = l; pHigh = h; eLow = 0; eAll = 0; eHigh = 0; n = 0
            }
            i += s
        }
        let keep = Int(hopRate * 7)
        if flux.count > keep { let k = flux.count - keep; flux.removeFirst(k); level.removeFirst(k); bassy.removeFirst(k) }
        endTime = t
    }

    func find() -> Beat {
        lock.lock()
        let f0 = flux, lv = level, bs = bassy, end = endTime
        lock.unlock()
        var b = Beat()
        guard !lv.isEmpty else { return b }
        let recent = lv.suffix(Int(hopRate * 2))
        b.loud = (recent.map { $0 * $0 }.reduce(0, +) / Double(recent.count)).squareRoot()
        b.bass = bs.suffix(Int(hopRate * 3)).reduce(0, +) / Double(min(bs.count, Int(hopRate * 3)))
        guard f0.count > Int(hopRate * 4), b.loud > 0.002 else { return b }
        // Smooth a little, take away the average, and compare the rhythm with itself later on.
        let c = f0.count, mean = f0.reduce(0, +) / Double(c)
        var f = [Double](repeating: 0, count: c)
        for i in 0..<c { f[i] = 0.25 * f0[max(0, i - 1)] + 0.5 * f0[i] + 0.25 * f0[min(c - 1, i + 1)] - mean }
        let zero = f.map { $0 * $0 }.reduce(0, +) / Double(c)
        guard zero > 1e-6 else { return b }
        func same(_ lag: Int) -> Double { var s = 0.0; for i in lag..<c { s += f[i] * f[i - lag] }; return s / Double(c - lag) / zero }
        let lo = Int(hopRate * 60 / 185), hi = Int(hopRate * 60 / 58)
        var r = [Double](repeating: 0, count: hi * 2 + 3)
        for l in (lo - 1)..<min(r.count, c / 2 + c / 4) { r[l] = same(l) }
        var best = 0.0, at = 0
        for l in lo...hi {
            let bpm = 60 * hopRate / Double(l), taste = exp(-0.5 * pow(log2(bpm / 108) / 0.75, 2))
            let s = (r[l] + 0.5 * max(r[2 * l], max(r[2 * l - 1], r[2 * l + 1]))) * taste
            if s > best { best = s; at = l }
        }
        guard at > lo - 1, at > 0 else { return b }
        // Sharpen the tempo from the position of a later repeat.
        var lag = Double(at)
        if 2 * at + 1 < r.count {
            let m = (max(1, 2 * at - 1)...(2 * at + 1)).max { r[$0] < r[$1] }!
            let p = r[m - 1], q = r[m], z = m + 1 < r.count ? r[m + 1] : q, den = p - 2 * q + z
            lag = (Double(m) + (abs(den) > 1e-9 ? max(-0.5, min(0.5, 0.5 * (p - z) / den)) : 0)) / 2
        }
        b.bpm = 60 * hopRate / lag
        b.sure = max(0, min(1, 0.5 * r[at] + 0.5 * max(r[2 * at], max(r[2 * at - 1], r[2 * at + 1]))))
        // Where in that repeat do the hits land?
        var top = -1.0, shift = 0
        for o in 0..<at {
            var s = 0.0, x = Double(c - 1 - o), w = 1.0
            while x >= 0 { s += f0[Int(x.rounded())] * w; x -= lag; w *= 0.93 }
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
        if !listening { if now > restUntil { start(); quietSince = now }; return }
        guard let b = finder?.find() else { return }
        if b.loud > 0.002 { quietSince = now }
        if now - quietSince > 25 { stop(); restUntil = now + 45; onBeat?(.init()); return }      // something is open but silent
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
