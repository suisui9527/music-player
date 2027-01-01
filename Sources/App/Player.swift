import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// 全局统一的播放展示状态（DESIGN-REVIEW3 §5.2 P0-2）：
/// 优先级 加载/缓冲 > 暂无音源 > 正在播放 > 已暂停。
/// 歌曲行、迷你条、播放页、队列共用这一处判定，失败永远不显示成已暂停，
/// 状态词只在副标题出现一次，播放键只朗读下一步动作。
enum PlaybackDisplayState: Equatable {
    case loading
    case unavailable
    case playing
    case paused

    /// 副标题里的状态词（当前状态）
    var label: String {
        switch self {
        case .loading: return "加载中"
        case .unavailable: return "暂无音源"
        case .playing: return "正在播放"
        case .paused: return "已暂停"
        }
    }

    /// 播放键的无障碍标签（下一步动作；解析中不可操作只报状态，
    /// 缓冲时可暂停就朗读“暂停”）
    var playButtonLabel: String {
        switch self {
        case .loading: return "加载中"
        case .unavailable: return "重试播放"
        case .playing: return "暂停"
        case .paused: return "播放"
        }
    }

    /// 播放键图标（加载中用转圈，不取此值）
    var playButtonSymbol: String {
        switch self {
        case .loading, .paused: return "play.fill"
        case .unavailable: return "arrow.clockwise"
        case .playing: return "pause.fill"
        }
    }
}

@MainActor
final class Player: ObservableObject {
    @Published var queue: [Song] = []
    @Published var index: Int = -1
    @Published var isPlaying = false
    /// 切歌解析播放地址期间为 true；画面（唱臂/旋转/播放键）按 visualPlaying 显示，不闪烁
    @Published var isLoading = false
    /// AVPlayer 缓冲等待中（timeControlStatus == waiting）：与解析加载同属「加载中」，
    /// 不把缓冲误报成已暂停（DESIGN-REVIEW3 §5.2 P0-2）
    @Published var isBuffering = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var lyrics: [LyricLine] = []
    /// 歌词请求中（切歌后到歌词返回前）：界面显示加载中，不提前下「暂无歌词」结论
    @Published var lyricsLoading = false
    /// 歌词状态：只有脚本明确返回空歌词才算确认无词；
    /// 请求失败 / 无歌词方法 / 格式不明一律是「暂未获取到歌词」
    enum LyricState { case unknown, loading, emptyConfirmed, available }
    @Published var lyricState: LyricState = .unknown
    @Published var quality: String =
        UserDefaults.standard.string(forKey: "defaultQuality") ?? "320k"
    @Published var repeatOne = false
    @Published var shuffle = false
    /// 本次运行内确认无可用音源的歌曲（uniqueKey），列表里灰显+“暂无音源”标签
    @Published var failedKeys: Set<String> = []
    /// 非阻塞提示（自动跳过/继续播放），2.5 秒自动消失，不再弹阻塞 alert
    @Published var toast: String?
    /// toast 上的操作按钮（如「撤销」），5 秒内可点
    @Published var toastActionLabel: String?
    private var toastAction: (() -> Void)?
    private var toastTask: Task<Void, Never>?
    /// 睡眠定时结束时间 / 剩余秒数（播放页倒计时显示）
    @Published var sleepEndsAt: Date?
    @Published var sleepRemaining: Double = 0
    private var sleepTask: Task<Void, Never>?
    /// CI 截图 mock 模式：冻结进度/歌词位置，时间观察器不打扰画面
    var mockFrozen = false

    // MARK: - 下 5 首预加载缓存（只缓存链接/歌词/封面，不存音频文件）
    private struct PreloadEntry {
        let urlString: String
        let headers: [String: String]
        let lyrics: [LyricLine]
        /// 预取歌词的原始返回：nil = 未取到（未知），"" = 明确空，
        /// 与直取同一标准判定 emptyConfirmed（DESIGN-REVIEW5 §5.1.2）
        let lyricRaw: String?
        let quality: String
        let sourceId: String
        let expiresAt: Date
    }
    private var preloadCache: [String: PreloadEntry] = [:]
    private var preloadTask: Task<Void, Never>?
    private var preloadGeneration = 0

    private let avPlayer = AVPlayer()
    private var timeObserver: Any?
    private var timeControlObservation: NSKeyValueObservation?
    weak var store: SourceStore?

    var current: Song? {
        queue.indices.contains(index) ? queue[index] : nil
    }

    /// 视觉播放状态：只有真正播放才转盘/抬唱臂；解析加载、缓冲等待
    /// 都不转，避免切歌等待或缓冲时用户以为已在播（DESIGN-REVIEW5 §5.1.2）
    var visualPlaying: Bool { isPlaying && !isBuffering && !isLoading }

    /// 当前曲的统一展示状态：加载/缓冲优先，其次失败（暂无音源），
    /// 再次播放，最后才是已暂停。停在失败曲目时 isPlaying=false，
    /// 但这里先命中 unavailable，不会拼出「已暂停」。
    var currentDisplayState: PlaybackDisplayState {
        if isLoading || isBuffering { return .loading }
        if let current, failedKeys.contains(current.uniqueKey) { return .unavailable }
        return isPlaying ? .playing : .paused
    }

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
        // 媒体装入后失败（解码/网络中断等）：写入失败态，不保留播放意图
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleMediaFailure(note.object as? AVPlayerItem)
            }
        }
        // 缓冲判定：等待播放即「加载中」；手动暂停时状态为 paused，不误报
        timeControlObservation = avPlayer.observe(\.timeControlStatus,
                                                  options: [.new]) { [weak self] player, _ in
            let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor in self?.isBuffering = waiting }
        }
        setupRemoteCommands()
    }

    // MARK: - 播放控制

    func play(song: Song, in list: [Song]) {
        cancelPreload(keepKeys: Set(list.map(\.uniqueKey)))
        queue = list
        index = list.firstIndex(where: { $0.uniqueKey == song.uniqueKey }) ?? 0
        Task { await loadCurrent() }
    }

    private var loadGeneration = 0

    func showToast(_ text: String) {
        presentToast(text, actionLabel: nil, action: nil, seconds: 2.5)
    }

    /// 带操作按钮的 toast（如删除后「撤销」），默认停留 5 秒
    func showToast(_ text: String, actionLabel: String,
                   action: @escaping () -> Void) {
        presentToast(text, actionLabel: actionLabel, action: action, seconds: 5)
    }

    private func presentToast(_ text: String, actionLabel: String?,
                              action: (() -> Void)?, seconds: Double) {
        toast = text
        toastActionLabel = actionLabel
        toastAction = action
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled {
                toast = nil
                toastActionLabel = nil
                toastAction = nil
            }
        }
    }

    func performToastAction() {
        let action = toastAction
        toastTask?.cancel()
        toast = nil
        toastActionLabel = nil
        toastAction = nil
        action?()
    }

    /// fallbackTried：本首已试过跨平台兜底，避免循环；
    /// consecutiveSkips：连续自动跳过计数，上限 3 首防无限跳
    private func loadCurrent(fallbackTried: Bool = false,
                             consecutiveSkips: Int = 0,
                             resumeAt: Double = 0,
                             autoplay: Bool = true) async {
        guard let song = current else { isLoading = false; lyricsLoading = false; return }
        // 新曲选中即归属新曲：先递增代次、清旧词旧进度、置歌词加载中，
        // 再进失败处理——旧词绝不留在新歌名下（DESIGN-REVIEW4 §5.1.2）。
        // 切歌起点即停旧声、停转盘：旧曲的时间/唱片/播放意图不带到等待期。
        loadGeneration += 1
        let generation = loadGeneration
        avPlayer.pause()
        isPlaying = false
        isBuffering = false
        isLoading = true
        currentTime = resumeAt
        duration = song.duration ?? 0
        lyrics = []
        lyricState = .loading
        lyricsLoading = true
        guard let store,
              let plugin = store.plugins.first(where: { $0.id == song.sourceId }),
              let runtime = store.runtime(for: plugin) else {
            await handleFailure(song: song, fallbackTried: true,
                                consecutiveSkips: consecutiveSkips)
            return
        }
        // 进度立刻归零并用新歌时长占位，避免旧歌时间继续走、加载完再跳
        // （音质重取时保留原进度显示，不跳回 0）
        // 预加载命中：直接用缓存链接/歌词，不再等解析
        if let hit = preloadCache[song.uniqueKey],
           hit.expiresAt > Date(), hit.quality == quality,
           hit.sourceId == song.sourceId {
            preloadCache.removeValue(forKey: song.uniqueKey)
            do {
                try startPlayback(song: song, urlString: hit.urlString,
                                  headers: hit.headers, store: store,
                                  runtime: runtime, generation: generation,
                                  resumeAt: resumeAt, autoplay: autoplay,
                                  prefetchedLyrics: hit.lyrics,
                                  prefetchedLyricRaw: hit.lyricRaw)
                failedKeys.remove(song.uniqueKey)
                return
            } catch {
                // 缓存链接失效则落到正常解析流程
            }
        }
        let resolveStart = Date()
        do {
            let (urlString, headers) = try await runtime.playURL(song: song, quality: quality)
            guard generation == loadGeneration else { return }
            try startPlayback(song: song, urlString: urlString, headers: headers,
                              store: store, runtime: runtime, generation: generation,
                              resumeAt: resumeAt, autoplay: autoplay)
            store.recordHealth(pluginId: plugin.id, success: true,
                               responseMs: Date().timeIntervalSince(resolveStart) * 1000)
            failedKeys.remove(song.uniqueKey)
        } catch {
            guard generation == loadGeneration else { return }
            store.recordHealth(pluginId: plugin.id, success: false, error: error)
            if !fallbackTried,
               await crossPlatformFallback(song: song, plugin: plugin, runtime: runtime,
                                           store: store, generation: generation,
                                           resumeAt: resumeAt, autoplay: autoplay) {
                return
            }
            guard generation == loadGeneration else { return }
            await handleFailure(song: song, fallbackTried: fallbackTried,
                                consecutiveSkips: consecutiveSkips)
        }
    }

    /// 歌词状态判定（预取与直取同一标准）：只有脚本明确返回空字符串
    /// 才算确认无词；取不到 / 无歌词方法 / 有内容但解析不出行一律未知。
    static func lyricState(forRaw raw: String?, parsed: [LyricLine]) -> LyricState {
        guard let raw else { return .unknown }
        if parsed.isEmpty {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .emptyConfirmed : .unknown
        }
        return .available
    }

    private func startPlayback(song: Song, urlString: String, headers: [String: String],
                               store: SourceStore, runtime: SourceRuntime,
                               generation: Int, resumeAt: Double = 0,
                               autoplay: Bool = true,
                               prefetchedLyrics: [LyricLine]? = nil,
                               prefetchedLyricRaw: String? = nil) throws {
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
        avPlayer.volume = 1
        if resumeAt > 0 {
            avPlayer.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600),
                          toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if autoplay { avPlayer.play() }
        isPlaying = autoplay
        isLoading = false
        // 刚起播先按缓冲显示「加载中」，timeControlStatus 转 playing 后自动解除；
        // 不自动播放（暂停中切音质）则不是缓冲
        isBuffering = autoplay
        currentTime = resumeAt
        duration = song.duration ?? 0
        store.addHistory(song)
        updateNowPlaying(song: song)
        if let prefetchedLyrics {
            lyrics = prefetchedLyrics
            lyricState = Self.lyricState(forRaw: prefetchedLyricRaw,
                                         parsed: prefetchedLyrics)
            lyricsLoading = false
        } else {
            Task { @MainActor in
                let lrc = await runtime.lyric(song: song)
                // 已切到下一首时不碰新歌的歌词/加载态
                guard generation == loadGeneration else { return }
                if let lrc {
                    let parsed = LRCParser.parse(lrc)
                    lyrics = parsed
                    lyricState = Self.lyricState(forRaw: lrc, parsed: parsed)
                } else {
                    lyrics = []
                    lyricState = .unknown
                }
                lyricsLoading = false
            }
        }
        schedulePreload()
    }

    /// 播放开始后低优先级顺序预解析接下来 5 首（链接+歌词+封面），
    /// 不阻塞当前播放；队列变化时取消旧任务。只存内存，10 分钟过期。
    private func schedulePreload() {
        preloadTask?.cancel()
        preloadGeneration += 1
        let generation = preloadGeneration
        guard !repeatOne, queue.count > 1, let store else { return }
        let upcoming: [Song] = (1...5).compactMap { offset in
            let i = (index + offset) % queue.count
            return i == index ? nil : queue[i]
        }
        let qualitySnapshot = quality
        preloadTask = Task(priority: .utility) { @MainActor in
            // 先让当前歌缓冲几秒，预加载不抢带宽
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            for song in upcoming {
                if Task.isCancelled || generation != preloadGeneration { return }
                if let e = preloadCache[song.uniqueKey], e.expiresAt > Date(),
                   e.quality == qualitySnapshot { continue }
                guard let plugin = store.plugins.first(where: { $0.id == song.sourceId }),
                      let runtime = store.runtime(for: plugin) else { continue }
                guard let (urlString, headers) = try? await runtime.playURL(
                    song: song, quality: qualitySnapshot) else { continue }
                if Task.isCancelled || generation != preloadGeneration { return }
                var lines: [LyricLine] = []
                var lyricRaw: String?
                if let lrc = await runtime.lyric(song: song) {
                    lyricRaw = lrc
                    lines = LRCParser.parse(lrc)
                }
                if let cover = song.cover, let url = URL(string: cover) {
                    _ = await CoverImageCache.shared.image(for: url)
                }
                if Task.isCancelled || generation != preloadGeneration { return }
                preloadCache[song.uniqueKey] = PreloadEntry(
                    urlString: urlString, headers: headers, lyrics: lines,
                    lyricRaw: lyricRaw,
                    quality: qualitySnapshot, sourceId: song.sourceId,
                    expiresAt: Date().addingTimeInterval(600))
                // 顺手清过期项，缓存不膨胀
                preloadCache = preloadCache.filter { $0.value.expiresAt > Date() }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    private func cancelPreload(keepKeys: Set<String>? = nil) {
        preloadTask?.cancel()
        preloadTask = nil
        preloadGeneration += 1
        if let keepKeys {
            preloadCache = preloadCache.filter { keepKeys.contains($0.key) }
        } else {
            preloadCache.removeAll()
        }
    }

    /// 跨平台兜底：wy 失败去 kw 搜同名同歌手（反之亦然），
    /// 用同一个 LX 音源取链。成功则替换队列当前项的元数据/封面并播放。
    private func crossPlatformFallback(song: Song, plugin: SourcePlugin,
                                       runtime: SourceRuntime, store: SourceStore,
                                       generation: Int, resumeAt: Double = 0,
                                       autoplay: Bool = true) async -> Bool {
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
                              store: store, runtime: runtime, generation: generation,
                              resumeAt: resumeAt, autoplay: autoplay)
            store.recordHealth(pluginId: plugin.id, success: true)
            showToast("已为你继续播放")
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
        isBuffering = false
        // 失败也清旧词：停在失败曲目时下方不再显示上一首的歌词
        lyrics = []
        lyricState = .unknown
        if queue.count > 1, consecutiveSkips < 3 {
            showToast("《\(song.title)》暂无可用音源，已为你跳过")
            index = nextIndex()
            await loadCurrent(consecutiveSkips: consecutiveSkips + 1)
        } else {
            // 停在失败曲目：卸下旧媒体，旧时间/旧声不再写回新曲，
            // 也不保留播放意图；播放键即重试。
            avPlayer.pause()
            avPlayer.replaceCurrentItem(with: nil)
            isLoading = false
            lyricsLoading = false
            currentTime = 0
            duration = song.duration ?? 0
            updateNowPlayingTime()
            showToast(consecutiveSkips >= 3
                ? "连续多首暂无可用音源，已停止"
                : "《\(song.title)》暂无可用音源")
        }
    }

    /// 媒体装入后播放失败（解码/网络中断等）：写入失败态，不保留播放意图；
    /// 歌词保留（有词后失败仍可读），重试由播放键重新解析。
    /// 只认当前条目：切歌途中旧条目的失败不碰新歌。
    private func handleMediaFailure(_ item: AVPlayerItem?) {
        guard let item, item == avPlayer.currentItem, let song = current else { return }
        failedKeys.insert(song.uniqueKey)
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        isPlaying = false
        isBuffering = false
        isLoading = false
        lyricsLoading = false
        currentTime = 0
        duration = song.duration ?? 0
        updateNowPlayingTime()
        showToast("《\(song.title)》播放失败")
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
        // 缓冲等待中可暂停（朗读“暂停”）；纯解析中不可操作，忽略点击
        if isLoading {
            if isBuffering {
                avPlayer.pause()
                isPlaying = false
                isBuffering = false
                updateNowPlayingTime()
            }
            return
        }
        if current == nil { return }
        // 停在失败曲目：播放键是「重试播放」，重新解析而不是对失效条目 play()
        if currentDisplayState == .unavailable {
            Task { await loadCurrent() }
            return
        }
        if isPlaying {
            avPlayer.pause()
            isBuffering = false
        } else {
            avPlayer.play()
            isBuffering = true
        }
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

    // MARK: - 队列管理

    func jumpToQueueItem(at i: Int) {
        guard queue.indices.contains(i) else { return }
        if i == index { toggle(); return }
        index = i
        Task { await loadCurrent() }
    }

    /// 移除队列项；删当前首则播顶上来的下一首，删完最后一首则停
    func removeFromQueue(at i: Int) {
        guard queue.indices.contains(i) else { return }
        let removed = queue[i]
        let wasCurrent = i == index
        queue.remove(at: i)
        cancelPreload(keepKeys: Set(queue.map(\.uniqueKey)))
        if queue.isEmpty {
            stopPlayback()
        } else if wasCurrent {
            index = min(i, queue.count - 1)
            Task { await loadCurrent() }
        } else if i < index {
            index -= 1
        }
        showToast("已从队列移除《\(removed.title)》", actionLabel: "撤销") { [weak self] in
            guard let self else { return }
            let at = min(i, self.queue.count)
            self.queue.insert(removed, at: at)
            if wasCurrent {
                self.index = at
                Task { await self.loadCurrent() }
            } else if at <= self.index {
                self.index += 1
            }
        }
    }

    func clearQueue() {
        cancelPreload()
        queue = []
        stopPlayback()
    }

    private func stopPlayback() {
        cancelPreload()
        loadGeneration += 1
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        avPlayer.volume = 1
        index = -1
        isPlaying = false
        isLoading = false
        isBuffering = false
        currentTime = 0
        duration = 0
        lyrics = []
        lyricState = .unknown
        lyricsLoading = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - 音质（切换立即重取当前歌，保留进度）

    func setQuality(_ q: String) {
        guard q != quality else { return }
        quality = q
        cancelPreload()
        UserDefaults.standard.set(q, forKey: "defaultQuality")
        guard current != nil, !isLoading else {
            showToast("音质已切到 \(q)")
            return
        }
        let resume = currentTime
        let wasPlaying = isPlaying
        showToast("音质切到 \(q)，重新加载中…")
        Task { await loadCurrent(resumeAt: resume, autoplay: wasPlaying) }
    }

    // MARK: - 睡眠定时（到点淡出暂停）

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        avPlayer.volume = 1
        guard let minutes, minutes > 0 else {
            sleepEndsAt = nil
            sleepRemaining = 0
            showToast("睡眠定时已关闭")
            return
        }
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        sleepEndsAt = end
        sleepRemaining = Double(minutes) * 60
        showToast("\(minutes) 分钟后停止播放")
        sleepTask = Task { @MainActor in
            while !Task.isCancelled {
                let remaining = end.timeIntervalSinceNow
                if remaining <= 0 { break }
                sleepRemaining = remaining
                // 最后 5 秒线性淡出，不突然断声
                avPlayer.volume = remaining < 5 ? Float(max(remaining / 5, 0)) : 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard !Task.isCancelled else { return }
            avPlayer.pause()
            isPlaying = false
            isBuffering = false
            avPlayer.volume = 1
            sleepEndsAt = nil
            sleepRemaining = 0
            updateNowPlayingTime()
            showToast("睡眠定时到，已停止播放")
        }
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
