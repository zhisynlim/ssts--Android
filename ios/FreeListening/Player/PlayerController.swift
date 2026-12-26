import Foundation
import AVFoundation
import MediaPlayer
import UIKit

enum SleepTimerMode: Equatable {
    case off
    case minutes(Int)
    case endOfEpisode
    case episodes(Int)
}

final class PlayerController: NSObject, ObservableObject {
    static let shared = PlayerController()

    private let library = LibraryStore.shared
    private let settings = SettingsStore.shared
    private let plugins = PluginManager.shared
    private let player = AVPlayer()

    @Published var book: Book?
    @Published var episodes: [Episode] = []
    @Published var index: Int = 0
    @Published var isPlaying = false
    @Published var isLoading = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var rate: Double = 1.0
    @Published var errorMessage: String?
    @Published var loadingStage: String = ""
    @Published var sleepMode: SleepTimerMode = .off
    @Published var sleepRemaining: Int = 0

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var lastSavedTime: Date = .distantPast
    private var sleepDeadline: Date?
    private var sleepEpisodesLeft: Int = 0
    private var isResolving = false
    private var loadGeneration: Int = 0
    private var bufferWatchdog: DispatchWorkItem?
    private var pendingSeek: Double?
    private var isSeeking = false
    /// 书签跳转时指定本集起始位置（一次性）
    private var startOverride: Double?
    private var artworkTask: URLSessionDataTask?
    private var artworkBookId: String?
    private var fadeTimer: Timer?

    private override init() {
        super.init()
        configureAudioSession()
        setupObservers()
        setupRemoteCommands()
    }

    // MARK: - 初始化

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
    }

    private func setupObservers() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.handleTick(time.seconds)
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.isLoading = false
                    self.loadingStage = ""
                    self.isPlaying = true
                case .paused:
                    if !self.isResolving {
                        self.isPlaying = false
                        if player.currentItem != nil { self.isLoading = false }
                    }
                case .waitingToPlayAtSpecifiedRate:
                    if player.currentItem != nil, !self.isResolving {
                        self.isLoading = true
                        self.loadingStage = "音频缓冲中…"
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            self?.resumePlayback()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            self?.pause()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            self?.toggle()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            self?.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            self?.previous()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event -> MPRemoteCommandHandlerStatus in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: e.positionTime)
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: settings.seekForward)]
        center.skipForwardCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self = self else { return .commandFailed }
            self.skip(by: self.settings.seekForward)
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: settings.seekBackward)]
        center.skipBackwardCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self = self else { return .commandFailed }
            self.skip(by: -self.settings.seekBackward)
            return .success
        }
    }

    // MARK: - 对外属性

    var currentEpisode: Episode? {
        guard index >= 0, index < episodes.count else { return nil }
        return episodes[index]
    }

    var currentBookSettings: BookPlaybackSettings {
        guard let book = book else { return BookPlaybackSettings() }
        return library.settings(for: book.id)
    }

    // MARK: - 播放入口

    func play(book: Book, episodes: [Episode], index: Int, resume: Bool = true) {
        guard index >= 0, index < episodes.count else { return }
        let sameEpisode = self.book?.id == book.id && self.index == index && player.currentItem != nil
        self.book = book
        self.episodes = episodes
        self.index = index
        self.startOverride = nil
        library.remember(book)
        let s = library.settings(for: book.id)
        rate = s.speed
        if sameEpisode {
            if !isPlaying { resumePlayback() }
            return
        }
        startLoadingEpisode(resume: resume)
    }

    private func startLoadingEpisode(resume: Bool) {
        guard let book = book, index >= 0, index < episodes.count else { return }
        let episode = episodes[index]
        loadGeneration += 1
        let gen = loadGeneration
        bufferWatchdog?.cancel()
        bufferWatchdog = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        player.pause()
        isResolving = true
        isLoading = true
        isPlaying = false
        loadingStage = "正在解析播放地址…"
        errorMessage = nil
        currentTime = 0
        duration = library.progress(bookId: book.id, episodeUrl: episode.url)?.duration ?? 0

        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            guard let self = self, self.loadGeneration == gen, self.isResolving else { return }
            self.loadGeneration += 1
            self.isResolving = false
            self.isLoading = false
            self.isPlaying = false
            self.loadingStage = ""
            self.errorMessage = "解析播放地址超时，请点重试（或换一集试试）"
        }

        plugins.resolveAudio(sourceId: book.sourceId, episodeUrl: episode.url) { [weak self] result in
            guard let self = self, self.loadGeneration == gen else { return }
            self.isResolving = false
            switch result {
            case .failure(let error):
                self.isLoading = false
                self.isPlaying = false
                self.loadingStage = ""
                self.errorMessage = "音频解析失败：" + error.localizedDescription
            case .success(let audio):
                self.loadingStage = "正在加载音频…"
                self.beginPlayback(audio: audio, episode: episode, resume: resume, generation: gen)
            }
        }
    }

    private func beginPlayback(audio: AudioResolve, episode: Episode, resume: Bool, generation: Int) {
        guard generation == loadGeneration else { return }
        guard let url = URL(string: audio.url) else {
            isLoading = false
            loadingStage = ""
            errorMessage = "音频地址无效"
            return
        }
        configureAudioSession()
        let s = currentBookSettings

        var headers = audio.headers
        func hasHeader(_ name: String) -> Bool {
            headers.keys.contains { $0.lowercased() == name.lowercased() }
        }
        if !hasHeader("User-Agent") { headers["User-Agent"] = PluginRuntime.mobileUA() }
        if !hasHeader("Referer"), let ref = PluginManager.shared.source(id: book?.sourceId ?? "")?.url, !ref.isEmpty {
            headers["Referer"] = ref
        }
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        if let oldEnd = endObserver {
            NotificationCenter.default.removeObserver(oldEnd)
            endObserver = nil
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.handleEpisodeEnd()
        }

        var startTime = 0.0
        if let saved = library.progress(bookId: book?.id ?? "", episodeUrl: episode.url), saved.position > 1 {
            if saved.duration > 0 && saved.position >= saved.duration - 1 {
                startTime = 0
            } else {
                startTime = saved.position
            }
        }
        if !resume { startTime = 0 }
        if let override = startOverride {
            startTime = max(0, override)
            startOverride = nil
        } else if s.skipIntroEnabled && s.introSeconds > 0 && startTime < s.introSeconds {
            startTime = s.introSeconds
        }
        pendingSeek = startTime > 0.5 ? startTime : nil
        currentTime = startTime
        duration = library.progress(bookId: book?.id ?? "", episodeUrl: episode.url)?.duration ?? 0
        rate = s.speed
        player.volume = Float(min(1, max(0, s.volume)))
        player.replaceCurrentItem(with: item)

        itemStatusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.bufferWatchdog?.cancel()
                    self.bufferWatchdog = nil
                    let itemDuration = item.duration.seconds
                    if itemDuration.isFinite && itemDuration > 0 { self.duration = itemDuration }
                    self.isLoading = false
                    self.loadingStage = ""
                    if let seekTarget = self.pendingSeek {
                        self.pendingSeek = nil
                        let cm = CMTime(seconds: seekTarget, preferredTimescale: 600)
                        self.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                            DispatchQueue.main.async {
                                guard let self = self, self.player.currentItem === item else { return }
                                self.player.playImmediately(atRate: Float(self.rate))
                                self.isPlaying = true
                                self.updateNowPlaying()
                            }
                        }
                    } else {
                        self.player.playImmediately(atRate: Float(self.rate))
                        self.isPlaying = true
                        self.updateNowPlaying()
                    }
                    self.updateNowPlaying()
                    self.plugins.notifyPlaybackState("playing")
                case .failed:
                    self.bufferWatchdog?.cancel()
                    self.bufferWatchdog = nil
                    self.isLoading = false
                    self.isPlaying = false
                    self.loadingStage = ""
                    self.errorMessage = item.error?.localizedDescription ?? "音频加载失败，请重试或换源"
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }
        updateNowPlaying()

        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self, generation == self.loadGeneration,
                  self.player.currentItem === item, self.isLoading else { return }
            self.isLoading = false
            self.isPlaying = false
            self.loadingStage = ""
            self.player.pause()
            self.errorMessage = "音频加载超时，请检查网络后点重试"
        }
        bufferWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: watchdog)
    }

    // MARK: - 控制

    func toggle() {
        if isPlaying { pause() } else { resumePlayback() }
    }

    func resumePlayback() {
        guard player.currentItem != nil, player.currentItem?.status != .failed else {
            if book != nil, !episodes.isEmpty { startLoadingEpisode(resume: true) }
            return
        }
        configureAudioSession()
        let current = player.currentTime().seconds
        if duration > 2 && current >= duration - 0.5 {
            seek(to: 0)
        }
        player.playImmediately(atRate: Float(rate))
        isPlaying = true
        updateNowPlaying()
        plugins.notifyPlaybackState("playing")
    }

    func pause() {
        player.pause()
        isPlaying = false
        saveProgressNow()
        updateNowPlaying()
        plugins.notifyPlaybackState("paused")
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(0, seconds), upper)
        currentTime = target
        isSeeking = true
        let cm = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                self?.isSeeking = false
                self?.saveProgressNow()
            }
        }
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func next() {
        guard !episodes.isEmpty else { return }
        startOverride = nil
        index = (index + 1) % episodes.count
        startLoadingEpisode(resume: true)
    }

    func previous() {
        if currentTime > 5 {
            seek(to: 0)
            return
        }
        guard !episodes.isEmpty else { return }
        startOverride = nil
        index = (index - 1 + episodes.count) % episodes.count
        startLoadingEpisode(resume: true)
    }

    func selectEpisode(at newIndex: Int, resume: Bool = true) {
        guard newIndex >= 0, newIndex < episodes.count else { return }
        startOverride = nil
        index = newIndex
        startLoadingEpisode(resume: resume)
    }

    /// 跳到某条书签对应的章节与位置。
    func jumpToBookmark(_ mark: Bookmark) {
        guard let book = book, book.id == mark.bookId else { return }
        if let idx = episodes.firstIndex(where: { $0.url == mark.episodeUrl }) {
            if idx == index, player.currentItem != nil {
                seek(to: mark.position)
                if !isPlaying { resumePlayback() }
            } else {
                startOverride = mark.position
                index = idx
                startLoadingEpisode(resume: false)
            }
        } else {
            seek(to: mark.position)
        }
    }

    /// 当前集加载失败后重试。
    func retry() {
        errorMessage = nil
        startLoadingEpisode(resume: true)
    }

    func setRate(_ newRate: Double) {
        rate = newRate
        if let book = book {
            library.updateSettings(bookId: book.id) { $0.speed = newRate }
        }
        if isPlaying {
            player.playImmediately(atRate: Float(newRate))
        }
        updateNowPlaying()
    }

    func setVolume(_ volume: Double) {
        let v = min(1, max(0, volume))
        player.volume = Float(v)
        if let book = book {
            library.updateSettings(bookId: book.id) { $0.volume = v }
        }
    }

    func setPlayMode(_ mode: PlayMode) {
        guard let book = book else { return }
        library.updateSettings(bookId: book.id) { $0.playMode = mode }
    }

    func cyclePlayMode() {
        let modes = PlayMode.allCases
        let current = currentBookSettings.playMode
        let idx = modes.firstIndex(of: current) ?? 0
        setPlayMode(modes[(idx + 1) % modes.count])
    }

    func stop() {
        loadGeneration += 1
        isResolving = false
        bufferWatchdog?.cancel()
        bufferWatchdog = nil
        loadingStage = ""
        fadeTimer?.invalidate()
        fadeTimer = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        isLoading = false
        book = nil
        episodes = []
        index = 0
        currentTime = 0
        duration = 0
        clearSleepTimer()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        plugins.notifyPlaybackState("stopped")
    }

    // MARK: - 定时关闭

    func setSleepTimer(_ mode: SleepTimerMode) {
        fadeTimer?.invalidate()
        fadeTimer = nil
        player.volume = Float(min(1, max(0, currentBookSettings.volume)))
        sleepMode = mode
        switch mode {
        case .off:
            sleepDeadline = nil
            sleepRemaining = 0
            sleepEpisodesLeft = 0
        case .minutes(let m):
            sleepDeadline = Date().addingTimeInterval(Double(m) * 60)
            sleepRemaining = m * 60
            sleepEpisodesLeft = 0
        case .endOfEpisode:
            sleepDeadline = nil
            sleepRemaining = 0
            sleepEpisodesLeft = 0
        case .episodes(let n):
            sleepDeadline = nil
            sleepEpisodesLeft = n
            sleepRemaining = n
        }
    }

    func clearSleepTimer() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        if book != nil {
            player.volume = Float(min(1, max(0, currentBookSettings.volume)))
        }
        sleepMode = .off
        sleepDeadline = nil
        sleepRemaining = 0
        sleepEpisodesLeft = 0
    }

    private func updateSleepCountdown() {
        if case .minutes = sleepMode, let deadline = sleepDeadline {
            let remain = Int(ceil(deadline.timeIntervalSinceNow))
            sleepRemaining = max(0, remain)
            if remain <= 0 {
                fadeOutAndPause()
            }
        }
    }

    private func fadeOutAndPause() {
        guard fadeTimer == nil else { return }
        let baseVolume = Float(min(1, max(0, currentBookSettings.volume)))
        let steps = 15
        var step = 0
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            step += 1
            let ratio = Float(max(0, steps - step)) / Float(steps)
            self.player.volume = baseVolume * ratio
            if step >= steps {
                timer.invalidate()
                self.fadeTimer = nil
                self.player.pause()
                self.isPlaying = false
                self.player.volume = baseVolume
                self.clearSleepTimer()
                self.saveProgressNow()
                self.updateNowPlaying()
            }
        }
    }

    // MARK: - 进度与自然结束

    private func handleTick(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        if !isSeeking { currentTime = seconds }
        let itemDuration = player.currentItem?.duration.seconds ?? 0
        if itemDuration.isFinite && itemDuration > 0 {
            duration = itemDuration
        }
        updateSleepCountdown()

        if let book = book {
            let s = library.settings(for: book.id)
            if s.skipOutroEnabled && s.outroSeconds > 0 && duration > 0 && seconds >= max(0, duration - s.outroSeconds) {
                handleEpisodeEnd()
                return
            }
        }
        if Date().timeIntervalSince(lastSavedTime) > 3 {
            saveProgressNow()
        }
    }

    private func handleEpisodeEnd() {
        guard let book = book, index >= 0, index < episodes.count else { return }
        let episode = episodes[index]
        library.updateProgress(bookId: book.id, episodeUrl: episode.url, episodeTitle: episode.title, position: duration, duration: duration)

        if sleepMode == .endOfEpisode {
            clearSleepTimer()
            player.pause()
            isPlaying = false
            updateNowPlaying()
            return
        }
        if case .episodes = sleepMode {
            sleepEpisodesLeft -= 1
            sleepRemaining = max(0, sleepEpisodesLeft)
            if sleepEpisodesLeft <= 0 {
                clearSleepTimer()
                player.pause()
                isPlaying = false
                updateNowPlaying()
                return
            }
        }

        let s = library.settings(for: book.id)
        startOverride = nil
        switch s.playMode {
        case .repeatOne:
            seek(to: 0)
            player.playImmediately(atRate: Float(rate))
        case .shuffle:
            guard episodes.count > 1 else {
                seek(to: 0)
                player.playImmediately(atRate: Float(rate))
                return
            }
            var nextIndex = Int.random(in: 0..<episodes.count)
            if nextIndex == index { nextIndex = (nextIndex + 1) % episodes.count }
            index = nextIndex
            startLoadingEpisode(resume: false)
        case .repeatAll:
            index = (index + 1) % episodes.count
            startLoadingEpisode(resume: false)
        case .sequential:
            if index + 1 < episodes.count && settings.autoPlayNext {
                index += 1
                startLoadingEpisode(resume: false)
            } else {
                player.pause()
                isPlaying = false
                updateNowPlaying()
            }
        }
    }

    private func saveProgressNow() {
        guard let book = book, index >= 0, index < episodes.count else { return }
        lastSavedTime = Date()
        library.updateProgress(bookId: book.id,
                               episodeUrl: episodes[index].url,
                               episodeTitle: episodes[index].title,
                               position: currentTime,
                               duration: duration)
    }

    // MARK: - 锁屏 / 控制中心

    private func updateNowPlaying() {
        guard let book = book, index >= 0, index < episodes.count else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        let episode = episodes[index]
        info[MPMediaItemPropertyTitle] = episode.title
        let artist = book.artist.isEmpty ? book.author : book.artist
        info[MPMediaItemPropertyArtist] = artist.isEmpty ? book.title : artist
        info[MPMediaItemPropertyAlbumTitle] = book.title
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? rate : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        loadArtwork(for: book)
    }

    private func loadArtwork(for book: Book) {
        if artworkBookId == book.id { return }
        artworkBookId = book.id
        artworkTask?.cancel()
        guard !book.coverUrl.isEmpty, let url = URL(string: book.coverUrl) else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
        let bookId = book.id
        artworkTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.artworkBookId == bookId else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
        artworkTask?.resume()
    }
}