import AVFoundation

/// Writes one part of a recording as a new file. The original is only read.
enum Export {
    /// The extension a part gets when it keeps the original's format.
    static func sameFormat(_ url: URL) -> String {
        let e = url.pathExtension.lowercased()
        return ["m4b": "m4a", "aac": "m4a", "aifc": "aiff", "aif": "aiff", "caf": "wav", "qta": "m4a"][e] ?? e
    }

    static func write(_ source: URL, from: Double, to: Double, into dest: URL, tags: Tags) throws {
        let input = source.pathExtension.lowercased(), output = dest.pathExtension
        do {
            switch output {
            case "mp3": try mp3(source, from, to, dest, tags)
            case "m4a": try m4a(source, from, to, dest, tags, copy: ["m4a", "m4b", "aac", "qta"].contains(input))
            default:
                try pcm(source, from, to, dest)
                if output == "flac" { try tags.addToFLAC(dest) } else { try tags.append(to: dest, aiff: output == "aiff") }
            }
        } catch { try? FileManager.default.removeItem(at: dest); throw error }
    }

    /// WAV, AIFF and FLAC: the same samples, at the same rate and depth.
    private static func pcm(_ source: URL, _ from: Double, _ to: Double, _ dest: URL) throws {
        let f = try AVAudioFile(forReading: source)
        let src = f.fileFormat.streamDescription.pointee, rate = f.processingFormat.sampleRate
        var s: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: Int(src.mChannelsPerFrame)]
        if dest.pathExtension == "flac" {
            s[AVFormatIDKey] = kAudioFormatFLAC
            // FLAC keeps its depth in the format flags (1: 16 bit, 2: 20, 3: 24, 4: 32).
            s[AVEncoderBitDepthHintKey] = [1: 16, 2: 20, 3: 24, 4: 32][src.mFormatFlags] ?? 24
        } else {
            let pcm = src.mFormatID == kAudioFormatLinearPCM
            s[AVFormatIDKey] = kAudioFormatLinearPCM
            s[AVLinearPCMBitDepthKey] = pcm ? Int(src.mBitsPerChannel) : 24
            s[AVLinearPCMIsFloatKey] = pcm && src.mFormatFlags & kAudioFormatFlagIsFloat != 0
            s[AVLinearPCMIsBigEndianKey] = dest.pathExtension == "aiff"
        }
        // Doubles hold every integer and 32-bit float sample exactly.
        let common: AVAudioCommonFormat = dest.pathExtension == "flac" ? .pcmFormatInt32 : .pcmFormatFloat64
        let input = try AVAudioFile(forReading: source, commonFormat: common, interleaved: false)
        let out = try AVAudioFile(forWriting: dest, settings: s, commonFormat: common, interleaved: false)
        let start = AVAudioFramePosition(from * rate), end = min(input.length, AVAudioFramePosition(to * rate))
        input.framePosition = min(start, input.length)
        guard end > start, let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 1 << 16) else { throw AppError("Nothing to write") }
        while input.framePosition < end {
            try input.read(into: buf, frameCount: AVAudioFrameCount(min(1 << 16, end - input.framePosition)))
            if buf.frameLength == 0 { break }
            try out.write(from: buf)
        }
    }

    private static func m4a(_ source: URL, _ from: Double, _ to: Double, _ dest: URL, _ tags: Tags, copy: Bool) throws {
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
    private static func mp3(_ source: URL, _ from: Double, _ to: Double, _ dest: URL, _ tags: Tags) throws {
        let d = try Data(contentsOf: source, options: .alwaysMapped)
        try d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            var at = 0, time = 0.0, first: Int?, last = 0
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
                at += f.size; time += f.seconds; last = min(at, p.count)
            }
            guard let first, last > first else { throw AppError("No MP3 audio in this part.") }
            guard FileManager.default.createFile(atPath: dest.path, contents: tags.id3) else { throw AppError("Can't write \(dest.lastPathComponent)") }
            let h = try FileHandle(forWritingTo: dest)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: d[first..<last])
        }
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
