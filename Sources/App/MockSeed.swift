import Foundation

/// CI 截图验证用的假数据种子（仅启动参数触发，正常使用零影响、无网络、不落盘）。
///
/// 用法（模拟器）：
///   xcrun simctl launch booted app.boss.musicplayer -mockHome    首页（收藏/历史/迷你播放器）
///   xcrun simctl launch booted app.boss.musicplayer -mockPlayer  直接打开播放页（唱片）
///   xcrun simctl launch booted app.boss.musicplayer -mockLyrics  直接打开播放页（歌词）
enum MockSeed {
    enum Mode {
        case home, player, lyrics
    }

    /// 启动参数决定模式；无参数时为 nil，App 行为与平时完全一致。
    static let mode: Mode? = {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-mockLyrics") { return .lyrics }
        if args.contains("-mockPlayer") { return .player }
        if args.contains("-mockHome") { return .home }
        return nil
    }()

    static var opensPlayer: Bool { mode == .player || mode == .lyrics }
    static var opensLyrics: Bool { mode == .lyrics }

    /// 把假音源/假歌曲/假歌词灌进 store 与 player（只改内存，不调用 save，不写磁盘）。
    @MainActor
    static func applyIfNeeded(store: SourceStore, player: Player) {
        guard mode != nil else { return }

        let plugin = SourcePlugin(
            id: "mock-source", name: "演示音源", version: "1.0.0",
            enabled: true, isDemo: false, approvedDomains: [],
            importedAt: Date(), kind: "own", lxSources: nil)
        store.plugins = [plugin]

        func song(_ id: String, _ title: String, _ artist: String,
                  _ album: String, _ duration: Double) -> Song {
            Song(id: id, title: title, artist: artist, album: album,
                 duration: duration, cover: nil,
                 sourceId: plugin.id, sourceName: plugin.name,
                 platform: nil, rawJSON: "{}")
        }

        // 标题/歌手故意偏长，顺带验证截断与贴边问题；cover=nil 走渐变占位，无网络请求
        let songs = [
            song("mock-1", "星辰大海的回声 (Live Version)", "演示歌手、合唱团", "演示专辑 · 第一辑", 240),
            song("mock-2", "夏夜晚风", "演示歌手", "演示专辑 · 第一辑", 213),
            song("mock-3", "一路向北的列车", "另一位演示歌手", "远方来信", 187),
            song("mock-4", "玻璃晴朗，橘子辉煌", "演示歌手", "远方来信", 265),
        ]
        store.favorites = Array(songs.prefix(3))
        store.playlists = [Playlist(id: "mock-playlist", name: "演示歌单 · 夜晚慢歌",
                                    cover: nil, songs: songs, createdAt: Date())]
        store.history = Array(songs.reversed())

        player.queue = songs
        player.index = 0
        player.isPlaying = true
        player.isLoading = false
        player.currentTime = 65
        player.duration = 240
        player.quality = "320k"
        player.lyrics = LRCParser.parse("""
            [00:00.00]演示歌词第一行，夜色慢慢落下来
            [00:15.00]演示歌词第二行，星光落在窗台外
            [00:30.00]演示歌词第三行，晚风吹过旧站台
            [00:45.00]演示歌词第四行，故事还没说完呢
            [01:00.00]演示歌词第五行，当前唱到这一句啦
            [01:15.00]演示歌词第六行，下一句马上就到来
            [01:30.00]演示歌词第七行，旋律还在耳边绕
            [01:45.00]演示歌词第八行，唱到这里先停靠
            """)
        // 冻结进度：没有真实 AVPlayerItem，时间观察器不能把 currentTime 打回 0
        player.mockFrozen = true
    }
}
