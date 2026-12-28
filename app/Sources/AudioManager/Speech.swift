import AVFoundation
import CryptoKit
import whisper

/// Turns sung words into text on this Mac, with OpenAI's Whisper model (whisper.cpp). The model is downloaded once.
final class Speech: @unchecked Sendable {
    static let model = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")!
    static let modelHash = "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
    static let modelBytes = 574_041_195.0
    static let file: URL = Settings.shared.arg("--model").map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AudioManager/speech-model.bin")
    static var ready: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Downloads and checks the model. Blocking.
    static func download(cancelled: @escaping () -> Bool, progress: @escaping (Double) -> Void) throws {
        if ready { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let done = DispatchSemaphore(value: 0)
        var result: Result<Void, Error> = .failure(AppError("The download did not finish."))
        let task = URLSession.shared.downloadTask(with: model) { tmp, resp, err in
            defer { done.signal() }
            result = Result {
                if let err { throw err }
                guard let tmp, (resp as? HTTPURLResponse)?.statusCode == 200 else { throw AppError("The speech model could not be downloaded.") }
                let h = try FileHandle(forReadingFrom: tmp); defer { try? h.close() }
                var sha = SHA256()
                while let d = try h.read(upToCount: 8 << 20), !d.isEmpty { sha.update(data: d) }
                guard sha.finalize().map({ String(format: "%02x", $0) }).joined() == modelHash else { throw AppError("The speech model arrived damaged. Try again.") }
                try FileManager.default.moveItem(at: tmp, to: file)
            }
        }
        task.resume()
        while done.wait(timeout: .now() + 0.3) == .timedOut {
            if cancelled() { task.cancel() }
            progress(Double(task.countOfBytesReceived) / modelBytes)
        }
        try result.get()
    }

    private let context: OpaquePointer
    /// How many half minutes to hear before looking a song up, and how many more if it isn't recognised.
    #if arch(arm64)
    static let gpu = true, rounds = [8, 8]
    #else
    static let gpu = false, rounds = [4, 4]     // much slower on Intel processors
    #endif

    init() throws {
        whisper_log_set({ _, _, _ in }, nil)
        var p = whisper_context_default_params()
        p.use_gpu = Self.gpu
        guard let c = whisper_init_from_file_with_params(Self.file.path, p) else { throw AppError("The speech model could not be opened.") }
        context = c
    }
    deinit { whisper_free(context) }

    private final class Stop { let f: () -> Bool; init(_ f: @escaping () -> Bool) { self.f = f } }

    /// The words heard in one round of a song, line by line. Each 30 seconds is heard on its own: in one go, Whisper
    /// gets stuck after an instrumental part and repeats "Music" or "Thank you" to the end.
    func listen(_ url: URL, from: Double, to: Double, round: Int, cancelled: @escaping () -> Bool) throws -> [String] {
        let first = Self.rounds[..<round].reduce(0, +)
        var lines: [String] = []
        for i in first..<(first + Self.rounds[round]) {
            let at = from + 30 * Double(i)
            guard to - at > 2 else { break }
            for l in try transcribe(Self.samples(url, at, min(to, at + 30)), cancelled) where !Self.filler(l) && l != lines.last { lines.append(l) }
        }
        return lines
    }

    /// What Whisper writes when nobody is singing.
    private static func filler(_ line: String) -> Bool {
        let w = Titles.words(line).joined(separator: " ")
        return w.isEmpty || w.range(of: #"^((soft |upbeat |rock |guitar |piano |drum )?(music|applause|cheering|cheers and applause|solo)( playing)?( |$))+$|^thank you( very much| so much)?$|^thanks for watching|^music by |^subtitles? by |^sottotitoli|amara org"#, options: .regularExpression) != nil
    }

    private func transcribe(_ x: [Float], _ cancelled: @escaping () -> Bool) throws -> [String] {
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.print_progress = false; p.print_realtime = false; p.print_timestamps = false; p.print_special = false
        p.n_threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount / 2)))
        p.no_context = true         // a misheard line must not lead the next ones astray
        p.suppress_nst = true
        let stop = Stop(cancelled)
        p.abort_callback = { Unmanaged<Stop>.fromOpaque($0!).takeUnretainedValue().f() }
        p.abort_callback_user_data = Unmanaged.passUnretained(stop).toOpaque()
        let status = withExtendedLifetime(stop) {
            "auto".withCString { lang -> Int32 in
                p.language = lang
                return x.withUnsafeBufferPointer { whisper_full(context, p, $0.baseAddress, Int32($0.count)) }
            }
        }
        if cancelled() { throw CancellationError() }
        guard status == 0 else { throw AppError("The words could not be recognised.") }
        return (0..<whisper_full_n_segments(context)).compactMap { i in
            whisper_full_get_segment_text(context, i).map { String(cString: $0).trimmingCharacters(in: .whitespaces) }
        }.filter { !$0.isEmpty }
    }

    /// Part of a file as 16 kHz mono.
    private static func samples(_ url: URL, _ from: Double, _ to: Double) throws -> [Float] {
        let f = try AVAudioFile(forReading: url), rate = f.processingFormat.sampleRate
        let start = min(f.length, AVAudioFramePosition(from * rate)), n = min(f.length - start, AVAudioFramePosition((to - from) * rate))
        guard n > 0, let input = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)),
              let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let conv = AVAudioConverter(from: f.processingFormat, to: format),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(n) / rate * 16000) + 1024) else { throw AppError("Nothing to listen to.") }
        f.framePosition = start
        try f.read(into: input, frameCount: AVAudioFrameCount(n))
        var given = false, err: NSError?
        conv.convert(to: out, error: &err) { _, s in
            if given { s.pointee = .endOfStream; return nil }
            given = true; s.pointee = .haveData; return input
        }
        if let err { throw err }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}
