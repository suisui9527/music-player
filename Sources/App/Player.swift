import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class Player: ObservableObject {
    @Published var queue: [Song] = []
    @Published var index: Int = -1
    @Published var isPlaying = false
    /// 切歌解析播放地址期间为 true；画面（唱臂/旋转/播放键）按 visualPlaying 显示，不闪烁
    @Published var isLoading = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var lyrics: [LyricLine] = []
    @Published var quality: String = "320k"
    @Published var repeatOne = false
    @Published var shuffle = false
    @Published var errorMessage: String?
    /// CI 截图 mock 模式：冻结进度/歌词位置，时间观察器不打扰画面
    var mockFrozen = false

    private let avPlayer = AVPlayer()
    private var timeObserver: Any?
    weak var store: SourceStore?

    var current: Song? {
        queue.indices.contains(index) ? queue[index] : nil
    }

    /// 视觉播放状态：加载新歌期间保持“播放中”外观，真正暂停才停
    var visualPlaying: Bool { isPlaying || isLoading }

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, !self.isLoading, !self.mockFrozen else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let d = self.avPlayer.currentItem?.duration.seconds, d.isFinite {
                    self.duration = d
                }
                self.updateNowPlayingTime()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleEnded() }
        }
        setupRemoteCommands()
    }

    // MARK: - 播放控制

    func play(song: Song, in list: [Song]) {
        queue = list
        index = list.firstIndex(where: { $0.uniqueKey == song.uniqueKey }) ?? 0
        Task { await loadCurrent() }
    }

    private var loadGeneration = 0

    private func loadCurrent() async {
        guard let song = current, let store,
              let plugin = store.plugins.first(where: { $0.id == song.sourceId }),
              let runtime = store.runtime(for: plugin) else {
            errorMessage = "音源不存在或已被删除"
            isLoading = false
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        // 进度立刻归零并用新歌时长占位，避免旧歌时间继续走、加载完再跳
        currentTime = 0
        duration = song.duration ?? 0
        lyrics = []
        do {
            let (urlString, headers) = try await runtime.playURL(song: song, quality: quality)
            guard let url = URL(string: urlString) else {
                throw SourceError.script("播放地址无效")
            }
            let asset = AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": headers
            ])
            guard generation == loadGeneration else { return }
            avPlayer.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            avPlayer.play()
            isPlaying = true
            isLoading = false
            currentTime = 0
            duration = song.duration ?? 0
            store.addHistory(song)
            updateNowPlaying(song: song)
            if let lrc = await runtime.lyric(song: song), generation == loadGeneration {
                lyrics = LRCParser.parse(lrc)
            }
        } catch {
            guard generation == loadGeneration else { return }
            errorMessage = "\(song.title)：\(error.localizedDescription)"
            isPlaying = false
            isLoading = false
        }
    }

    func toggle() {
        if isLoading { return }
        if isPlaying { avPlayer.pause() } else { avPlayer.play() }
        isPlaying.toggle()
        updateNowPlayingTime()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if shuffle, queue.count > 1 {
            var n = index
            while n == index { n = Int.random(in: 0..<queue.count) }
            index = n
        } else {
            index = (index + 1) % queue.count
        }
        Task { await loadCurrent() }
    }

    /// force=true 时跳过“播过 3 秒先回开头”（下滑切歌手势用，明确要上一曲）
    func previous(force: Bool = false) {
        guard !queue.isEmpty else { return }
        if !force, currentTime > 3 {
            seek(to: 0); return
        }
        index = (index - 1 + queue.count) % queue.count
        Task { await loadCurrent() }
    }

    func seek(to seconds: Double) {
        avPlayer.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        currentTime = seconds
    }

    private func handleEnded() {
        if repeatOne {
            seek(to: 0)
            avPlayer.play()
            isPlaying = true
        } else {
            next()
        }
    }

    var currentLyricIndex: Int {
        var idx = -1
        for (i, line) in lyrics.enumerated() {
            if line.time <= currentTime { idx = i } else { break }
        }
        return idx
    }

    // MARK: - 锁屏 / 控制中心

    private func updateNowPlaying(song: Song) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0,
        ]
        if let album = song.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let d = song.duration { info[MPMediaItemPropertyPlaybackDuration] = d }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if let cover = song.cover, let url = URL(string: cover) {
            Task.detached {
                if let (data, _) = try? await URLSession.shared.data(from: url),
                   let image = UIImage(data: data) {
                    let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    await MainActor.run {
                        var current = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                        current[MPMediaItemPropertyArtwork] = artwork
                        MPNowPlayingInfoCenter.default().nowPlayingInfo = current
                    }
                }
            }
        }
    }

    private func updateNowPlayingTime() {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                Task { @MainActor in self?.seek(to: e.positionTime) }
            }
            return .success
        }
    }
}
