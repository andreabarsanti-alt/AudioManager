import AVFoundation
import MediaPlayer

/// Queue and playback. Main thread only.
final class Player: NSObject, AVAudioPlayerDelegate {
    enum Repeat: String { case off, all, one }
    struct Item { let key: Int; let id: String }

    private let library: Library
    private var audio: AVAudioPlayer?
    private var queue: [Item] = []      // in playing order
    private var unshuffled: [Item] = [] // as it was added
    private var index = -1
    private var nextKey = 1
    private var rev = 0
    private var shuffle = false
    private var repeatMode = Repeat.off
    private var error: String?
    private var volume: Float = Float(Settings.shared.get("volume", 0.8))
    private let muted = CommandLine.arguments.contains("--mute")

    init(library: Library) {
        self.library = library
        super.init()
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ f: @escaping (Player) -> Void) {
            cmd.addTarget { [weak self] _ in
                DispatchQueue.main.async { if let self { f(self) } }
                return .success
            }
        }
        on(c.playCommand) { $0.play() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.seek(t) }
            return .success
        }
    }

    private var current: Item? { queue.indices.contains(index) ? queue[index] : nil }

    // MARK: transport

    func play() {
        if let audio { audio.play(); publish() } else if !queue.isEmpty { start(max(index, 0)) }
    }
    func pause() { audio?.pause(); publish() }
    func toggle() { audio?.isPlaying == true ? pause() : play() }
    func seek(_ t: Double) {
        guard let audio, t.isFinite else { return }
        audio.currentTime = min(max(0, t), max(0, audio.duration - 0.05))
        publish()
    }
    func next() {
        if index + 1 < queue.count { start(index + 1) }
        else if repeatMode == .all, !queue.isEmpty { start(0) }
        else { stop() }
    }
    /// Back to the start of the song, or to the previous one within its first 3 seconds.
    func previous() {
        if let audio, audio.currentTime > 3 || index <= 0 { seek(0) } else if index > 0 { start(index - 1) }
    }

    private func stop() { audio?.stop(); audio = nil; publish() }

    /// Plays the item at `i`; files that can't be played are skipped, with a message.
    private func start(_ i: Int) {
        audio?.stop(); audio = nil; error = nil
        for j in i..<max(i, queue.count) {
            index = j
            do {
                guard let url = library.url(queue[j].id) else { throw AppError("The file is no longer in the library.") }
                let a = try AVAudioPlayer(contentsOf: url)
                a.delegate = self
                a.volume = muted ? 0 : volume
                guard a.play() else { throw AppError("macOS could not play this file.") }
                audio = a
                break
            } catch {
                self.error = "Skipped \(library.track(queue[j].id)?.title ?? "a missing file"): \(error.localizedDescription)"
            }
        }
        publish()
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) {
        DispatchQueue.main.async { [self] in
            guard p === audio else { return }
            repeatMode == .one ? start(index) : next()
        }
    }

    // MARK: queue

    private func items(_ ids: [String]) -> [Item] {
        ids.filter { library.url($0) != nil }.map { nextKey += 1; return Item(key: nextKey, id: $0) }
    }

    func playList(_ ids: [String], startAt id: String?) {
        let new = items(ids)
        guard !new.isEmpty else { return }
        unshuffled = new; queue = new; rev += 1
        var first = new.firstIndex { $0.id == id } ?? 0
        if shuffle {
            if id == nil { first = Int.random(in: new.indices) }
            let head = queue.remove(at: first)
            queue = [head] + queue.shuffled()
            first = 0
        }
        start(first)
    }
    func enqueue(_ ids: [String], next: Bool) {
        let new = items(ids)
        queue.insert(contentsOf: new, at: next ? min(index + 1, queue.count) : queue.count)
        let at = next ? current.flatMap { c in unshuffled.firstIndex { $0.key == c.key } }.map { $0 + 1 } : nil
        unshuffled.insert(contentsOf: new, at: at ?? unshuffled.count)
        rev += 1
    }
    func jump(_ key: Int) { if let i = queue.firstIndex(where: { $0.key == key }) { start(i) } }
    func remove(_ key: Int) {
        guard let i = queue.firstIndex(where: { $0.key == key }) else { return }
        let wasCurrent = i == index, playing = audio?.isPlaying == true
        queue.remove(at: i); unshuffled.removeAll { $0.key == key }; rev += 1
        if i < index { index -= 1 }
        if wasCurrent {
            stop()
            if i < queue.count { if playing { start(i) } } else { index = queue.count - 1 }
        }
    }
    /// Puts an item in front of another one, or last. What is playing goes on. While shuffled, the order from before is kept.
    func move(_ key: Int, before other: Int?) {
        guard key != other, queue.contains(where: { $0.key == key }), other == nil || queue.contains(where: { $0.key == other }) else { return }
        let playing = current?.key
        func moved(_ list: [Item]) -> [Item] {
            var list = list
            guard let i = list.firstIndex(where: { $0.key == key }) else { return list }
            let item = list.remove(at: i)
            list.insert(item, at: other.flatMap { o in list.firstIndex { $0.key == o } } ?? list.count)
            return list
        }
        queue = moved(queue); if !shuffle { unshuffled = moved(unshuffled) }
        index = queue.firstIndex { $0.key == playing } ?? index
        rev += 1
    }
    func clear() { queue = []; unshuffled = []; index = -1; rev += 1; stop() }

    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on; rev += 1
        let c = current
        if on {
            let rest = queue.filter { $0.key != c?.key }.shuffled()
            queue = (c.map { [$0] } ?? []) + rest
        } else { queue = unshuffled }
        index = c.flatMap { c in queue.firstIndex { $0.key == c.key } } ?? -1
    }
    func setRepeat(_ mode: String) { repeatMode = Repeat(rawValue: mode) ?? .off }
    func setVolume(_ v: Double) {
        guard v.isFinite else { return }
        volume = Float(min(max(0, v), 1))
        audio?.volume = muted ? 0 : volume
        Settings.shared.set("volume", Double(volume))
    }

    // MARK: what the pages see

    struct State: Encodable {
        var playing: Bool, position: Double, duration: Double, volume: Float
        var shuffle: Bool, `repeat`: String
        var key: Int?, track: Track?, error: String?
        var queueRev: Int, queueLength: Int, libraryRev: Int, scanning: Bool, read: Int, toRead: Int
    }
    var state: State {
        let l = library.status
        return State(playing: audio?.isPlaying ?? false, position: audio?.currentTime ?? 0, duration: audio?.duration ?? 0,
                     volume: volume, shuffle: shuffle, repeat: repeatMode.rawValue, key: current?.key,
                     track: current.flatMap { library.track($0.id) }, error: error,
                     queueRev: rev, queueLength: queue.count, libraryRev: l.rev, scanning: l.scanning, read: l.read, toRead: l.toRead)
    }
    struct QueueEntry: Encodable { var key: Int; var track: Track }
    var queueEntries: [QueueEntry] {
        let byId = Dictionary(library.all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return queue.compactMap { i in (byId[i.id] ?? library.track(i.id)).map { QueueEntry(key: i.key, track: $0) } }
    }

    /// Now Playing in Control Center, and the keyboard's media keys.
    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard let audio, let t = current.flatMap({ library.track($0.id) }) else {
            center.nowPlayingInfo = nil; center.playbackState = .stopped; return
        }
        center.nowPlayingInfo = [MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: t.artist,
                                 MPMediaItemPropertyAlbumTitle: t.album, MPMediaItemPropertyPlaybackDuration: audio.duration,
                                 MPNowPlayingInfoPropertyElapsedPlaybackTime: audio.currentTime,
                                 MPNowPlayingInfoPropertyPlaybackRate: audio.isPlaying ? 1.0 : 0.0]
        center.playbackState = audio.isPlaying ? .playing : .paused
    }
}
