import AVFoundation
import Combine
import MediaPlayer
import UIKit

enum PlaybackMode: String, CaseIterable, Hashable {
    case sequential
    case repeatAll
    case repeatOne
    case shuffle

    var title: String {
        switch self {
        case .sequential: "顺序播放"
        case .repeatAll: "列表循环"
        case .repeatOne: "单曲循环"
        case .shuffle: "随机播放"
        }
    }

    var systemImage: String {
        switch self {
        case .sequential: "arrow.right"
        case .repeatAll: "repeat"
        case .repeatOne: "repeat.1"
        case .shuffle: "shuffle"
        }
    }
}

@MainActor
final class PlayerController: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var isVideoPlaybackActive = false
    @Published private(set) var playbackMode: PlaybackMode
    @Published var queue: [Track] = []
    @Published private(set) var playbackError: String?
    @Published private(set) var sleepTimerEndDate: Date?
    @Published private(set) var volume: Float

    let player = AVPlayer()
    private weak var library: MusicLibrary?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var sleepTimerTask: Task<Void, Never>?
    private var countedTrackID: UUID?
    private var lastPersistedSecond = -1
    private static let playbackModeKey = "QuietMusic.playbackMode"
    private static let volumeKey = "QuietMusic.volume"
    private static let currentTrackKey = "QuietMusic.currentTrackID"
    private static let currentTimeKey = "QuietMusic.currentTime"
    private static let queueKey = "QuietMusic.queueIDs"
    private static let systemNowPlayingEnabledKey = "QuietMusic.systemNowPlayingEnabled"

    init() {
        playbackMode = PlaybackMode(
            rawValue: UserDefaults.standard.string(forKey: Self.playbackModeKey) ?? ""
        ) ?? .sequential
        volume = UserDefaults.standard.object(forKey: Self.volumeKey) as? Float ?? 1
        player.volume = volume
        configureAudioSession()
        configureRemoteCommands()
        observePlayback()
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        sleepTimerTask?.cancel()
    }

    func connect(to library: MusicLibrary) {
        self.library = library
        restorePlaybackState()
        updateRemoteCommandAvailability()
    }

    func play(_ track: Track, in tracks: [Track]? = nil) {
        guard !isVideoPlaybackActive, track.kind == .audio else { return }
        let url = Storage.mediaURL(for: track)
        guard FileManager.default.fileExists(atPath: url.path) else {
            playbackError = "找不到《\(track.title)》的本地文件，请在文件修复中重新关联。"
            return
        }
        if let tracks {
            queue = tracks.filter { $0.kind == .audio }
            persistQueue()
        }
        currentTrack = track
        countedTrackID = nil
        playbackError = nil
        lyrics = LyricsParser.load(for: track)
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        activateAudioSession()
        duration = track.duration
        player.play()
        isPlaying = true
        persistPlaybackState()
        updateNowPlaying()
    }

    func togglePlayback() {
        guard !isVideoPlaybackActive else { return }
        guard currentTrack != nil else {
            if let first = queue.first ?? library?.tracks.first(where: { $0.kind == .audio }) {
                play(first, in: queue.isEmpty ? library?.tracks : queue)
            }
            return
        }
        if isPlaying {
            pause()
            return
        } else {
            if duration > 0, currentTime >= duration - 0.2 {
                seek(to: 0)
            }
            activateAudioSession()
            player.play()
        }
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        deactivateAudioSession()
        updateNowPlaying()
        persistPlaybackState()
    }

    func prepareForDeletion(trackID: UUID) {
        queue.removeAll { $0.id == trackID }
        guard currentTrack?.id == trackID else { return }
        pause()
        player.replaceCurrentItem(with: nil)
        currentTrack = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        lyrics = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        persistPlaybackState()
        updateRemoteCommandAvailability()
    }

    func beginVideoPlayback() {
        pause()
        isVideoPlaybackActive = true
        activateAudioSession()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func endVideoPlayback() {
        isVideoPlaybackActive = false
        deactivateAudioSession()
    }

    func seek(to seconds: TimeInterval) {
        player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        currentTime = seconds
        updateNowPlaying()
        persistPlaybackState()
    }

    func skipForward(_ seconds: TimeInterval = 15) {
        seek(to: min(currentTime + seconds, duration))
    }

    func skipBackward(_ seconds: TimeInterval = 15) {
        seek(to: max(currentTime - seconds, 0))
    }

    func cyclePlaybackMode() {
        let modes = PlaybackMode.allCases
        let index = modes.firstIndex(of: playbackMode) ?? 0
        setPlaybackMode(modes[(index + 1) % modes.count])
    }

    func setPlaybackMode(_ mode: PlaybackMode) {
        playbackMode = mode
        UserDefaults.standard.set(playbackMode.rawValue, forKey: Self.playbackModeKey)
    }

    func enqueueNext(_ track: Track) {
        queue.removeAll { $0.id == track.id }
        if let currentTrack, let index = queue.firstIndex(where: { $0.id == currentTrack.id }) {
            queue.insert(track, at: min(index + 1, queue.count))
        } else {
            queue.insert(track, at: 0)
        }
        persistQueue()
        updateRemoteCommandAvailability()
    }

    func enqueue(_ track: Track) {
        guard !queue.contains(where: { $0.id == track.id }) else { return }
        queue.append(track)
        persistQueue()
        updateRemoteCommandAvailability()
    }

    func removeFromQueue(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where queue.indices.contains(index) {
            queue.remove(at: index)
        }
        persistQueue()
        updateRemoteCommandAvailability()
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().compactMap { queue.indices.contains($0) ? queue[$0] : nil }
        for index in source.sorted(by: >) where queue.indices.contains(index) {
            queue.remove(at: index)
        }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let insertion = min(max(destination - removedBeforeDestination, 0), queue.count)
        queue.insert(contentsOf: moving, at: insertion)
        persistQueue()
        updateRemoteCommandAvailability()
    }

    func clearQueue() {
        queue.removeAll()
        persistQueue()
        updateRemoteCommandAvailability()
    }

    func setVolume(_ value: Float) {
        volume = min(max(value, 0), 1)
        player.volume = volume
        UserDefaults.standard.set(volume, forKey: Self.volumeKey)
    }

    func setSystemNowPlayingEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.systemNowPlayingEnabledKey)
        if enabled {
            updateNowPlaying()
        } else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    func startSleepTimer(minutes: Int) {
        sleepTimerTask?.cancel()
        guard minutes > 0 else {
            sleepTimerEndDate = nil
            return
        }
        let endDate = Date().addingTimeInterval(Double(minutes * 60))
        sleepTimerEndDate = endDate
        sleepTimerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes * 60)))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.pause()
                self?.sleepTimerEndDate = nil
            }
        }
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerEndDate = nil
    }

    func clearPlaybackError() {
        playbackError = nil
    }

    func playNext() {
        advanceAfterTrackEnded(false)
    }

    private func advanceAfterTrackEnded(_ automatic: Bool) {
        guard !isVideoPlaybackActive else { return }
        guard let currentTrack else { return }
        let source = (queue.isEmpty ? (library?.tracks ?? []) : queue)
            .filter { $0.kind == .audio }
        guard
            let index = source.firstIndex(where: { $0.id == currentTrack.id }),
            !source.isEmpty
        else { return }

        if automatic, playbackMode == .repeatOne {
            play(currentTrack, in: source)
            return
        }
        if playbackMode == .shuffle {
            let choices = source.filter { $0.id != currentTrack.id }
            play(choices.randomElement() ?? currentTrack, in: source)
            return
        }
        if index + 1 < source.count {
            play(source[index + 1], in: source)
        } else if playbackMode == .repeatAll || playbackMode == .repeatOne {
            play(source[0], in: source)
        } else if automatic {
            player.pause()
            currentTime = duration
            isPlaying = false
            updateNowPlaying()
        }
    }

    func playPrevious() {
        guard !isVideoPlaybackActive else { return }
        guard let currentTrack else { return }
        let source = (queue.isEmpty ? (library?.tracks ?? []) : queue)
            .filter { $0.kind == .audio }
        guard
            let index = source.firstIndex(where: { $0.id == currentTrack.id }),
            !source.isEmpty
        else { return }
        if index > 0 {
            play(source[index - 1], in: source)
        } else if playbackMode == .repeatAll || playbackMode == .repeatOne {
            play(source[source.count - 1], in: source)
        }
    }

    func refreshCurrentTrack() {
        guard
            let id = currentTrack?.id,
            let refreshed = library?.track(withID: id)
        else { return }
        currentTrack = refreshed
        lyrics = LyricsParser.load(for: refreshed)
        updateNowPlaying()
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback,
                mode: .default,
                options: [.allowAirPlay]
            )
        } catch {
            print("Audio session error: \(error)")
        }
    }

    private func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session activation error: \(error)")
        }
    }

    private func deactivateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(
                false,
                options: .notifyOthersOnDeactivation
            )
        } catch {
            print("Audio session deactivation error: \(error)")
        }
    }

    private func observePlayback() {
        // 2 Hz is sufficient for the lyric highlight and progress display,
        // while avoiding unnecessary main-thread wakeups during playback.
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = max(0, time.seconds.isFinite ? time.seconds : 0)
                self.recordQualifiedPlayIfNeeded()
                let second = Int(self.currentTime)
                if second % 5 == 0, second != self.lastPersistedSecond {
                    self.lastPersistedSecond = second
                    self.persistPlaybackState()
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.advanceAfterTrackEnded(true) }
        }

        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self?.playbackError = error?.localizedDescription ?? "媒体播放失败，请检查文件是否损坏。"
                self?.pause()
            }
        }
    }

    private func recordQualifiedPlayIfNeeded() {
        guard
            let track = currentTrack,
            countedTrackID != track.id,
            duration > 0,
            currentTime >= min(30, duration * 0.5)
        else { return }
        currentTrack = library?.recordPlay(trackID: track.id) ?? track
        countedTrackID = track.id
        updateNowPlaying()
    }

    private func restorePlaybackState() {
        let defaults = UserDefaults.standard
        if
            let queueIDs = defaults.array(forKey: Self.queueKey) as? [String]
        {
            queue = queueIDs.compactMap(UUID.init(uuidString:)).compactMap { library?.track(withID: $0) }
        }
        guard
            let idString = defaults.string(forKey: Self.currentTrackKey),
            let id = UUID(uuidString: idString),
            let track = library?.track(withID: id),
            track.kind == .audio,
            FileManager.default.fileExists(atPath: Storage.mediaURL(for: track).path)
        else { return }
        currentTrack = track
        duration = track.duration
        currentTime = min(defaults.double(forKey: Self.currentTimeKey), max(track.duration, 0))
        lyrics = LyricsParser.load(for: track)
        player.replaceCurrentItem(with: AVPlayerItem(url: Storage.mediaURL(for: track)))
        player.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600))
        isPlaying = false
        updateNowPlaying()
    }

    private func persistPlaybackState() {
        let defaults = UserDefaults.standard
        defaults.set(currentTrack?.id.uuidString, forKey: Self.currentTrackKey)
        defaults.set(currentTime, forKey: Self.currentTimeKey)
        persistQueue()
    }

    private func persistQueue() {
        UserDefaults.standard.set(queue.map { $0.id.uuidString }, forKey: Self.queueKey)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPlaying else { return }
                self.togglePlayback()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.togglePlayback()
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateRemoteCommandAvailability() {
        let source = (queue.isEmpty ? (library?.tracks ?? []) : queue)
            .filter { $0.kind == .audio }
        let hasCurrentTrack = currentTrack != nil
        let currentIndex = currentTrack.flatMap { current in
            source.firstIndex(where: { $0.id == current.id })
        }
        let wrapsQueue = currentIndex != nil
            && source.count > 1
            && (playbackMode == .repeatAll || playbackMode == .repeatOne)
        let hasPrevious = (currentIndex.map { $0 > 0 } ?? false) || wrapsQueue
        let hasNext = (currentIndex.map { $0 + 1 < source.count } ?? !source.isEmpty) || wrapsQueue
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = hasCurrentTrack || !source.isEmpty
        center.pauseCommand.isEnabled = hasCurrentTrack
        center.previousTrackCommand.isEnabled = hasPrevious
        center.nextTrackCommand.isEnabled = hasNext
    }

    private func updateNowPlaying() {
        updateRemoteCommandAvailability()
        guard UserDefaults.standard.object(forKey: Self.systemNowPlayingEnabledKey) as? Bool ?? true else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        guard let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if
            let url = Storage.artworkURL(for: track),
            let image = UIImage(contentsOfFile: url.path)
        {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(
                boundsSize: image.size
            ) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
