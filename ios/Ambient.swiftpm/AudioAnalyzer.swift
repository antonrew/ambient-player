import Accelerate
import AVFoundation
import QuartzCore

/// What the visuals read every frame. All values are 0...1 unless noted.
struct AudioSnapshot {
    var bands = [Float](repeating: 0, count: AudioAnalyzer.bandCount)  // low → high
    var level: Float = 0
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var brightness: Float = 0.4            // spectral centroid: dark/warm → bright/airy
    var lastBeat: CFTimeInterval = 0       // CACurrentMediaTime of the last detected beat
    var beatStrength: Float = 0
    var bpm: Float = 0                     // 0 = not known yet
    var silentSince: CFTimeInterval? = nil // nil while music is heard
}

/// Turns microphone buffers into spectrum bands, loudness, beats and tempo.
/// `process` runs on the audio tap thread; `snapshot()` can be called from anywhere.
final class AudioAnalyzer {
    static let bandCount = 32
    static let fftSize = 2048
    private static let log2n: vDSP_Length = 11
    private let hop = 1024

    private let setup: FFTSetup
    private let window: [Float]
    private var ring: [Float] = []
    private var sampleRate: Double = 0
    private var bandRanges: [Range<Int>] = []
    private var bandFreqs: [Float] = []
    private var bassIdx: [Int] = [], midIdx: [Int] = [], trebleIdx: [Int] = []
    private var prevBandDB: [Float] = []
    private var fluxHistory: [Float] = []
    private var intervals: [Double] = []
    private var lastBeatTime: CFTimeInterval = 0
    private var peakDB: Float = -50
    private var quietFrames = 0
    private var loudFrames = 0
    private var work = AudioSnapshot()

    private let lock = NSLock()
    private var published = AudioSnapshot()
    private var gain: Float = 1
    private var silentFlag = true

    init() {
        setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))!
        var w = [Float](repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&w, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        window = w
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    // MARK: thread-safe accessors

    func setGain(_ g: Float) {
        lock.lock(); gain = max(0.25, min(3, g)); lock.unlock()
    }

    var isSilent: Bool {
        lock.lock(); defer { lock.unlock() }
        return silentFlag
    }

    func snapshot() -> AudioSnapshot {
        lock.lock(); defer { lock.unlock() }
        return published
    }

    // MARK: processing

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let sr = buffer.format.sampleRate
        if sr != sampleRate { configure(sampleRate: sr) }

        lock.lock(); let g = gain; lock.unlock()

        let n = Int(buffer.frameLength)
        ring.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: n))
        let now = CACurrentMediaTime()
        while ring.count >= Self.fftSize {
            let frameTime = now - Double(ring.count - Self.fftSize) / sampleRate
            analyze(Array(ring[0..<Self.fftSize]), time: frameTime, gain: g)
            ring.removeFirst(hop)
        }

        lock.lock()
        published = work
        silentFlag = work.silentSince != nil
        lock.unlock()
    }

    private func configure(sampleRate sr: Double) {
        sampleRate = sr
        let binHz = Float(sr) / Float(Self.fftSize)
        let lo: Float = 40
        let hi: Float = min(14_000, Float(sr) / 2 * 0.95)
        let maxBin = Self.fftSize / 2
        bandRanges = []
        bandFreqs = []
        var last = 1
        for i in 0..<Self.bandCount {
            let f0 = lo * powf(hi / lo, Float(i) / Float(Self.bandCount))
            let f1 = lo * powf(hi / lo, Float(i + 1) / Float(Self.bandCount))
            let a = min(maxBin - 1, max(last, Int(f0 / binHz)))
            let b = min(maxBin, max(a + 1, Int(f1 / binHz)))
            bandRanges.append(a..<b)
            bandFreqs.append(sqrtf(f0 * f1))
            last = b
        }
        bassIdx = bandFreqs.indices.filter { bandFreqs[$0] < 160 }
        midIdx = bandFreqs.indices.filter { bandFreqs[$0] >= 160 && bandFreqs[$0] < 2_000 }
        trebleIdx = bandFreqs.indices.filter { bandFreqs[$0] >= 2_000 }
        prevBandDB = [Float](repeating: -100, count: Self.bandCount)
        ring.removeAll(keepingCapacity: true)
    }

    private func analyze(_ frame: [Float], time: CFTimeInterval, gain: Float) {
        let n = Self.fftSize, half = n / 2

        // Loudness of the raw signal, used for silence detection.
        var rms: Float = 0
        vDSP_rmsqv(frame, 1, &rms, vDSP_Length(n))
        let rmsDB = 20 * log10f(rms + 1e-9)

        // Power spectrum.
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(frame, 1, window, 1, &windowed, 1, vDSP_Length(n))
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        power[0] = 0

        // Log-spaced bands, tilted +3 dB/octave so treble isn't always dwarfed by bass.
        var bandDB = [Float](repeating: -120, count: Self.bandCount)
        var totalP: Float = 0, weightedF: Float = 0
        for (i, r) in bandRanges.enumerated() {
            var sum: Float = 0
            for k in r { sum += power[k] }
            totalP += sum
            weightedF += sum * bandFreqs[i]
            bandDB[i] = 10 * log10f(sum / Float(r.count) + 1e-12) + 3 * log2f(max(1, bandFreqs[i] / 200))
        }

        // Silence with hysteresis: ~1.5 s of quiet to go silent, a few frames of sound to wake.
        let threshold = -52 - 6 * log2f(gain)
        if rmsDB < threshold { quietFrames += 1; loudFrames = 0 } else { loudFrames += 1; quietFrames = 0 }
        if work.silentSince == nil, quietFrames > 70 { work.silentSince = time }
        if work.silentSince != nil, loudFrames > 3 { work.silentSince = nil }
        let silent = work.silentSince != nil

        // Automatic gain: normalise against a slowly falling peak.
        let frameMax = bandDB.max() ?? -120
        if frameMax > peakDB { peakDB = frameMax } else { peakDB = max(-90, peakDB - 0.03) }
        let range: Float = 48
        var values = [Float](repeating: 0, count: Self.bandCount)
        for i in 0..<Self.bandCount {
            let v = max(0, min(1, (bandDB[i] - (peakDB - range)) / range))
            values[i] = silent ? 0 : min(1, powf(v, 1.8) * gain)
        }

        // Smoothing: fast attack, slow release.
        for i in 0..<Self.bandCount {
            let cur = work.bands[i], tgt = values[i]
            work.bands[i] = cur + (tgt - cur) * (tgt > cur ? 0.55 : 0.12)
        }
        let levelNow = values.reduce(0, +) / Float(values.count)
        work.level += (levelNow - work.level) * (levelNow > work.level ? 0.4 : 0.08)
        work.bass = mean(work.bands, bassIdx)
        work.mid = mean(work.bands, midIdx)
        work.treble = mean(work.bands, trebleIdx)
        if !silent, totalP > 0 {
            let centroid = weightedF / totalP
            let b = max(0, min(1, log2f(max(centroid, 200) / 200) / log2f(40)))
            work.brightness += (b - work.brightness) * 0.02
        }

        // Beats: spectral flux against an adaptive threshold, bass weighted double.
        var flux: Float = 0
        for i in 0..<Self.bandCount {
            let d = bandDB[i] - prevBandDB[i]
            if d > 0 { flux += d * (bandFreqs[i] < 200 ? 2 : 1) }
        }
        prevBandDB = bandDB
        fluxHistory.append(flux)
        if fluxHistory.count > 43 { fluxHistory.removeFirst() }
        let m = fluxHistory.reduce(0, +) / Float(fluxHistory.count)
        let variance = fluxHistory.reduce(Float(0)) { $0 + ($1 - m) * ($1 - m) } / Float(fluxHistory.count)
        let sd = sqrtf(variance)

        if !silent, fluxHistory.count >= 20, flux > m + 1.5 * sd, flux > 6, time - lastBeatTime > 0.27 {
            let interval = time - lastBeatTime
            if interval < 1.6 {
                intervals.append(interval)
                if intervals.count > 24 { intervals.removeFirst() }
            }
            lastBeatTime = time
            work.lastBeat = time
            work.beatStrength = min(1, (flux - m) / (3 * sd + 1e-3))
            if intervals.count >= 6 {
                let sorted = intervals.sorted()
                var bpm = Float(60 / sorted[sorted.count / 2])
                while bpm < 75 { bpm *= 2 }
                while bpm > 170 { bpm /= 2 }
                work.bpm = work.bpm == 0 ? bpm : work.bpm + (bpm - work.bpm) * 0.2
            }
        }
        if silent {
            intervals.removeAll()
            work.bpm = 0
        }
    }

    private func mean(_ values: [Float], _ idx: [Int]) -> Float {
        guard !idx.isEmpty else { return 0 }
        var s: Float = 0
        for i in idx { s += values[i] }
        return s / Float(idx.count)
    }
}
