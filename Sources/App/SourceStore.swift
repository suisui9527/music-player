import Foundation

@MainActor
final class SourceStore: ObservableObject {
    @Published var plugins: [SourcePlugin] = []
    @Published var favorites: [Song] = []
    @Published var history: [Song] = []
    @Published var playlists: [Playlist] = []
    /// 音源健康统计（plugin.id -> stats），持久化 health.json
    @Published var healthStats: [String: SourceHealthStats] = [:]
    /// 启动时解码失败的集合名（中文），界面提示用户；这些集合禁止回写（S1）
    @Published var corruptedCollections: [String] = []
    /// 解码失败的文件名集合，save 时跳过，保住原件待恢复
    private var loadFailedFiles: Set<String> = []
    private var runtimes: [String: SourceRuntime] = [:]

    private var baseDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FoliaPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private var scriptsDir: URL {
        let dir = baseDir.appendingPathComponent("Sources", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        load()
        // 不自动安装任何音源（R1）：新装零音源 + 首次引导；
        // 示例音源只在用户主动点「体验演示」时安装。已有用户的示例保留不动。
    }

    // MARK: - 持久化

    /// 读取一个集合：文件不存在 = 首次使用，空集合正常；
    /// 文件存在但读不出/解码失败 = 损坏，备份原件、标记禁止回写（S1），
    /// 绝不让后续保存用空集合覆盖仍可恢复的原数据。
    private func loadCollection<T: Decodable>(_ file: String, label: String,
                                              assign: (T) -> Void) {
        let url = baseDir.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            assign(try JSONDecoder().decode(T.self, from: data))
        } catch {
            loadFailedFiles.insert(file)
            corruptedCollections.append(label)
            SourceRuntime.backupCorruptFile(url)
            NSLog("[MusicPlayer] %@ 数据损坏，已保留原件并禁止回写: %@",
                  label, error.localizedDescription)
        }
    }

    private func load() {
        loadCollection<[SourcePlugin]>("plugins.json", label: "音源清单") { (v: [SourcePlugin]) in plugins = v }
        loadCollection<[Song]>("favorites.json", label: "收藏") { (v: [Song]) in favorites = v }
        loadCollection<[Song]>("history.json", label: "播放历史") { (v: [Song]) in history = v }
        loadCollection<[Playlist]>("playlists.json", label: "歌单") { (v: [Playlist]) in playlists = v }
        loadCollection<[String: SourceHealthStats]>("health.json", label: "音源健康统计") {
            (v: [String: SourceHealthStats]) in healthStats = v
        }
    }

    /// 原子写单个集合；该集合启动时解码失败则跳过，保住原件（S1）。
    private func saveCollection<T: Encodable>(_ file: String, _ value: T) {
        guard !loadFailedFiles.contains(file) else {
            NSLog("[MusicPlayer] %@ 启动时损坏，跳过回写保原件", file)
            return
        }
        if let d = try? JSONEncoder().encode(value) {
            try? d.write(to: baseDir.appendingPathComponent(file), options: .atomic)
        }
    }

    private func save() {
        saveCollection("plugins.json", plugins)
        saveCollection("favorites.json", favorites)
        saveCollection("history.json", history)
        saveCollection("playlists.json", playlists)
    }

    func saveHealth() {
        saveCollection("health.json", healthStats)
    }

    // MARK: - 音源管理

    /// 首次引导「体验演示」：示例音源在就启用，不在就重新装
    func installOrEnableDemo() {
        if let demo = plugins.first(where: { $0.isDemo }) {
            setEnabled(demo, true)
        } else {
            installDemo()
        }
    }

    private func installDemo() {
        guard let url = Bundle.main.url(forResource: "demo-source", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return }
        _ = try? addPlugin(script: script, isDemo: true)
    }

    /// 从 JS 文本里提取域名，供导入时让用户确认
    static func extractDomains(_ script: String) -> [String] {
        let pattern = #"https?://([A-Za-z0-9.-]+\.[A-Za-z]{2,})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = script as NSString
        var set = Set<String>()
        for m in regex.matches(in: script, range: NSRange(location: 0, length: ns.length)) {
            set.insert(ns.substring(with: m.range(at: 1)))
        }
        return set.sorted()
    }

    /// LX Music 自定义音源格式检测
    static func isLXScript(_ script: String) -> Bool {
        script.contains("globalThis.lx") || script.contains("EVENT_NAMES")
    }

    /// 导入前粗检格式：LX 或自有格式任一特征都没有，大概率不是音源 JS
    static func looksLikeSource(_ script: String) -> Bool {
        isLXScript(script) || script.contains("search") && script.contains("playUrl")
    }

    /// 读取 JS 里的 name/version（简单正则，不执行代码）
    static func parseMeta(_ script: String) -> (name: String, version: String) {
        let ns = script as NSString
        func grab(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: script,
                      range: NSRange(location: 0, length: ns.length))
            else { return nil }
            return ns.substring(with: m.range(at: 1))
                .trimmingCharacters(in: .whitespaces)
        }
        if isLXScript(script) {
            // LX 头部注释：@name 星海音乐源 / @version v3.2.23
            let name = grab(#"@name\s+([^\n\r*]+)"#) ?? "未命名 LX 音源"
            var version = grab(#"@version\s+([^\n\r*]+)"#) ?? "1.0.0"
            if version.hasPrefix("v") || version.hasPrefix("V") {
                version = String(version.dropFirst())
            }
            return (name, version)
        }
        return (grab(#"name\s*:\s*['"]([^'"]+)['"]"#) ?? "未命名音源",
                grab(#"version\s*:\s*['"]([^'"]+)['"]"#) ?? "1.0.0")
    }

    @discardableResult
    func addPlugin(script: String, isDemo: Bool = false) throws -> SourcePlugin {
        let meta = Self.parseMeta(script)
        var plugin = SourcePlugin(
            id: UUID().uuidString, name: meta.name, version: meta.version,
            enabled: true, isDemo: isDemo,
            approvedDomains: Self.extractDomains(script), importedAt: Date(),
            kind: Self.isLXScript(script) ? "lx" : "own", lxSources: nil)
        // 先试运行，确认是有效音源再落盘
        let storageURL = scriptsDir.appendingPathComponent(plugin.id + ".storage.json")
        let runtime = try SourceRuntime(plugin: plugin, script: script, storageURL: storageURL)
        if plugin.isLX {
            let codes = runtime.lxSourceCodes
            plugin.lxSources = codes.isEmpty ? nil : codes
        }
        try script.write(to: scriptsDir.appendingPathComponent(plugin.id + ".js"),
                         atomically: true, encoding: .utf8)
        plugins.append(plugin)
        runtimes[plugin.id] = runtime
        save()
        return plugin
    }

    func removePlugin(_ plugin: SourcePlugin) {
        plugins.removeAll { $0.id == plugin.id }
        runtimes.removeValue(forKey: plugin.id)
        healthStats.removeValue(forKey: plugin.id)
        saveHealth()
        try? FileManager.default.removeItem(
            at: scriptsDir.appendingPathComponent(plugin.id + ".js"))
        try? FileManager.default.removeItem(
            at: scriptsDir.appendingPathComponent(plugin.id + ".storage.json"))
        save()
    }

    func setEnabled(_ plugin: SourcePlugin, _ on: Bool) {
        if let i = plugins.firstIndex(where: { $0.id == plugin.id }) {
            plugins[i].enabled = on
            save()
        }
    }

    func runtime(for plugin: SourcePlugin) -> SourceRuntime? {
        if let r = runtimes[plugin.id] { return r }
        guard let script = try? String(
            contentsOf: scriptsDir.appendingPathComponent(plugin.id + ".js"),
            encoding: .utf8) else { return nil }
        let storageURL = scriptsDir.appendingPathComponent(plugin.id + ".storage.json")
        let r = try? SourceRuntime(plugin: plugin, script: script, storageURL: storageURL)
        runtimes[plugin.id] = r
        return r
    }

    var enabledPlugins: [SourcePlugin] { plugins.filter { $0.enabled } }

    // MARK: - 搜索（聚合所有启用音源）

    func searchAll(keyword: String) async -> (songs: [Song], errors: [String]) {
        var songs: [Song] = []
        var errors: [String] = []
        for plugin in enabledPlugins {
            guard let runtime = runtime(for: plugin) else { continue }
            if plugin.isLX {
                // LX JS 不搜索：播放器按它声明的平台做内置搜索，取链再交给 JS。
                // inited 还没捕获到时默认 wy/kw；声明了但未接搜索的平台跳过。
                let declared = runtime.lxSourceCodes
                let platforms = (declared.isEmpty ? (plugin.lxSources ?? ["wy", "kw"]) : declared)
                    .filter { PlatformSearch.supported.contains($0) }
                for platform in platforms {
                    do {
                        songs += try await PlatformSearch.search(
                            platform: platform, keyword: keyword, plugin: plugin)
                    } catch {
                        errors.append("\(PlatformSearch.platformName(platform))搜索：\(error.localizedDescription)")
                    }
                }
                continue
            }
            let start = Date()
            do {
                songs += try await runtime.search(keyword: keyword)
                recordHealth(pluginId: plugin.id, success: true,
                             responseMs: Date().timeIntervalSince(start) * 1000)
            } catch {
                recordHealth(pluginId: plugin.id, success: false, error: error)
                errors.append("\(plugin.name)：\(error.localizedDescription)")
            }
        }
        return (songs.filter { ($0.duration ?? 60) >= 60 }, errors) // 过滤少于1分钟
    }

    // MARK: - 收藏 / 历史

    func isFavorite(_ song: Song) -> Bool {
        favorites.contains { $0.uniqueKey == song.uniqueKey }
    }

    func toggleFavorite(_ song: Song) {
        if isFavorite(song) {
            favorites.removeAll { $0.uniqueKey == song.uniqueKey }
        } else {
            favorites.insert(song, at: 0)
        }
        save()
    }

    func addHistory(_ song: Song) {
        history.removeAll { $0.uniqueKey == song.uniqueKey }
        history.insert(song, at: 0)
        if history.count > 200 { history = Array(history.prefix(200)) }
        save()
    }
}

// MARK: - 歌单

extension SourceStore {
    @discardableResult
    func createPlaylist(name: String) -> Playlist {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let playlist = Playlist(id: UUID().uuidString,
                                name: trimmed.isEmpty ? "未命名歌单" : trimmed,
                                cover: nil, songs: [], createdAt: Date())
        playlists.insert(playlist, at: 0)
        save()
        return playlist
    }

    func addPlaylist(name: String, cover: String?, songs: [Song]) {
        playlists.insert(Playlist(id: UUID().uuidString, name: name, cover: cover,
                                  songs: songs, createdAt: Date()), at: 0)
        save()
    }

    func renamePlaylist(_ playlist: Playlist, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let i = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[i].name = trimmed
        save()
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        save()
    }

    /// 加入歌单，已存在返回 false（不重复加）
    @discardableResult
    func addSong(_ song: Song, to playlist: Playlist) -> Bool {
        guard let i = playlists.firstIndex(where: { $0.id == playlist.id }) else { return false }
        guard !playlists[i].songs.contains(where: { $0.uniqueKey == song.uniqueKey })
        else { return false }
        playlists[i].songs.append(song)
        if playlists[i].cover == nil { playlists[i].cover = song.cover }
        save()
        return true
    }

    func removeSong(_ song: Song, from playlist: Playlist) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[i].songs.removeAll { $0.uniqueKey == song.uniqueKey }
        save()
    }

    func playlist(id: String) -> Playlist? {
        playlists.first(where: { $0.id == id })
    }

    /// 导入歌单时把歌曲挂到哪个音源：优先声明了该平台的启用 LX 音源，
    /// 其次任意启用 LX 音源，最后任意启用音源。没有则 nil（提示先导入音源）。
    func pluginForImport(platform: String) -> SourcePlugin? {
        enabledPlugins.first { $0.isLX && ($0.lxSources ?? []).contains(platform) }
            ?? enabledPlugins.first { $0.isLX }
            ?? enabledPlugins.first
    }
}
