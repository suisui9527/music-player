import Foundation

@MainActor
final class SourceStore: ObservableObject {
    @Published var plugins: [SourcePlugin] = []
    @Published var favorites: [Song] = []
    @Published var history: [Song] = []
    @Published var playlists: [Playlist] = []
    /// 搜索历史关键词（最近在前，最多 20 条）
    @Published var searchHistory: [String] = []
    /// 软删除待清理的音源（撤销窗口内保留脚本文件，过期才真删）
    private var pendingPurge: [String: Task<Void, Never>] = [:]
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
        loadCollection<[String]>("search-history.json", label: "搜索历史") {
            (v: [String]) in searchHistory = v
        }
    }

    /// 原子写单个集合；该集合启动时解码失败则跳过，保住原件（S1）。
    /// 返回是否实际写盘成功：编码/写盘失败不再静默吞掉，
    /// 调用方（导入）据此决定是否报成功（DESIGN-REVIEW5 §5.1.3）。
    @discardableResult
    private func saveCollection<T: Encodable>(_ file: String, _ value: T) -> Bool {
        guard !loadFailedFiles.contains(file) else {
            NSLog("[MusicPlayer] %@ 启动时损坏，跳过回写保原件", file)
            return false
        }
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: baseDir.appendingPathComponent(file), options: .atomic)
            return true
        } catch {
            NSLog("[MusicPlayer] %@ 保存失败: %@", file, error.localizedDescription)
            return false
        }
    }

    /// 保存全部集合，返回是否全部写盘成功（每项都写，不因前一项失败跳过）。
    @discardableResult
    private func save() -> Bool {
        [
            saveCollection("plugins.json", plugins),
            saveCollection("favorites.json", favorites),
            saveCollection("history.json", history),
            saveCollection("playlists.json", playlists),
            saveCollection("search-history.json", searchHistory),
        ].allSatisfy { $0 }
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
        // 清单写盘失败 = 本次导入未落盘：回滚内存与脚本文件并抛错，
        // 调用方不得报成功、不得跳转（DESIGN-REVIEW5 §5.1.3）
        guard save() else {
            plugins.removeAll { $0.id == plugin.id }
            runtimes.removeValue(forKey: plugin.id)
            try? FileManager.default.removeItem(
                at: scriptsDir.appendingPathComponent(plugin.id + ".js"))
            throw SourceError.script("保存失败，请重试")
        }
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

    /// 软删除音源：先从列表移除，脚本文件与健康统计保留 6 秒撤销窗口，
    /// 过期未撤销才真删文件。返回撤销闭包（恢复到原位置）。
    @discardableResult
    func removePluginWithUndo(_ plugin: SourcePlugin) -> () -> Void {
        let originalIndex = plugins.firstIndex(where: { $0.id == plugin.id }) ?? plugins.count
        plugins.removeAll { $0.id == plugin.id }
        runtimes.removeValue(forKey: plugin.id)
        save()
        pendingPurge[plugin.id]?.cancel()
        pendingPurge[plugin.id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            pendingPurge.removeValue(forKey: plugin.id)
            // 撤销窗口已过且仍未恢复：真删文件与统计
            if !plugins.contains(where: { $0.id == plugin.id }) {
                healthStats.removeValue(forKey: plugin.id)
                saveHealth()
                try? FileManager.default.removeItem(
                    at: scriptsDir.appendingPathComponent(plugin.id + ".js"))
                try? FileManager.default.removeItem(
                    at: scriptsDir.appendingPathComponent(plugin.id + ".storage.json"))
            }
        }
        return { [weak self] in
            guard let self else { return }
            self.pendingPurge[plugin.id]?.cancel()
            self.pendingPurge.removeValue(forKey: plugin.id)
            guard !self.plugins.contains(where: { $0.id == plugin.id }) else { return }
            self.plugins.insert(plugin, at: min(originalIndex, self.plugins.count))
            self.save()
        }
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
                        errors.append("搜索失败，请稍后重试")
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
                errors.append("搜索失败，请稍后重试")
            }
        }
        return (songs.filter { ($0.duration ?? 60) >= 60 }, Array(Set(errors))) // 过滤少于1分钟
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

    // MARK: - 收藏 / 历史批量管理

    enum LibraryKind { case favorites, history }

    func songs(for kind: LibraryKind) -> [Song] {
        kind == .favorites ? favorites : history
    }

    /// 批量删除，返回删除前快照（撤销时整表恢复）
    @discardableResult
    func removeSongs(_ keys: Set<String>, from kind: LibraryKind) -> [Song] {
        let snapshot = songs(for: kind)
        switch kind {
        case .favorites: favorites.removeAll { keys.contains($0.uniqueKey) }
        case .history: history.removeAll { keys.contains($0.uniqueKey) }
        }
        save()
        return snapshot
    }

    @discardableResult
    func clearSongs(from kind: LibraryKind) -> [Song] {
        let snapshot = songs(for: kind)
        switch kind {
        case .favorites: favorites = []
        case .history: history = []
        }
        save()
        return snapshot
    }

    func restoreSongs(_ snapshot: [Song], to kind: LibraryKind) {
        switch kind {
        case .favorites: favorites = snapshot
        case .history: history = snapshot
        }
        save()
    }

    // MARK: - 搜索历史

    func addSearchKeyword(_ keyword: String) {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        searchHistory.removeAll { $0 == kw }
        searchHistory.insert(kw, at: 0)
        if searchHistory.count > 20 {
            searchHistory = Array(searchHistory.prefix(20))
        }
        save()
    }

    @discardableResult
    func clearSearchHistory() -> [String] {
        let snapshot = searchHistory
        searchHistory = []
        save()
        return snapshot
    }

    func restoreSearchHistory(_ snapshot: [String]) {
        searchHistory = snapshot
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

    /// 删除歌单并返回撤销闭包（恢复到原位置，歌曲完整保留）
    @discardableResult
    func deletePlaylistWithUndo(_ playlist: Playlist) -> () -> Void {
        let originalIndex = playlists.firstIndex(where: { $0.id == playlist.id })
            ?? playlists.count
        deletePlaylist(playlist)
        return { [weak self] in
            guard let self,
                  !self.playlists.contains(where: { $0.id == playlist.id })
            else { return }
            self.playlists.insert(playlist,
                                  at: min(originalIndex, self.playlists.count))
            self.save()
        }
    }

    /// 从歌单批量移除歌曲，返回撤销闭包（整表歌曲恢复）
    @discardableResult
    func removeSongsWithUndo(_ songs: [Song], from playlist: Playlist) -> () -> Void {
        let snapshot = self.playlist(id: playlist.id)?.songs ?? playlist.songs
        let keys = Set(songs.map { $0.uniqueKey })
        if let i = playlists.firstIndex(where: { $0.id == playlist.id }) {
            playlists[i].songs.removeAll { keys.contains($0.uniqueKey) }
            save()
        }
        return { [weak self] in
            guard let self,
                  let i = self.playlists.firstIndex(where: { $0.id == playlist.id })
            else { return }
            self.playlists[i].songs = snapshot
            self.save()
        }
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
