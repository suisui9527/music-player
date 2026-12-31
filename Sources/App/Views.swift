import SwiftUI
import UniformTypeIdentifiers

// MARK: - 设计系统（深色高级 + 粉金渐变，与玻璃音符图标一致）

enum MP {
    static let contentMaxWidth: CGFloat = 760
    // Unified tokens (match Android): canvas/card/overlay, solid text, pink+gold only
    static let bg = Color(red: 0.063, green: 0.063, blue: 0.078)          // #101014
    static let card = Color(red: 0.110, green: 0.110, blue: 0.137)        // #1C1C23
    static let overlay = Color(red: 0.161, green: 0.161, blue: 0.196)     // #292932
    static let textPrimary = Color(red: 0.969, green: 0.957, blue: 0.961) // #F7F4F5
    static let textSecondary = Color(red: 0.737, green: 0.725, blue: 0.765) // #BCB9C3
    static let cardStroke = Color.white.opacity(0.08)
    static let pink = Color(red: 1.0, green: 0.475, blue: 0.592)          // #FF7997
    static let gold = Color(red: 0.957, green: 0.780, blue: 0.490)        // #F4C77D
    static let onGradient = Color(red: 0.090, green: 0.067, blue: 0.094)  // #171118 contrast
    static let violet = pink // legacy alias, no third hue
    static let screenPad: CGFloat = 20
    static let cardRadius: CGFloat = 16
    static let sheetRadius: CGFloat = 24
    static let coverRadius: CGFloat = 10
    static var gradient: LinearGradient {
        LinearGradient(colors: [pink, gold], startPoint: .leading, endPoint: .trailing)
    }
    static var softGradient: LinearGradient {
        LinearGradient(colors: [pink.opacity(0.9), gold.opacity(0.9)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Brand motif: two concentric arcs with gap + gold dot (record grooves)
struct ArcMotif: View {
    var size: CGFloat = 64
    var body: some View {
        ZStack {
            Circle().trim(from: 0.08, to: 0.92).stroke(MP.pink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .frame(width: size, height: size).rotationEffect(.degrees(-50))
            Circle().trim(from: 0.08, to: 0.92).stroke(MP.textSecondary.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: size * 0.68, height: size * 0.68).rotationEffect(.degrees(-50))
            Circle().fill(MP.gold).frame(width: size * 0.11, height: size * 0.11)
                .offset(x: size * 0.36, y: -size * 0.36)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct EmptyStateView: View {
    let title: String; let detail: String
    var actionTitle: String? = nil; var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 12) {
            ArcMotif(size: 64)
            Text(title).font(.headline).foregroundStyle(MP.textPrimary).multilineTextAlignment(.center)
            Text(detail).font(.subheadline).foregroundStyle(MP.textSecondary).multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                    .padding(.horizontal, 24).frame(minHeight: 44)
                    .background(MP.gradient).clipShape(Capsule()).buttonStyle(PressScaleStyle())
            }
        }.padding(24).frame(maxWidth: .infinity)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.timingCurve(0.2, 0, 0, 1, duration: 0.14), value: configuration.isPressed)
    }
}

struct CoverThumb: View {
    let cover: String?
    var size: CGFloat = 52
    var corner: CGFloat = 10
    var body: some View {
        CachedCover(cover: cover) {
            ZStack {
                MP.softGradient
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct TagPill: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(MP.pink)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(MP.pink.opacity(0.14))
            .clipShape(Capsule())
            .lineLimit(1)
    }
}

// MARK: - 根视图（首页 / 搜索 / 音源 / 我的）

struct ContentView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @State private var tab = 0
    @State private var showPlayer = false

    var body: some View {
        TabView(selection: $tab) {
            HomeView(goSearch: { tab = 1 }, goSources: { tab = 2 }, goLibrary: { tab = 3 })
                .tabItem { Label("首页", systemImage: "house.fill") }
                .tag(0)
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(1)
            SourcesView()
                .tabItem { Label("音源", systemImage: "puzzlepiece.extension.fill") }
                .tag(2)
            LibraryView(goSearch: { tab = 1 })
                .tabItem { Label("我的", systemImage: "person.fill") }
                .tag(3)
        }
        .tint(MP.pink)
        .toolbarBackground(MP.bg.opacity(0.92), for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .safeAreaInset(edge: .bottom) {
            if player.current != nil {
                MiniPlayer { showPlayer = true }
                    .frame(maxWidth: MP.contentMaxWidth)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 50)
                    .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showPlayer) { PlayerView().presentationDetents([.large]) }
        .overlay {
            ToastOverlay(bottomPadding: player.current != nil ? 150 : 90)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.toast)
        .preferredColorScheme(.dark)
        .onAppear {
            // CI mock 模式直接打开播放页（初始 true 在部分 iOS 版本不弹 sheet，故异步置位）
            if MockSeed.opensPlayer {
                DispatchQueue.main.async { showPlayer = true }
            }
            // 数据损坏提示：原件已备份保留、禁止回写（S1）
            if !store.corruptedCollections.isEmpty {
                player.showToast("检测到\(store.corruptedCollections.joined(separator: "、"))数据损坏，已保留原件不覆盖")
            }
        }
    }
}

/// 非阻塞提示胶囊（播放失败自动跳过等），毛玻璃底，2.5 秒自动消失
struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }
}

// MARK: - 歌曲行（封面 + 标题 + 歌手·专辑 + 标签 + 红心）

struct SongRow: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    let song: Song
    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""

    private var isCurrent: Bool { player.current?.uniqueKey == song.uniqueKey }
    private var isFailed: Bool { player.failedKeys.contains(song.uniqueKey) }
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                CoverThumb(cover: song.cover)
                if isCurrent {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.black.opacity(0.45))
                        .frame(width: 52, height: 52)
                    Image(systemName: player.visualPlaying ? "waveform" : "pause.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isFailed ? Color.secondary
                                     : (isCurrent ? MP.pink : .primary))
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.tail).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if isFailed {
                TagPill(text: "暂无音源")
                    .fixedSize(horizontal: true, vertical: false)
                    .opacity(0.65)
            }
            Button {
                let was = store.isFavorite(song)
                store.toggleFavorite(song)
                player.showToast(was ? "已取消收藏" : "已收藏")
            } label: {
                Image(systemName: store.isFavorite(song) ? "heart.fill" : "heart")
                    .font(.system(size: 16))
                    .foregroundStyle(store.isFavorite(song) ? MP.pink : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.isFavorite(song) ? "取消收藏" : "收藏")
            // 可见的「更多」入口：加入歌单不再只能靠长按发现
            Menu {
                Menu {
                    ForEach(store.playlists) { playlist in
                        Button {
                            let added = store.addSong(song, to: playlist)
                            player.showToast(added ? "已加入「\(playlist.name)」"
                                                   : "「\(playlist.name)」里已经有这首了")
                        } label: {
                            Label(playlist.name, systemImage: "music.note.list")
                        }
                    }
                    if !store.playlists.isEmpty { Divider() }
                    Button { showNewPlaylist = true } label: {
                        Label("新建歌单…", systemImage: "plus")
                    }
                } label: {
                    Label("加入歌单", systemImage: "text.badge.plus")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多操作")
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .contextMenu {
            Menu {
                ForEach(store.playlists) { playlist in
                    Button {
                        let added = store.addSong(song, to: playlist)
                        player.showToast(added ? "已加入「\(playlist.name)」"
                                               : "「\(playlist.name)」里已经有这首了")
                    } label: {
                        Label(playlist.name, systemImage: "music.note.list")
                    }
                }
                if !store.playlists.isEmpty { Divider() }
                Button { showNewPlaylist = true } label: {
                    Label("新建歌单…", systemImage: "plus")
                }
            } label: {
                Label("加入歌单", systemImage: "text.badge.plus")
            }
            Button {
                store.toggleFavorite(song)
            } label: {
                Label(store.isFavorite(song) ? "取消收藏" : "收藏",
                      systemImage: store.isFavorite(song) ? "heart.slash" : "heart")
            }
        }
        .alert("新建歌单", isPresented: $showNewPlaylist) {
            TextField("歌单名", text: $newPlaylistName)
            Button("创建并加入") {
                let playlist = store.createPlaylist(name: newPlaylistName)
                _ = store.addSong(song, to: playlist)
                player.showToast("已加入「\(playlist.name)」")
                newPlaylistName = ""
            }
            Button("取消", role: .cancel) { newPlaylistName = "" }
        }
    }

    private var subtitle: String {
        if let album = song.album, !album.isEmpty {
            return "\(song.artist) · \(album)"
        }
        return song.artist
    }
}

// MARK: - 首页

struct HomeView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    let goSearch: () -> Void
    let goSources: () -> Void
    let goLibrary: () -> Void
    @State private var randomLoading = false
    @State private var showHotChart = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    searchBar
                    discoverRow
                    if store.enabledPlugins.isEmpty {
                        OnboardingCard()
                    }
                    shortcuts
                    if recommended.count >= 3 {
                        section(title: "为你推荐", icon: "sparkles",
                                subtitle: "按你常听的歌手和收藏排的",
                                songs: recommended,
                                playList: recommended)
                    }
                    if !store.history.isEmpty {
                        section(title: "最近播放", icon: "clock.arrow.circlepath",
                                songs: Array(store.history.prefix(8)),
                                playList: store.history)
                    }
                    if !store.favorites.isEmpty {
                        section(title: "我喜欢", icon: "heart.fill",
                                songs: Array(store.favorites.prefix(8)),
                                playList: store.favorites)
                    }
                    if store.history.isEmpty && store.favorites.isEmpty
                        && !store.enabledPlugins.isEmpty {
                        emptyState
                    }
                    aboutCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 110)
                .frame(maxWidth: MP.contentMaxWidth)
                .frame(maxWidth: .infinity)
            }
            .background(MP.bg.ignoresSafeArea())
            .navigationBarHidden(true)
            .sheet(isPresented: $showHotChart) { HotChartView() }
        }
    }

    // MARK: - 首页智能排（Spotify 式：本地数据打分，不联网、不编造）

    /// 为你推荐：候选池 = 历史 + 收藏（去重），按可解释的分数排序：
    ///   分数 = 最近度（历史越靠前越高，权重 0.45）
    ///        + 收藏加成（收藏过 +0.35）
    ///        + 歌手亲和（该歌手在历史/收藏里出现越多越高，权重 0.4，收藏计双倍）
    /// 历史本身已去重只留最近顺序、没有播放次数，所以用“歌手出现频次”
    /// 近似常听程度。同分时按最近度、再按歌名，保证每次打开顺序稳定。
    private var recommended: [Song] {
        let history = store.history
        let favoriteKeys = Set(store.favorites.map { $0.uniqueKey })
        guard !history.isEmpty || !favoriteKeys.isEmpty else { return [] }

        var artistWeight: [String: Double] = [:]
        for song in history {
            for artist in artistNames(song.artist) { artistWeight[artist, default: 0] += 1 }
        }
        for song in store.favorites {
            for artist in artistNames(song.artist) { artistWeight[artist, default: 0] += 2 }
        }
        let maxArtistWeight = max(artistWeight.values.max() ?? 1, 1)

        var pool: [String: Song] = [:]
        for song in history + store.favorites { pool[song.uniqueKey] = song }
        let recencyIndex = Dictionary(
            history.enumerated().map { ($0.element.uniqueKey, $0.offset) },
            uniquingKeysWith: { first, _ in first })

        func score(_ song: Song) -> Double {
            var value = 0.0
            if let idx = recencyIndex[song.uniqueKey], !history.isEmpty {
                value += 0.45 * (1 - Double(idx) / Double(max(history.count, 1)))
            }
            if favoriteKeys.contains(song.uniqueKey) { value += 0.35 }
            let affinity = artistNames(song.artist)
                .map { artistWeight[$0] ?? 0 }.max() ?? 0
            value += 0.4 * (affinity / maxArtistWeight)
            return value
        }

        return Array(pool.values.sorted { a, b in
            let sa = score(a), sb = score(b)
            if abs(sa - sb) > 0.0001 { return sa > sb }
            let ra = recencyIndex[a.uniqueKey] ?? Int.max
            let rb = recencyIndex[b.uniqueKey] ?? Int.max
            if ra != rb { return ra < rb }
            return a.title < b.title
        }.prefix(8))
    }

    /// 歌手字段可能是“甲、乙”合唱，拆开分别计亲和
    private func artistNames(_ artist: String) -> [String] {
        artist.components(separatedBy: CharacterSet(charactersIn: "、/,&"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case 5..<9: return "早上好"
        case 9..<12: return "上午好"
        case 12..<14: return "中午好"
        case 14..<18: return "下午好"
        case 18..<23: return "晚上好"
        default: return "夜深了"
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("晶卫")
                    .font(.system(size: 27, weight: .heavy))
                    .foregroundStyle(MP.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("\(greeting)，今天想听点什么？")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            ZStack {
                Circle().fill(MP.softGradient).frame(width: 42, height: 42)
                Image(systemName: "music.note")
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
            }
        }
    }

    private var searchBar: some View {
        Button(action: goSearch) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("搜索歌曲、歌手").foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(MP.card)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(MP.cardStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 随机听歌 / 主题探索入口

    private var discoverRow: some View {
        HStack(spacing: 12) {
            Button { Task { await playRandom() } } label: {
                HStack(spacing: 10) {
                    if randomLoading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "shuffle")
                            .font(.system(size: 20, weight: .bold))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(randomLoading ? "正在找歌…" : "随机听歌")
                            .font(.headline).lineLimit(1)
                        Text("不用选，点开就听")
                            .font(.caption).opacity(0.85).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .background(MP.gradient)
                .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(randomLoading)
            .accessibilityLabel("随机听歌")

            Button { showHotChart = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(MP.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("主题探索").font(.headline).foregroundStyle(.primary).lineLimit(1)
                        Text("按搜索结果整理")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .background(MP.card)
                .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                    .stroke(MP.cardStroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("主题探索")
        }
    }

    /// 通用随机词池：热门/经典/流行/年份/心情，不含任何平台品牌
    private static let randomKeywords = [
        "热门歌曲", "经典老歌", "流行歌曲", "热歌", "经典情歌", "怀旧金曲",
        "2024 热门", "2023 热门", "2022 热门", "90年代经典", "80年代经典",
        "治愈歌曲", "伤感情歌", "励志歌曲", "夜晚听的歌", "开车听的歌",
        "华语流行", "粤语经典", "民谣", "摇滚经典", "情歌对唱", "网络热歌"
    ]

    @MainActor
    private func playRandom() async {
        guard !randomLoading else { return }
        guard !store.enabledPlugins.isEmpty else {
            player.showToast("还没有启用的音源，先导入一个 JS 音源再听")
            goSources()
            return
        }
        randomLoading = true
        defer { randomLoading = false }
        // 随机抽词搜，空结果换词重试，最多 3 次
        for keyword in Self.randomKeywords.shuffled().prefix(3) {
            let result = await store.searchAll(keyword: keyword)
            var seen = Set<String>()
            let songs = result.songs
                .filter { ($0.duration ?? 60) >= 60 }
                .filter { seen.insert($0.title.lowercased() + "|" + $0.artist.lowercased()).inserted }
            guard !songs.isEmpty else { continue }
            let queue = Array(songs.shuffled().prefix(50))
            player.shuffle = false
            player.repeatOne = false
            player.play(song: queue[0], in: queue)
            player.showToast("随机听歌开始，下一首也是随机的")
            return
        }
        player.showToast("随机听歌没找到歌", actionLabel: "重试") {
            Task { @MainActor in await playRandom() }
        }
    }


    private var shortcuts: some View {
        HStack(spacing: 12) {
            shortcutCard(icon: "heart.fill", title: "我喜欢",
                         count: store.favorites.count, colors: [MP.pink, MP.violet],
                         action: goLibrary)
            shortcutCard(icon: "clock.fill", title: "最近播放",
                         count: store.history.count, colors: [MP.violet, MP.gold],
                         action: goLibrary)
            shortcutCard(icon: "music.note.list", title: "我的歌单",
                         count: store.playlists.count, unit: "个", colors: [MP.gold, MP.pink],
                         action: goLibrary)
        }
    }

    private func shortcutCard(icon: String, title: String, count: Int, unit: String = "首",
                              colors: [Color], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: colors,
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 38, height: 38)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(count) \(unit)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(MP.card)
            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func section(title: String, icon: String, subtitle: String? = nil,
                         songs: [Song], playList: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(MP.pink)
                Text(title).font(.title3.weight(.bold))
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer()
                Button("全部") { goLibrary() }
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            VStack(spacing: 2) {
                ForEach(songs) { song in
                    Button { player.play(song: song, in: playList) } label: {
                        SongRow(song: song)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(MP.card)
            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
        }
    }

private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "info.circle.fill").foregroundStyle(MP.pink)
                Text("关于").font(.title3.weight(.bold))
            }
            Text("Music Player v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .font(.subheadline).foregroundStyle(.secondary)
            Link(destination: URL(string: "https://github.com/suisui9527/music-player")!) {
                HStack {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("GitHub 仓库 · 下载更新")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(MP.gradient).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text("github.com/suisui9527/music-player")
                .font(.caption).foregroundStyle(.secondary)
            Text("小技巧：播放页上下滑切歌，点唱片看歌词")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(MP.card)
        .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
            .stroke(MP.cardStroke, lineWidth: 1))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(MP.softGradient.opacity(0.25)).frame(width: 96, height: 96)
                Image(systemName: "music.note.list")
                    .font(.system(size: 38)).foregroundStyle(MP.pink)
            }
            Text("还没有听过歌")
                .font(.headline)
            Text(store.enabledPlugins.isEmpty
                 ? "先去「音源」导入一个 JS 音源，就能开始听了"
                 : "去搜索一首喜欢的歌，收藏和记录会出现在这里")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: store.enabledPlugins.isEmpty ? goSources : goSearch) {
                Text(store.enabledPlugins.isEmpty ? "去导入音源" : "去搜歌")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                    .padding(.horizontal, 26).frame(minHeight: 42)
                    .background(MP.gradient).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 20)
        .background(MP.card)
        .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
            .stroke(MP.cardStroke, lineWidth: 1))
    }
}


// MARK: - 主题探索

/// 主题探索：无内置榜单接口时，用通用热词搜索聚合，按搜索顺序排名展示。
/// 不显示任何平台/音源名称。
struct HotChartView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var songs: [Song] = []
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if loading && songs.isEmpty {
                    VStack(spacing: 14) {
                        ProgressView().tint(MP.pink)
                        Text("正在加载主题探索…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if songs.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "flame")
                            .font(.system(size: 40)).foregroundStyle(MP.gold)
                        Text(failed ? "主题探索加载失败" : "主题探索暂时没有歌")
                            .font(.headline)
                        Text(store.enabledPlugins.isEmpty
                             ? "先导入一个 JS 音源，再来看主题探索"
                             : "检查网络后重试")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button { Task { await load() } } label: {
                            Text("重试")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                                .padding(.horizontal, 28).frame(minHeight: 42)
                                .background(MP.gradient).clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            actionRow
                            VStack(spacing: 2) {
                                ForEach(Array(songs.enumerated()), id: \.element.uniqueKey) { i, song in
                                    HStack(spacing: 10) {
                                        Text("\(i + 1)")
                                            .font(.system(size: i < 3 ? 20 : 16,
                                                          weight: .heavy, design: .rounded))
                                            .foregroundStyle(i < 3 ? MP.pink : Color.secondary)
                                            .frame(width: 34, alignment: .center)
                                            .lineLimit(1).minimumScaleFactor(0.7)
                                        Button { player.play(song: song, in: songs) } label: {
                                            SongRow(song: song)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(MP.card)
                            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                                .stroke(MP.cardStroke, lineWidth: 1))
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 90)
                        .frame(maxWidth: MP.contentMaxWidth)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .background(MP.bg.ignoresSafeArea())
            .navigationTitle("主题探索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading)
                    .accessibilityLabel("刷新主题探索")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .overlay { ToastOverlay(bottomPadding: 24) }
            .task { if songs.isEmpty { await load() } }
        }
        .preferredColorScheme(.dark)
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                guard let first = songs.first else { return }
                player.shuffle = false
                player.repeatOne = false
                player.play(song: first, in: songs)
            } label: {
                Label("全部播放", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(MP.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            Button {
                let queue = songs.shuffled()
                guard let first = queue.first else { return }
                player.shuffle = false
                player.repeatOne = false
                player.play(song: first, in: queue)
                player.showToast("主题探索随机播放")
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(MP.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(MP.cardStroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    @MainActor
    private func load() async {
        guard !loading else { return }
        guard !store.enabledPlugins.isEmpty else {
            failed = true
            player.showToast("还没有启用的音源，先导入一个 JS 音源再看主题探索")
            return
        }
        loading = true
        failed = false
        defer { loading = false }
        var seen = Set<String>()
        var merged: [Song] = []
        for keyword in ["热门歌曲", "排行榜", "热歌榜"] {
            let result = await store.searchAll(keyword: keyword)
            for song in result.songs where (song.duration ?? 60) >= 60 {
                let key = song.title.lowercased() + "|" + song.artist.lowercased()
                if seen.insert(key).inserted { merged.append(song) }
            }
            if merged.count >= 50 { break }
        }
        songs = Array(merged.prefix(50))
        if songs.isEmpty {
            failed = true
            player.showToast("主题探索加载失败", actionLabel: "重试") {
                Task { @MainActor in await load() }
            }
        }
    }
}

// MARK: - 搜索

struct SearchView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var errors: [String] = []
    @State private var searching = false
    @State private var searched = false
    @FocusState private var fieldFocused: Bool

    private let hotKeywords = ["周杰伦", "林俊杰", "邓紫棋", "陈奕迅", "Taylor Swift", "五月天"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                searchField
                // 搜索中/已搜索：结果紧贴搜索框最先显示，热门/引导不再占位
                if searching || searched {
                    content
                } else {
                    if store.enabledPlugins.isEmpty {
                        OnboardingCard()
                    } else {
                        hotSection
                    }
                    content
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .frame(maxWidth: MP.contentMaxWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(MP.bg.ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("歌名 / 歌手", text: $keyword)
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                if !keyword.isEmpty {
                    Button {
                        keyword = ""
                        results = []
                        errors = []
                        searched = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 36, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(MP.card)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(fieldFocused ? MP.pink.opacity(0.6) : MP.cardStroke,
                                      lineWidth: 1))
            Button { Task { await search() } } label: {
                Text("搜索")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .background(MP.gradient).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var hotSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.searchHistory.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(MP.pink)
                    Text("搜索历史").font(.headline)
                    Spacer()
                    Button("清空") {
                        let snapshot = store.clearSearchHistory()
                        player.showToast("搜索历史已清空", actionLabel: "撤销") {
                            store.restoreSearchHistory(snapshot)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.searchHistory, id: \.self) { word in
                            Button {
                                keyword = word
                                Task { await search() }
                            } label: {
                                Text(word)
                                    .font(.subheadline).foregroundStyle(.primary)
                                    .padding(.horizontal, 16).frame(minHeight: 44)
                                    .background(MP.pink.opacity(0.14))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(
                                        MP.pink.opacity(0.3), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "flame.fill").foregroundStyle(MP.gold)
                Text("热门搜索").font(.headline)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(hotKeywords, id: \.self) { word in
                        Button {
                            keyword = word
                            Task { await search() }
                        } label: {
                            Text(word)
                                .font(.subheadline).foregroundStyle(.primary)
                                .padding(.horizontal, 16).frame(minHeight: 44)
                                .background(MP.card).clipShape(Capsule())
                                .overlay(Capsule().stroke(MP.cardStroke, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if store.enabledPlugins.isEmpty {
                Text("还没有启用的音源，去「音源」页导入 JS 后再搜")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("点任意一首开始播放")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        if searching {
            VStack(spacing: 14) {
                ProgressView().tint(MP.pink).scaleEffect(1.3)
                Text("搜索中…").foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.top, 36)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if searched && results.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "music.mic")
                    .font(.system(size: 42)).foregroundStyle(.secondary)
                Text("没搜到，换个关键词试试").foregroundStyle(.secondary)
                ForEach(errors, id: \.self) { e in
                    Text(e).font(.caption).foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding(.top, 36)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 24)
        } else if !results.isEmpty {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 1).id("search-results-top")
                    Text("搜索结果 \(results.count) 首")
                        .font(.headline)
                    ForEach(errors, id: \.self) { e in
                        Text(e).font(.caption).foregroundStyle(.orange)
                    }
                    VStack(spacing: 2) {
                        ForEach(results) { song in
                            Button { player.play(song: song, in: results) } label: {
                                SongRow(song: song)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(MP.card)
                    .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                        .stroke(MP.cardStroke, lineWidth: 1))
                }
                .padding(.bottom, 110)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onChange(of: results.map { $0.uniqueKey }) { _ in
                // 新一轮结果自动回顶，不停留在上次滚动位置
                proxy.scrollTo("search-results-top", anchor: .top)
            }
            }
        }
    }

    private func search() async {
        let kw = keyword.trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).filter{!$0.isEmpty}.joined(separator: " ")
        guard !kw.isEmpty else { return }
        fieldFocused = false
        // 零音源搜了也白搜，别误导成「没搜到」：直接指路导入
        guard !store.enabledPlugins.isEmpty else {
            player.showToast("还没有启用的音源，先导入一个 JS 音源再搜")
            return
        }
        store.addSearchKeyword(kw)
        results = []
        errors = []
        searching = true
        searched = true
        let r = await store.searchAll(keyword: kw)
        results = r.songs
        errors = r.errors
        searching = false
        if results.isEmpty && !errors.isEmpty { player.showToast("网络不太稳，已保留输入，点搜索重试") }
        else if results.isEmpty { player.showToast("没找到，换个歌名或歌手试试") }
    }
}

// MARK: - 音源（导入 / 开关 / 删除，逻辑不变，换深色卡片皮）

struct SourcesView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player

    var body: some View {
        NavigationStack {
            SourceImportHost { actions in
            List {
                Section {
                    if store.plugins.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "puzzlepiece.extension")
                                .font(.system(size: 34)).foregroundStyle(.secondary)
                            Text("还没有音源").font(.headline)
                            Text("导入一个你信任的 JS 音源，就能搜歌播放")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Button {
                                store.installOrEnableDemo()
                                player.showToast("示例音源已启用，去搜一首试试")
                            } label: {
                                Text("没音源？先体验演示（30 秒试听）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(MP.pink)
                                    .padding(.horizontal, 16).frame(minHeight: 44)
                                    .background(MP.pink.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 18)
                        .listRowBackground(MP.card)
                    }
                    ForEach(store.plugins) { plugin in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(MP.softGradient).frame(width: 36, height: 36)
                                    Image(systemName: "puzzlepiece.extension.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                Text(plugin.name).font(.headline).lineLimit(1)
                                if plugin.isDemo { badge("示例", .blue) }
                                if plugin.isLX { badge("LX", MP.violet) }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { plugin.enabled },
                                    set: { store.setEnabled(plugin, $0) }))
                                    .labelsHidden()
                                    .tint(MP.pink)
                            }
                            Text("v\(plugin.version) · 已授权 \(plugin.approvedDomains.count) 个域名")
                                .font(.caption).foregroundStyle(.secondary)
                            if plugin.isLX {
                                let codes = plugin.lxSources ?? ["wy", "kw"]
                                Text("平台：\(codes.map { PlatformSearch.platformName($0) }.joined(separator: "、"))（搜索已接：平台一、平台二）")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            NavigationLink {
                                SourceDiagnosticsView(plugin: plugin)
                            } label: {
                                SourceHealthLine(stats: store.health(for: plugin))
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(MP.card)
                    }
                    .onDelete { offsets in
                        // 左滑删除 + 5 秒撤销（脚本文件撤销窗口内保留）
                        if let i = offsets.first {
                            let plugin = store.plugins[i]
                            let undo = store.removePluginWithUndo(plugin)
                            player.showToast("已删除音源「\(plugin.name)」",
                                             actionLabel: "撤销", action: undo)
                        }
                    }
                } header: {
                    Text("已导入音源（点健康状态看诊断，左滑删除）")
                } footer: {
                    Text("音源 JS 在沙箱里运行，只能访问导入时确认过的域名，拿不到你的照片、通讯录和其他音源的数据。")
                }
                Section {
                    Button { actions.importFile() } label: {
                        Label("从文件导入 JS", systemImage: "doc.badge.plus")
                            .foregroundStyle(MP.pink)
                    }
                    .listRowBackground(MP.card)
                    Button { actions.importURL() } label: {
                        Label("从链接导入 JS", systemImage: "link.badge.plus")
                            .foregroundStyle(MP.pink)
                    }
                    .listRowBackground(MP.card)
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: MP.contentMaxWidth)
            .frame(maxWidth: .infinity)
            .background(MP.bg.ignoresSafeArea())
            .navigationTitle("音源")
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.28))
            .clipShape(Capsule())
    }

}

// MARK: - 我的（收藏 + 历史）

struct LibraryView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    let goSearch: () -> Void
    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var showImport = false
    @State private var renameTarget: Playlist?
    @State private var renameText = ""
    /// 收藏/历史批量管理：正在管理的分区 + 已选歌曲
    @State private var managingKind: SourceStore.LibraryKind?
    @State private var selectedKeys: Set<String> = []
    @State private var clearKind: SourceStore.LibraryKind?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    profileHeader
                    playlistsSection
                    if !store.favorites.isEmpty {
                        librarySection(title: "我喜欢", icon: "heart.fill",
                                       kind: .favorites, songs: store.favorites)
                    }
                    if !store.history.isEmpty {
                        librarySection(title: "最近播放", icon: "clock.arrow.circlepath",
                                       kind: .history, songs: store.history)
                    }
                    if store.favorites.isEmpty && store.history.isEmpty
                        && store.playlists.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "heart.slash")
                                .font(.system(size: 40)).foregroundStyle(.secondary)
                            Text("还没有收藏和播放记录")
                                .foregroundStyle(.secondary)
                            Button(action: goSearch) {
                                Text("去搜歌")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                                    .padding(.horizontal, 26).frame(minHeight: 42)
                                    .background(MP.gradient).clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                        .background(MP.card)
                        .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                            .stroke(MP.cardStroke, lineWidth: 1))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 110)
                .frame(maxWidth: MP.contentMaxWidth)
                .frame(maxWidth: .infinity)
            }
            .background(MP.bg.ignoresSafeArea())
            .navigationBarHidden(true)
            .sheet(isPresented: $showImport) { ImportPlaylistView() }
            .alert("新建歌单", isPresented: $showNewPlaylist) {
                TextField("歌单名", text: $newPlaylistName)
                Button("创建") {
                    _ = store.createPlaylist(name: newPlaylistName)
                    newPlaylistName = ""
                }
                Button("取消", role: .cancel) { newPlaylistName = "" }
            }
            .confirmationDialog(
                clearKind == .favorites ? "清空全部收藏？" : "清空播放历史？",
                isPresented: Binding(
                    get: { clearKind != nil },
                    set: { if !$0 { clearKind = nil } }),
                titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    if let kind = clearKind {
                        let snapshot = store.clearSongs(from: kind)
                        managingKind = nil
                        selectedKeys = []
                        player.showToast(
                            kind == .favorites ? "收藏已清空" : "播放历史已清空",
                            actionLabel: "撤销") {
                            store.restoreSongs(snapshot, to: kind)
                        }
                    }
                    clearKind = nil
                }
                Button("取消", role: .cancel) { clearKind = nil }
            } message: {
                Text("清空后 5 秒内可撤销。")
            }
            .alert("重命名歌单", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } })
            ) {
                TextField("歌单名", text: $renameText)
                Button("保存") {
                    if let target = renameTarget {
                        store.renamePlaylist(target, to: renameText)
                    }
                    renameTarget = nil
                }
                Button("取消", role: .cancel) { renameTarget = nil }
            }
        }
    }

    // MARK: - 我的歌单

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "music.note.list").foregroundStyle(MP.pink)
                Text("我的歌单").font(.title3.weight(.bold))
                Text("\(store.playlists.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { showImport = true } label: {
                    Label("导入", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                        .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { showNewPlaylist = true } label: {
                    Label("新建", systemImage: "plus")
                        .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                        .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if store.playlists.isEmpty {
                VStack(spacing: 12) {
                    Text("还没有歌单，新建一个，或导入歌单链接")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button { showNewPlaylist = true } label: {
                            Text("新建歌单")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                                .padding(.horizontal, 22).frame(minHeight: 42)
                                .background(MP.gradient).clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        Button { showImport = true } label: {
                            Text("导入歌单")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                                .padding(.horizontal, 22).frame(minHeight: 42)
                                .background(MP.card).clipShape(Capsule())
                                .overlay(Capsule().stroke(MP.cardStroke, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .padding(.horizontal, 16)
                .background(MP.card)
                .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                    .stroke(MP.cardStroke, lineWidth: 1))
            } else {
                List {
                    ForEach(store.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.id)
                        } label: {
                            HStack(spacing: 12) {
                                PlaylistCover(playlist: playlist, size: 56)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name)
                                        .font(.body.weight(.semibold))
                                        .lineLimit(1).truncationMode(.tail)
                                    Text("\(playlist.songs.count) 首")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(MP.card)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                let undo = store.deletePlaylistWithUndo(playlist)
                                player.showToast("已删除歌单「\(playlist.name)」",
                                                 actionLabel: "撤销", action: undo)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                renameText = playlist.name
                                renameTarget = playlist
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            .tint(MP.violet)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .frame(height: CGFloat(store.playlists.count) * 76)
                .background(MP.card)
                .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                    .stroke(MP.cardStroke, lineWidth: 1))
            }
        }
    }


    private var profileHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(MP.softGradient).frame(width: 58, height: 58)
                Image(systemName: "music.note")
                    .font(.system(size: 25, weight: .bold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("我的音乐").font(.title2.weight(.bold))
                Text("收藏 \(store.favorites.count) 首 · 听过 \(store.history.count) 首 · 音源 \(store.enabledPlugins.count) 个")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer()
            NavigationLink {
                SettingsView()
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
        .padding(16)
        .background(MP.card)
        .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
            .stroke(MP.cardStroke, lineWidth: 1))
    }

    private func librarySection(title: String, icon: String,
                                kind: SourceStore.LibraryKind,
                                songs: [Song]) -> some View {
        let managing = managingKind == kind
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(MP.pink)
                Text(title).font(.title3.weight(.bold))
                Text("\(songs.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if managing {
                    Button(selectedKeys.count == songs.count ? "取消全选" : "全选") {
                        selectedKeys = selectedKeys.count == songs.count
                            ? [] : Set(songs.map { $0.uniqueKey })
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                    .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(.plain)
                    Button("完成") {
                        managingKind = nil
                        selectedKeys = []
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(.plain)
                } else {
                    Button("管理") {
                        managingKind = kind
                        selectedKeys = []
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(.plain)
                    Button("清空") { clearKind = kind }
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
            }
            VStack(spacing: 2) {
                ForEach(songs) { song in
                    if managing {
                        Button {
                            if selectedKeys.contains(song.uniqueKey) {
                                selectedKeys.remove(song.uniqueKey)
                            } else {
                                selectedKeys.insert(song.uniqueKey)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selectedKeys.contains(song.uniqueKey)
                                      ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22))
                                    .foregroundStyle(selectedKeys.contains(song.uniqueKey)
                                                     ? MP.pink : .secondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                                CoverThumb(cover: song.cover, size: 44, corner: 8)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title).lineLimit(1)
                                        .truncationMode(.tail)
                                    Text(song.artist)
                                        .font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.tail)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button { player.play(song: song, in: songs) } label: {
                            SongRow(song: song)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(MP.card)
            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
            if managing {
                Button {
                    let snapshot = store.removeSongs(selectedKeys, from: kind)
                    let count = selectedKeys.count
                    selectedKeys = []
                    if store.songs(for: kind).isEmpty { managingKind = nil }
                    player.showToast("已删除 \(count) 首", actionLabel: "撤销") {
                        store.restoreSongs(snapshot, to: kind)
                    }
                } label: {
                    Text(selectedKeys.isEmpty
                         ? "选择要删除的歌曲"
                         : "删除所选 \(selectedKeys.count) 首")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                        .frame(maxWidth: .infinity).frame(minHeight: 46)
                        .background(selectedKeys.isEmpty
                                    ? Color.white.opacity(0.12) : Color.red.opacity(0.85))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selectedKeys.isEmpty)
            }
        }
    }
}

// MARK: - 迷你播放器

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let onTap: () -> Void
    @State private var showQueue = false

    var body: some View {
        if let song = player.current {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    CoverThumb(cover: song.cover, size: 42, corner: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .truncationMode(.tail).minimumScaleFactor(0.85)
                        Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .truncationMode(.tail).minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { showQueue = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放队列")
                    Button { player.toggle() } label: {
                        ZStack {
                            Circle().fill(MP.gradient).frame(width: 38, height: 38)
                        }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .overlay {
                            Image(systemName: player.visualPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: player.visualPlaying ? 0 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.12))
                        Rectangle().fill(MP.gradient)
                            .frame(width: geo.size.width * progressFraction)
                    }
                }
                .frame(height: 2.5)
            }
            .background(.ultraThinMaterial)
            .background(MP.bg.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .onTapGesture { onTap() }
            .sheet(isPresented: $showQueue) { QueueView() }
        }
    }

    private var progressFraction: CGFloat {
        guard player.duration > 0 else { return 0 }
        return min(max(CGFloat(player.currentTime / player.duration), 0), 1)
    }
}
