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
    /// 本次运行内确认无可用音源的歌曲（uniqueKey），列表里灰显+“暂无音源”标签
    @Published var failedKeys: Set<String> = []
    /// 非阻塞提示（自动跳过/切换平台），2.5 秒自动消失，不再弹阻塞 alert
    @Published var toast: String?
    private var toastTask: Task<Void, Never>?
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

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    /// fallbackTried：本首已试过跨平台兜底，避免循环；
    /// consecutiveSkips：连续自动跳过计数，上限 3 首防无限跳
    private func loadCurrent(fallbackTried: Bool = false,
                             consecutiveSkips: Int = 0) async {
        guard let song = current else { isLoading = false; return }
        guard let store,
              let plugin = store.plugins.first(where: { $0.id == song.sourceId }),
              let runtime = store.runtime(for: plugin) else {
            await handleFailure(song: song, fallbackTried: true,
                                consecutiveSkips: consecutiveSkips)
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        // 进度立刻归零并用新歌时长占位，避免旧歌时间继续走、加载完再跳
        currentTime = 0
        duration = song.duration ?? 0
        lyrics = []
        let resolveStart = Date()
        do {
            let (urlString, headers) = try await runtime.playURL(song: song, quality: quality)
            guard generation == loadGeneration else { return }
            try startPlayback(song: song, urlString: urlString, headers: headers,
                              store: store, runtime: runtime, generation: generation)
            store.recordHealth(pluginId: plugin.id, success: true,
                               responseMs: Date().timeIntervalSince(resolveStart) * 1000)
            failedKeys.remove(song.uniqueKey)
        } catch {
            guard generation == loadGeneration else { return }
            store.recordHealth(pluginId: plugin.id, success: false, error: error)
            if !fallbackTried,
               await crossPlatformFallback(song: song, plugin: plugin, runtime: runtime,
                                           store: store, generation: generation) {
                return
            }
            guard generation == loadGeneration else { return }
            await handleFailure(song: song, fallbackTried: fallbackTried,
                                consecutiveSkips: consecutiveSkips)
        }
    }

    private func startPlayback(song: Song, urlString: String, headers: [String: String],
                               store: SourceStore, runtime: SourceRuntime,
                               generation: Int) throws {
        guard let url = URL(string: urlString) else {
            throw SourceError.script("播放地址无效")
        }
        // 媒体首跳把关：禁止本机/局域网地址。AVPlayer 内部重定向与分片
        // 子请求不经过 URLSession 委托，无法逐跳校验（已知边界，见 SECURITY.md）。
        if let reason = NetworkGuard.validateMediaURL(url) {
            throw SourceError.script(reason)
        }
        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": headers
        ])
        avPlayer.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        avPlayer.play()
        isPlaying = true
        isLoading = false
        currentTime = 0
        duration = song.duration ?? 0
        store.addHistory(song)
        updateNowPlaying(song: song)
        Task { @MainActor in
            if let lrc = await runtime.lyric(song: song), generation == loadGeneration {
                lyrics = LRCParser.parse(lrc)
            }
        }
    }

    /// 跨平台兜底：wy 失败去 kw 搜同名同歌手（反之亦然），
    /// 用同一个 LX 音源取链。成功则替换队列当前项的元数据/封面并播放。
    private func crossPlatformFallback(song: Song, plugin: SourcePlugin,
                                       runtime: SourceRuntime, store: SourceStore,
                                       generation: Int) async -> Bool {
        guard plugin.isLX, let platform = song.platform,
              platform == "wy" || platform == "kw" else { return false }
        let other = platform == "wy" ? "kw" : "wy"
        let declared = runtime.lxSourceCodes
        if !declared.isEmpty, !declared.contains(other) { return false }
        guard let results = try? await PlatformSearch.search(
            platform: other, keyword: "\(song.title) \(song.artist)", plugin: plugin),
            generation == loadGeneration,
            let match = Self.bestMatch(for: song, in: results) else { return false }
        do {
            let (urlString, headers) = try await runtime.playURL(song: match, quality: quality)
            guard generation == loadGeneration, queue.indices.contains(index) else { return true }
            failedKeys.insert(song.uniqueKey)
            queue[index] = match
            duration = match.duration ?? 0
            try startPlayback(song: match, urlString: urlString, headers: headers,
                              store: store, runtime: runtime, generation: generation)
            store.recordHealth(pluginId: plugin.id, success: true)
            showToast("已切换到\(PlatformSearch.platformName(other))继续播放")
            return true
        } catch {
            store.recordHealth(pluginId: plugin.id, success: false, error: error)
            failedKeys.insert(match.uniqueKey)
            return false
        }
    }

    /// 标题归一化后相等/包含 + 歌手重叠才算同一首，时长接近加分
    static func bestMatch(for song: Song, in results: [Song]) -> Song? {
        func norm(_ t: String) -> String {
            t.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let title = norm(song.title)
        let artists = song.artist
            .components(separatedBy: CharacterSet(charactersIn: "、,/&· "))
            .map(norm).filter { !$0.isEmpty }
        var best: (song: Song, score: Int)?
        for r in results where (r.duration ?? 60) >= 60 {
            let rt = norm(r.title)
            var score = 0
            if rt == title { score += 100 }
            else if rt.contains(title) || title.contains(rt) { score += 60 }
            else { continue }
            let ra = norm(r.artist)
            if artists.contains(where: { ra.contains($0) || $0.contains(ra) }) {
                score += 40
            } else { continue }
            if let d = song.duration, let rd = r.duration {
                score -= min(30, Int(abs(d - rd)))
            }
            if best == nil || score > best!.score { best = (r, score) }
        }
        return best?.song
    }

    /// 兜底也失败：标记暂无音源，自动跳下一首（最多连跳 3 首），只弹 toast
    private func handleFailure(song: Song, fallbackTried: Bool,
                               consecutiveSkips: Int) async {
        failedKeys.insert(song.uniqueKey)
        isPlaying = false
        if queue.count > 1, consecutiveSkips < 3 {
            showToast("《\(song.title)》暂无可用音源，已为你跳过")
            index = nextIndex()
            await loadCurrent(consecutiveSkips: consecutiveSkips + 1)
        } else {
            isLoading = false
            showToast(consecutiveSkips >= 3
                ? "连续多首暂无可用音源，已停止"
                : "《\(song.title)》暂无可用音源")
        }
    }

    private func nextIndex() -> Int {
        if shuffle, queue.count > 1 {
            var n = index
            while n == index { n = Int.random(in: 0..<queue.count) }
            return n
        }
        return (index + 1) % queue.count
    }

    func toggle() {
        if isLoading { return }
        if isPlaying { avPlayer.pause() } else { avPlayer.play() }
        isPlaying.toggle()
        updateNowPlayingTime()
    }

    func next() {
        guard !queue.isEmpty else { return }
        index = nextIndex()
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
                // 走封面缓存的 https/公网校验（J1），不直连原始地址
                if let image = await CoverImageCache.shared.image(for: url) {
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
