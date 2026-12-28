import Accelerate
import AVFoundation

struct Song: Codable {
    var start: Double, end: Double, title = "", include = true
    var heard: [String]?                // the words, once listened to
    var suggestions: [Suggestion]?
    var track: Int?                     // its number on the record, when it comes from one
}

/// What is needed to find the songs, measured once per recording: one value per `hop` seconds.
struct Features {
    static let hop = 0.25
    var duration = 0.0
    var level: [Float] = []      // dB
    var flatness: [Float] = []   // log flatness within narrow bands: near 0 for applause and noise, lower with notes or voices
    var dips: [Float] = []       // share of 25 ms pieces much quieter than their surroundings: high in speech
    var peaks: [UInt8] = []      // waveform, 10 per second
}

enum Analysis {
    static let peaksPerSecond = 10

    static func measure(_ url: URL, progress: (Double) -> Void) throws -> Features {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate, hop = Int(rate * Features.hop), sub = max(1, hop / 10)
        guard file.length > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(hop * 40)) else {
            throw AppError("This file has no audio.")
        }
        var f = Features()
        let log2n = vDSP_Length(11), n = 1 << 11
        guard let fft = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { throw AppError("Out of memory") }
        defer { vDSP_destroy_fftsetup(fft) }
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        let lo = max(1, Int(150 * Double(n) / rate)), hi = min(n / 2 - 1, Int(4000 * Double(n) / rate))
        var pieces: [Float] = [], rawPeaks: [Float] = []
        var mono: [Float] = [], frames = 0
        let peakSize = Int(rate) / peaksPerSecond

        func block(_ x: UnsafePointer<Float>) {
            var rms: Float = 0
            vDSP_rmsqv(x, 1, &rms, vDSP_Length(hop))
            f.level.append(20 * log10(max(rms, 1e-6)))
            for i in 0..<10 { var r: Float = 0; vDSP_rmsqv(x + i * sub, 1, &r, vDSP_Length(sub)); pieces.append(r) }
            // Average several spectra: one alone is too uneven to tell noise from music.
            var power = [Float](repeating: 0, count: n / 2), mags = power, count = 0
            var re = [Float](repeating: 0, count: n / 2), im = re, w = [Float](repeating: 0, count: n)
            for at in stride(from: 0, through: hop - n, by: max(1, (hop - n) / 4)) {
                vDSP_vmul(x + at, 1, window, 1, &w, 1, vDSP_Length(n))
                re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
                    var z = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                    w.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &z, 1, vDSP_Length(n / 2)) }
                    vDSP_fft_zrip(fft, &z, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&z, 1, &mags, 1, vDSP_Length(n / 2))
                } }
                vDSP_vadd(power, 1, mags, 1, &power, 1, vDSP_Length(n / 2))
                count += 1
            }
            // Flatness inside narrow bands, so that only peaks (notes) count and not the overall tilt of the sound.
            var total: Float = 0, bands: Float = 0, k = lo
            while k < hi, count > 0 {
                let e = min(hi, max(k + 8, k * 5 / 4))
                var logs: Float = 0, sum: Float = 0
                for j in k..<e { logs += log(power[j] + 1e-9); sum += power[j] + 1e-9 }
                if e - k >= 8 { total += logs / Float(e - k) - log(sum / Float(e - k)); bands += 1 }
                k = e
            }
            if bands > 0 {
                f.flatness.append(total / bands)
            } else { f.flatness.append(0) }
        }

        while file.framePosition < file.length {
            // Some files announce more than they hold: use what can be read.
            do { try file.read(into: buf) } catch { if frames == 0 { throw error }; break }
            let got = Int(buf.frameLength), channels = Int(buf.format.channelCount)
            guard got > 0, let data = buf.floatChannelData else { break }
            var mix = [Float](repeating: 0, count: got)
            for c in 0..<channels { vDSP_vadd(mix, 1, data[c], 1, &mix, 1, vDSP_Length(got)) }
            var k = 1 / Float(channels)
            vDSP_vsmul(mix, 1, &k, &mix, 1, vDSP_Length(got))
            mono += mix; frames += got
            let ready = mono.count / hop
            mono.withUnsafeBufferPointer { p in for b in 0..<ready { block(p.baseAddress! + b * hop) } }
            mono.removeFirst(ready * hop)
            for s in stride(from: 0, to: got, by: peakSize) {
                var m: Float = 0
                mix.withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress! + s, 1, &m, vDSP_Length(min(peakSize, got - s))) }
                rawPeaks.append(m)
            }
            progress(Double(file.framePosition) / Double(file.length))
        }
        f.duration = Double(frames) / rate
        let top = max(rawPeaks.max() ?? 1, 1e-6)
        f.peaks = rawPeaks.map { UInt8(min(255, $0 / top * 255)) }
        // Quiet pieces, compared with the 3 seconds around them.
        let half = 60
        var sums = [Float](repeating: 0, count: pieces.count + 1)
        for i in pieces.indices { sums[i + 1] = sums[i] + pieces[i] }
        let low = pieces.indices.map { i -> Float in
            let a = max(0, i - half), b = min(pieces.count, i + half)
            return pieces[i] < 0.35 * (sums[b] - sums[a]) / Float(b - a) ? 1 : 0
        }
        var lows = [Float](repeating: 0, count: low.count + 1)
        for i in low.indices { lows[i + 1] = lows[i] + low[i] }
        f.dips = f.level.indices.map { i in
            let a = max(0, i * 10 + 5 - half), b = min(low.count, i * 10 + 5 + half)
            return (lows[b] - lows[a]) / Float(max(1, b - a))
        }
        return f
    }

    /// Songs = stretches that sound like music next to this recording's own typical level.
    /// `sensitivity` 0…1: higher finds shorter and louder pauses. Nothing is forced: a recording without pauses is one song.
    static func songs(_ f: Features, sensitivity: Double, minSong: Double) -> [Song] {
        let n = f.level.count
        guard n > 0 else { return [] }
        let s = Float(min(max(sensitivity, 0), 1))
        let sorted = f.level.sorted(), reference = sorted[min(n - 1, n * 3 / 4)], median = sorted[n / 2]
        let typical = f.level.indices.filter { f.level[$0] >= median }
        func middle(_ v: [Float]) -> Float { typical.map { v[$0] }.sorted()[typical.count / 2] }
        let dips = middle(f.dips)
        func part(_ x: Float) -> Float { min(1, max(0, x)) }
        let drop = 17 - 10 * s
        // Noise (applause) or speech are enough alone to mean "pause"; quietness is only a hint, as songs have quiet parts.
        let score = (0..<n).map { i -> Float in
            if f.level[i] < reference - 40 || f.level[i] < -85 { return -2 }
            let noise = part((f.flatness[i] + 0.32) / 0.12)   // applause measures about -0.1, even noisy music under -0.34
            let speech = part((f.dips[i] - max(0.1, dips + 0.08)) / 0.12)
            let quiet = part((reference - drop + 3 - f.level[i]) / 6)
            return 1 - 2.2 * noise - 1.7 * speech - (0.7 + 0.4 * s) * quiet
        }
        // Best sequence of music / not music, where every change has a cost.
        let cost: Float = 16 - 10 * s
        var a: Float = 0, b: Float = 0                      // best totals ending in music, in pause
        var from: [(Bool, Bool)] = []                       // did each come from music?
        for x in score {
            let am = a >= b - cost, bm = a - cost > b
            from.append((am, bm))
            (a, b) = ((am ? a : b - cost) + x, (bm ? a - cost : b) - x)
        }
        var music = [Bool](repeating: false, count: n), now = a >= b
        for i in stride(from: n - 1, through: 0, by: -1) { music[i] = now; now = now ? from[i].0 : from[i].1 }

        var runs: [(Int, Int)] = []
        for i in 0..<n where music[i] {
            if let l = runs.last, l.1 == i { runs[runs.count - 1].1 = i + 1 } else { runs.append((i, i + 1)) }
        }
        let minGap = Int(Double(6 - 4.5 * s) / Features.hop)
        runs = runs.reduce(into: []) { out, r in
            if let l = out.last, r.0 - l.1 < minGap { out[out.count - 1].1 = r.1 } else { out.append(r) }
        }
        let kept = runs.filter { Double($0.1 - $0.0) * Features.hop >= minSong }
        // A little air before the first note and after the last one, without touching the neighbour.
        return kept.enumerated().map { i, r in
            let before = i > 0 ? Double(kept[i - 1].1) * Features.hop : 0
            let after = i + 1 < kept.count ? Double(kept[i + 1].0) * Features.hop : f.duration
            let start = Double(r.0) * Features.hop, end = Double(r.1) * Features.hop
            return Song(start: max(start - 0.5, (before + start) / 2), end: min(end + 1.5, (end + after) / 2))
        }
    }
}
