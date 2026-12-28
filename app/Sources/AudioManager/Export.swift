import AVFoundation

/// Volume at the two ends of a song: straight lines from silence and back to it. Fades longer than the song are shortened.
struct Fade {
    let start: Double, end: Double, rise: Double, fall: Double
    init(from: Double, to: Double, rise: Double, fall: Double) {
        let k = min(1, (to - from) / max(rise + fall, 0.001))
        (start, end, self.rise, self.fall) = (from, to, max(0, rise) * k, max(0, fall) * k)
    }
    var none: Bool { rise <= 0 && fall <= 0 }
    /// 0…1 at a time in the recording.
    func gain(_ t: Double) -> Double {
        max(0, min(1, rise > 0 ? (t - start) / rise : 1, fall > 0 ? (end - t) / fall : 1))
    }
}

/// Writes one part of a recording as a new file. The original is only read.
enum Export {
    /// The extension a part gets when it keeps the original's format.
    static func sameFormat(_ url: URL) -> String {
        let e = url.pathExtension.lowercased()
        return ["m4b": "m4a", "aac": "m4a", "aifc": "aiff", "aif": "aiff", "caf": "wav", "qta": "m4a"][e] ?? e
    }

    static func write(_ source: URL, from: Double, to: Double, into dest: URL, tags: Tags, fadeIn: Double = 0, fadeOut: Double = 0) throws {
        let input = source.pathExtension.lowercased(), output = dest.pathExtension
        let fade = Fade(from: from, to: to, rise: fadeIn, fall: fadeOut)
        do {
            switch output {
            case "mp3": try mp3(source, from, to, dest, tags, fade)
            case "m4a" where !fade.none && ["m4a", "m4b", "aac", "qta"].contains(input):
                // Copied AAC can't change volume, and encoding it again would lose quality: keep the decoded sound in Apple Lossless.
                let whole = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
                defer { try? FileManager.default.removeItem(at: whole) }
                try pcm(source, from, to, whole, fade)
                let f = try AVAudioFile(forReading: whole), length = Double(f.length) / f.processingFormat.sampleRate
                try m4a(whole, 0, length, dest, tags, Fade(from: 0, to: length, rise: 0, fall: 0), copy: true)
            case "m4a": try m4a(source, from, to, dest, tags, fade, copy: ["m4a", "m4b", "aac", "qta"].contains(input))
            default:
                try pcm(source, from, to, dest, fade)
                if output == "flac" { try tags.addToFLAC(dest) } else { try tags.append(to: dest, aiff: output == "aiff") }
            }
        } catch { try? FileManager.default.removeItem(at: dest); throw error }
    }

    /// WAV, AIFF, FLAC and Apple Lossless: the same samples (except in a fade), at the same rate and depth.
    private static func pcm(_ source: URL, _ from: Double, _ to: Double, _ dest: URL, _ fade: Fade) throws {
        let f = try AVAudioFile(forReading: source)
        let src = f.fileFormat.streamDescription.pointee, rate = f.processingFormat.sampleRate
        var s: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: Int(src.mChannelsPerFrame)]
        let packed = ["flac", "m4a"].contains(dest.pathExtension), depth: Int
        if packed {
            s[AVFormatIDKey] = dest.pathExtension == "flac" ? kAudioFormatFLAC : kAudioFormatAppleLossless
            // FLAC and Apple Lossless keep their depth in the format flags (1: 16 bit, 2: 20, 3: 24, 4: 32).
            let lossless = [kAudioFormatFLAC, kAudioFormatAppleLossless].contains(src.mFormatID)
            depth = lossless ? [1: 16, 2: 20, 3: 24, 4: 32][src.mFormatFlags] ?? 24 : 24
            s[AVEncoderBitDepthHintKey] = depth
        } else {
            let pcm = src.mFormatID == kAudioFormatLinearPCM
            s[AVFormatIDKey] = kAudioFormatLinearPCM
            depth = pcm ? Int(src.mBitsPerChannel) : 24
            s[AVLinearPCMBitDepthKey] = depth
            s[AVLinearPCMIsFloatKey] = pcm && src.mFormatFlags & kAudioFormatFlagIsFloat != 0
            s[AVLinearPCMIsBigEndianKey] = dest.pathExtension == "aiff"
        }
        // Doubles hold every integer and 32-bit float sample exactly.
        let common: AVAudioCommonFormat = packed ? .pcmFormatInt32 : .pcmFormatFloat64
        let input = try AVAudioFile(forReading: source, commonFormat: common, interleaved: false)
        let out = try AVAudioFile(forWriting: dest, settings: s, commonFormat: common, interleaved: false)
        let start = AVAudioFramePosition(from * rate), end = min(input.length, AVAudioFramePosition(to * rate))
        input.framePosition = min(start, input.length)
        guard end > start, let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 1 << 16) else { throw AppError("Nothing to write") }
        while input.framePosition < end {
            let first = input.framePosition
            try input.read(into: buf, frameCount: AVAudioFrameCount(min(1 << 16, end - input.framePosition)))
            if buf.frameLength == 0 { break }
            if !fade.none {
                // A little noise (dither) keeps the quiet end of a 16-bit fade smooth.
                let step = depth <= 16 ? pow(2, Double((packed ? 32 : 1) - depth)) : 0
                for i in 0..<Int(buf.frameLength) {
                    let g = fade.gain(Double(first + Int64(i)) / rate)
                    if g == 1 { continue }
                    for c in 0..<Int(buf.format.channelCount) {
                        let dither = step > 0 && g > 0 ? (Double.random(in: 0..<1) - Double.random(in: 0..<1)) * step : 0
                        if common == .pcmFormatInt32 {
                            let p = buf.int32ChannelData![c]; p[i] = Int32(max(-2147483648, min(2147483647, (Double(p[i]) * g + dither).rounded())))
                        } else {
                            let p = buf.audioBufferList.pointee.mNumberBuffers > UInt32(c) ? UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList)[c].mData : nil
                            if let p = p?.assumingMemoryBound(to: Double.self) { p[i] = p[i] * g + dither }
                        }
                    }
                }
            }
            try out.write(from: buf)
        }
    }

    private static func m4a(_ source: URL, _ from: Double, _ to: Double, _ dest: URL, _ tags: Tags, _ fade: Fade, copy: Bool) throws {
        let file = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var asset: AVAsset = file, copy = copy
        if source.pathExtension.lowercased() == "qta" {
            // Voice Memos: a stereo track, often with a spatial one (off by default) and data tracks. Only the first is wanted.
            let tracks = file.tracks(withMediaType: .audio)
            let c = AVMutableComposition()
            guard let t = tracks.first(where: \.isEnabled) ?? tracks.first,
                  let into = c.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw AppError("This file has no audio.") }
            try into.insertTimeRange(t.timeRange, of: t, at: .zero)
            asset = c
            copy = (t.formatDescriptions as! [CMFormatDescription]).allSatisfy { [kAudioFormatMPEG4AAC, kAudioFormatAppleLossless].contains(CMFormatDescriptionGetMediaSubType($0)) }
        }
        guard let x = AVAssetExportSession(asset: asset, presetName: copy ? AVAssetExportPresetPassthrough : AVAssetExportPresetAppleM4A) else {
            throw AppError("macOS can't convert this file to M4A.")
        }
        x.outputURL = dest; x.outputFileType = .m4a
        x.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48000), end: CMTime(seconds: to, preferredTimescale: 48000))
        if !fade.none {
            let mix = AVMutableAudioMix(), at = { (s: Double) in CMTime(seconds: s, preferredTimescale: 48000) }
            mix.inputParameters = asset.tracks(withMediaType: .audio).map { t in
                let p = AVMutableAudioMixInputParameters(track: t)
                // Silent outside the song too: the converter starts a little early, and that would be heard as a click.
                if fade.rise > 0 { p.setVolume(0, at: .zero); p.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: at(fade.start), end: at(fade.start + fade.rise))) }
                if fade.fall > 0 { p.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: at(fade.end - fade.fall), end: at(fade.end))); p.setVolume(0, at: at(fade.end)) }
                return p
            }
            x.audioMix = mix
        }
        var trkn = Data(count: 8); trkn[3] = UInt8(min(255, tags.track)); trkn[5] = UInt8(min(255, tags.of))
        x.metadata = [(AVMetadataIdentifier.iTunesMetadataSongName, tags.title), (.iTunesMetadataArtist, tags.artist), (.iTunesMetadataAlbum, tags.album)]
            .filter { !$0.1.isEmpty }.map { id, v in
                let m = AVMutableMetadataItem(); m.identifier = id; m.value = v as NSString; m.extendedLanguageTag = "und"; return m
            }
        let n = AVMutableMetadataItem(); n.identifier = .iTunesMetadataTrackNumber; n.value = trkn as NSData
        n.dataType = kCMMetadataBaseDataType_RawData as String
        x.metadata?.append(n)
        let done = DispatchSemaphore(value: 0)
        x.exportAsynchronously { done.signal() }
        done.wait()
        guard x.status == .completed else { throw x.error ?? AppError("The export failed.") }
    }

    /// MP3: whole frames are copied (cuts land within 1/40 s), so nothing is encoded again.
    /// Fades change the volume number stored in each frame, in steps of 1.5 dB.
    private static func mp3(_ source: URL, _ from: Double, _ to: Double, _ dest: URL, _ tags: Tags, _ fade: Fade) throws {
        let d = try Data(contentsOf: source, options: .alwaysMapped)
        try d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            var at = 0, time = 0.0, first: Int?, last = 0, faded: [(at: Int, time: Double, seconds: Double)] = []
            if p.count > 10, p[0] == 0x49, p[1] == 0x44, p[2] == 0x33 {
                at = 10 + (Int(p[6]) << 21 | Int(p[7]) << 14 | Int(p[8]) << 7 | Int(p[9])) + (p[5] & 0x10 != 0 ? 10 : 0)
            }
            var seen = 0
            while at + 4 <= p.count, time < to {
                guard let f = frame(p, at) else { at += 1; continue }
                // Not in step (a stray match in damaged data) unless another frame follows.
                guard at + f.size >= p.count - 4 || frame(p, at + f.size) != nil else { at += 1; continue }
                seen += 1
                if seen == 1, isInfo(p, at, f.size) { at += f.size; continue }   // the original's length table
                if first == nil, time + f.seconds > from { first = at }
                if first != nil, min(fade.gain(time), fade.gain(time + f.seconds)) < 1 { faded.append((at, time, f.seconds)) }
                at += f.size; time += f.seconds; last = min(at, p.count)
            }
            guard let first, last > first else { throw AppError("No MP3 audio in this part.") }
            guard FileManager.default.createFile(atPath: dest.path, contents: tags.id3) else { throw AppError("Can't write \(dest.lastPathComponent)") }
            let h = try FileHandle(forWritingTo: dest)
            defer { try? h.close() }
            try h.seekToEnd()
            if faded.isEmpty { try h.write(contentsOf: d[first..<last]); return }
            var part = [UInt8](d[first..<last])
            for f in faded { turnDown(&part, f.at - first, f.time, f.seconds, fade) }
            try h.write(contentsOf: Data(part))
        }
    }

    /// Lowers `global_gain` (8 bits, a quarter of a doubling per step) for each granule and channel of the frame at `i`.
    private static func turnDown(_ b: inout [UInt8], _ i: Int, _ time: Double, _ seconds: Double, _ fade: Fade) {
        let v1 = b[i + 1] >> 3 & 3 == 3, mono = b[i + 3] >> 6 == 3, checked = b[i + 1] & 1 == 0
        let channels = mono ? 1 : 2, granules = v1 ? 2 : 1, side = i + (checked ? 6 : 4), size = v1 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        guard side + size <= b.count else { return }
        let head = v1 ? (mono ? 18 : 20) : (mono ? 9 : 10), each = v1 ? 59 : 63
        for g in 0..<granules {
            let gain = fade.gain(time + seconds * (Double(g) + 0.5) / Double(granules))
            let steps = gain > 0 ? Int((-4 * log2(gain)).rounded()) : 255
            for c in 0..<channels {
                let bit = head + (g * channels + c) * each + 21, k = side + bit / 8, shift = 8 - bit % 8
                let word = Int(b[k]) << 8 | Int(b[k + 1])
                let new = word & ~(0xFF << shift) | max(0, (word >> shift & 0xFF) - steps) << shift
                b[k] = UInt8(new >> 8); b[k + 1] = UInt8(new & 0xFF)
            }
        }
        guard checked else { return }
        var crc = 0xFFFF
        for x in [b[i + 2], b[i + 3]] + b[side..<side + size] {
            crc ^= Int(x) << 8
            for _ in 0..<8 { crc = (crc & 0x8000 != 0 ? crc << 1 ^ 0x8005 : crc << 1) & 0xFFFF }
        }
        b[i + 4] = UInt8(crc >> 8); b[i + 5] = UInt8(crc & 0xFF)
    }

    private static func isInfo(_ p: UnsafeRawBufferPointer, _ at: Int, _ size: Int) -> Bool {
        let head = Data(p[at..<min(p.count, at + min(size, 64))])
        return ["Xing", "Info", "VBRI"].contains { head.range(of: Data($0.utf8)) != nil }
    }

    private static func frame(_ p: UnsafeRawBufferPointer, _ i: Int) -> (size: Int, seconds: Double)? {
        guard i >= 0, i + 4 <= p.count, p[i] == 0xFF, p[i + 1] & 0xE0 == 0xE0 else { return nil }
        let version = p[i + 1] >> 3 & 3, layer = p[i + 1] >> 1 & 3, b = Int(p[i + 2] >> 4), r = Int(p[i + 2] >> 2 & 3)
        guard version != 1, layer == 1, b > 0, b < 15, r < 3 else { return nil }
        let v1 = version == 3
        let kbps = (v1 ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160])[b]
        let rate = [44100, 48000, 32000][r] / (v1 ? 1 : version == 2 ? 2 : 4), samples = v1 ? 1152 : 576
        return (samples / 8 * kbps * 1000 / rate + Int(p[i + 2] >> 1 & 1), Double(samples) / Double(rate))
    }
}
