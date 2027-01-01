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
}

/// Brand motif: two concentric arcs with gap + gold dot (record grooves)
/// 双弧金点母题（与 Android 统一）：开口 36°、缺口与金点在 -60°、内外径比 0.70。
/// Circle trim 起点在 3 点钟方向顺时针，trim 0.05...0.95 留 36° 缺口，
/// 旋转 -60° 后缺口中心落在 -60°，金点同方向压在外弧上。
struct ArcMotif: View {
    var size: CGFloat = 64
    var body: some View {
        // 64 画布统一（DESIGN-REVIEW5 §5.1.5）：外弧路径直径 60、描边 3，
        // 含描边可见外径 63；内弧路径直径 42，径比 0.70；
        // 缺口 36°、金点 -60°（压在外弧上）。
        let outerD = size * 60 / 64
        let innerD = size * 42 / 64
        let dotR = outerD / 2
        ZStack {
            Circle().trim(from: 0.05, to: 0.95)
                .stroke(MP.pink, style: StrokeStyle(lineWidth: max(1, size * 3 / 64), lineCap: .round))
                .frame(width: outerD, height: outerD).rotationEffect(.degrees(-60))
            Circle().trim(from: 0.05, to: 0.95)
                .stroke(MP.textSecondary.opacity(0.7),
                        style: StrokeStyle(lineWidth: max(1, size * 2.4 / 64), lineCap: .round))
                .frame(width: innerD, height: innerD).rotationEffect(.degrees(-60))
            Circle().fill(MP.gold).frame(width: size * 0.11, height: size * 0.11)
                .offset(x: dotR * 0.5, y: -dotR * 0.866)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// 统一空状态：双弧金点 64、标题→说明 8、说明→动作 16、最多一个主动作。
/// 页面已有渐变主操作时传 gradientAction: false，动作降为纯色，保证每屏一处渐变。
struct EmptyStateView: View {
    let title: String; let detail: String
    var actionTitle: String? = nil; var action: (() -> Void)? = nil
    var gradientAction: Bool = true
    var body: some View {
        VStack(spacing: 0) {
            ArcMotif(size: 64)
            Text(title).font(.headline).foregroundStyle(MP.textPrimary)
                .multilineTextAlignment(.center).padding(.top, 16)
            Text(detail).font(.subheadline).foregroundStyle(MP.textSecondary)
                .multilineTextAlignment(.center).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(gradientAction ? MP.onGradient : MP.textPrimary)
                    .padding(.horizontal, 24).frame(minHeight: 44)
                    .background(gradientAction ? AnyShapeStyle(MP.gradient)
                                               : AnyShapeStyle(MP.overlay))
                    .clipShape(Capsule()).buttonStyle(PressScaleStyle())
                    .padding(.top, 16)
            }
        }.padding(24).frame(maxWidth: .infinity)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.timingCurve(0.2, 0, 0, 1,
                                    duration: configuration.isPressed ? 0.08 : 0.14),
                       value: configuration.isPressed)
    }
}

struct CoverThumb: View {
    let cover: String?
    var size: CGFloat = 52
    var corner: CGFloat = 10
    var body: some View {
        CachedCover(cover: cover) {
            ZStack {
                MP.overlay
                ArcMotif(size: size * 0.62)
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
                .safeAreaInset(edge: .bottom) { miniPlayerInset }
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(1)
                .safeAreaInset(edge: .bottom) { miniPlayerInset }
            SourcesView()
                .tabItem { Label("音源", systemImage: "puzzlepiece.extension.fill") }
                .tag(2)
                .safeAreaInset(edge: .bottom) { miniPlayerInset }
            LibraryView(goSearch: { tab = 1 })
                .tabItem { Label("我的", systemImage: "person.fill") }
                .tag(3)
                .safeAreaInset(edge: .bottom) { miniPlayerInset }
        }
        .tint(MP.pink)
        .environment(\.goSearchTab, { tab = 1 })
        .environment(\.openPlayer, { showPlayer = true })
        .toolbarBackground(MP.bg.opacity(0.92), for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .sheet(isPresented: $showPlayer) { PlayerView().presentationDetents([.large]) }
        .overlay {
            ToastOverlay(bottomPadding: player.current != nil ? 168 : 90)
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

    /// 迷你播放条：必须挂在每个 tab 内容的 safeAreaInset 里，不能挂在 TabView 层。
    /// TabView 自身的安全区底边是屏幕底边，挂在那里的 inset 会压在底部栏上，
    /// 下面那 50pt 留白在视觉上透明、点按上却盖住底部栏，播着歌时点「音源」
    /// 等 tab 全无反应。挂在 tab 内容里，inset 底边就是底部栏顶边，天然不重叠，
    /// 下面只留 4pt 间隙，不再需要 50pt 留白。
    private var miniPlayerInset: some View {
        Group {
            if player.current != nil {
                MiniPlayer { showPlayer = true }
                    .frame(maxWidth: MP.contentMaxWidth)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity)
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
                        .fill(.black.opacity(0.70))
                        .frame(width: 52, height: 52)
                    // 图标只是视觉提示，状态词只由副标题朗读一次（P0-2）
                    Group {
                        switch player.currentDisplayState {
                        case .loading:
                            ProgressView().tint(.white)
                        case .unavailable:
                            Image(systemName: "exclamationmark")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(MP.pink)
                        case .playing:
                            Image(systemName: "waveform")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(MP.pink)
                        case .paused:
                            Image(systemName: "pause.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(MP.gold)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isFailed && !(isCurrent && player.currentDisplayState == .loading)
                                     ? MP.textSecondary
                                     : (isCurrent && player.currentDisplayState == .playing
                                        ? MP.pink : MP.textPrimary))
                    .lineLimit(2).truncationMode(.tail)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(subtitleColor)
                    .lineLimit(2).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            // 当前曲的状态词已在副标题里，标签只给非当前曲，避免同屏/读屏重复
            if isFailed && !isCurrent {
                TagPill(text: "暂无音源")
                    .fixedSize(horizontal: true, vertical: false)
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
            .buttonStyle(PressScaleStyle())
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
                    .frame(width: 44, height: 44)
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
        let base: String
        if let album = song.album, !album.isEmpty {
            base = "\(song.artist) · \(album)"
        } else {
            base = song.artist
        }
        // 当前曲状态写进文字：统一走 currentDisplayState，
        // 失败显示「暂无音源」、缓冲显示「加载中」，都不误报已暂停（P0-2）
        guard isCurrent else { return base }
        return "\(player.currentDisplayState.label) · \(base)"
    }

    private var subtitleColor: Color {
        guard isCurrent else { return MP.textSecondary }
        switch player.currentDisplayState {
        case .unavailable: return MP.pink
        case .paused: return MP.gold
        case .loading, .playing: return MP.textSecondary
        }
    }
}

// MARK: - 首页

struct HomeView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @Environment(\.openPlayer) private var openPlayer
    let goSearch: () -> Void
    let goSources: () -> Void
    let goLibrary: () -> Void
    @State private var randomLoading = false
    @State private var showHotChart = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if store.enabledPlugins.isEmpty {
                        // 零音源：第一次有效操作（导入）排最前，随机/探索先收起，
                        // 全屏只留导入按钮一处渐变
                        OnboardingCard()
                        searchBar
                    } else {
                        searchBar
                        discoverRow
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
                Text("静卫")
                    .font(.system(size: 27, weight: .heavy, design: .rounded))
                    .foregroundStyle(MP.textPrimary)
                    .lineLimit(1)
                Text("\(greeting)，今天想听点什么？")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            ArcMotif(size: 40)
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
        .buttonStyle(PressScaleStyle())
    }

    // MARK: - 随机听歌 / 主题探索入口

    private var discoverRow: some View {
        // 大字体/窄屏放不下并排时自动上下排，文字不缩不截
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { randomCard; exploreCard }
            VStack(spacing: 12) { randomCard; exploreCard }
        }
    }

    private var randomCard: some View {
        Button { Task { await playRandom() } } label: {
            HStack(spacing: 10) {
                if randomLoading {
                    ProgressView().tint(MP.onGradient)
                } else {
                    Image(systemName: "shuffle")
                        .font(.system(size: 20, weight: .bold))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(randomLoading ? "正在找歌…" : "随机听歌")
                        .font(.headline).lineLimit(2)
                    Text("不用选，点开就听")
                        .font(.caption.weight(.medium)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(MP.onGradient)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(MP.gradient)
            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(randomLoading)
        .accessibilityLabel("随机听歌")
    }

    private var exploreCard: some View {
        Button { showHotChart = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(MP.gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("主题探索").font(.headline)
                        .foregroundStyle(MP.textPrimary).lineLimit(2)
                    Text("按搜索结果整理")
                        .font(.caption).foregroundStyle(MP.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(MP.card)
            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("主题探索")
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
                        .fill(MP.overlay)
                        .frame(width: 38, height: 38)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(colors.first ?? MP.pink)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(MP.textPrimary).lineLimit(2)
                    Text("\(count) \(unit)").font(.caption)
                        .foregroundStyle(MP.textSecondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(MP.card)
            .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
        }
        .buttonStyle(PressScaleStyle())
    }

    private func section(title: String, icon: String, subtitle: String? = nil,
                         songs: [Song], playList: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(MP.pink)
                Text(title).font(.title3.weight(.bold))
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(MP.textSecondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("全部") { goLibrary() }
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            VStack(spacing: 2) {
                ForEach(songs) { song in
                    Button {
                        player.play(song: song, in: playList)
                        openPlayer()
                    } label: {
                        SongRow(song: song)
                    }
                    .buttonStyle(PressScaleStyle())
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
            Text("静卫 v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .font(.subheadline).foregroundStyle(.secondary)
            Link(destination: URL(string: "https://github.com/suisui9527/music-player")!) {
                HStack {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("GitHub 仓库 · 下载更新")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.pink)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(MP.overlay).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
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
        // 首页已有随机听歌渐变主操作，空状态动作降纯色
        EmptyStateView(title: "还没有听过歌",
                       detail: "去搜索一首喜欢的歌，收藏和记录会出现在这里",
                       actionTitle: "去搜歌", action: goSearch,
                       gradientAction: false)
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
    @Environment(\.openPlayer) private var openPlayer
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
                    // 无音源时重试无用：不给重试，只指路导入；有音源失败才给重试
                    if store.enabledPlugins.isEmpty {
                        EmptyStateView(title: "还没有启用的音源",
                                       detail: "先导入一个 JS 音源，再来看主题探索",
                                       actionTitle: "知道了", action: { dismiss() })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        EmptyStateView(title: failed ? "主题探索加载失败" : "主题探索暂时没有歌",
                                       detail: "检查网络后重试",
                                       actionTitle: "重试",
                                       action: { Task { await load() } })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            actionRow
                            Text("按搜索结果整理，不代表排名")
                                .font(.caption).foregroundStyle(MP.textSecondary)
                            VStack(spacing: 2) {
                                ForEach(songs) { song in
                                    Button {
                                        player.play(song: song, in: songs)
                                        // 本身是 sheet：先关掉本页，再弹播放页，
                                        // 否则播放页 sheet 会被主题探索 sheet 挡住弹不出来
                                        dismiss()
                                        DispatchQueue.main.async { openPlayer() }
                                    } label: {
                                        SongRow(song: song)
                                    }
                                    .buttonStyle(PressScaleStyle())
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { playAllButton; shuffleButton }
            VStack(spacing: 12) { playAllButton; shuffleButton }
        }
    }

    private var playAllButton: some View {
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
        .buttonStyle(PressScaleStyle())
    }

    private var shuffleButton: some View {
        Button {
            let queue = songs.shuffled()
            guard let first = queue.first else { return }
            player.shuffle = false
            player.repeatOne = false
            player.play(song: first, in: queue)
            player.showToast("主题探索随机播放")
        } label: {
            Label("随机播放", systemImage: "shuffle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(MP.overlay)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(MP.cardStroke, lineWidth: 1))
        }
        .buttonStyle(PressScaleStyle())
    }

    @MainActor
    private func load() async {
        guard !loading else { return }
        guard !store.enabledPlugins.isEmpty else {
            failed = true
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
        if songs.isEmpty { failed = true }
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
    @State private var lastQuery = ""
    @State private var inputNotice = false
    @Environment(\.openPlayer) private var openPlayer
    @FocusState private var fieldFocused: Bool

    private let hotKeywords = ["周杰伦", "林俊杰", "邓紫棋", "陈奕迅", "Taylor Swift", "五月天"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                searchField
                if inputNotice {
                    Text("先输入歌名或歌手")
                        .font(.caption.weight(.semibold)).foregroundStyle(MP.gold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // 搜索中/已搜索：结果紧贴搜索框最先显示，热门/引导不再占位
                if searching || searched {
                    content
                } else {
                    if store.enabledPlugins.isEmpty {
                        // 零音源初始态：只给导入引导，不给热门词假装能搜
                        OnboardingCard()
                    } else {
                        hotSection
                    }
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
                        lastQuery = ""
                        inputNotice = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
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
                    .font(.subheadline.weight(.semibold))
                    // 零音源时导入是唯一渐变主操作，搜索降纯色
                    .foregroundStyle(store.enabledPlugins.isEmpty
                                     ? MP.textSecondary : MP.onGradient)
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .background(store.enabledPlugins.isEmpty
                                ? AnyShapeStyle(MP.overlay) : AnyShapeStyle(MP.gradient))
                    .clipShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
        }
        .onChange(of: keyword) { _ in inputNotice = false }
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
                    .buttonStyle(PressScaleStyle())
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
                            .buttonStyle(PressScaleStyle())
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
                        .buttonStyle(PressScaleStyle())
                    }
                }
            }
            Text("点任意一首打开播放页")
                .font(.caption).foregroundStyle(MP.textSecondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        if searching {
            VStack(spacing: 14) {
                ProgressView().tint(MP.pink).scaleEffect(1.3)
                Text("正在搜「\(lastQuery)」…").foregroundStyle(MP.textSecondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(.top, 36)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if searched && results.isEmpty && !errors.isEmpty {
            // 请求失败：输入保留，只给一个准确主提示 + 重试（搜索按钮已是渐变，动作降纯色）
            VStack {
                EmptyStateView(title: "搜索失败",
                               detail: errors.joined(separator: "\n")
                                   + "\n输入已保留，检查网络后重试",
                               actionTitle: "重试",
                               action: { Task { await search() } },
                               gradientAction: false)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if searched && results.isEmpty {
            // 无匹配：不给同词重试，引导换词
            VStack {
                EmptyStateView(title: "没搜到「\(lastQuery)」",
                               detail: "换个歌名或歌手试试，或检查拼写",
                               actionTitle: "换个关键词",
                               action: { fieldFocused = true },
                               gradientAction: false)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if !results.isEmpty {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 1).id("search-results-top")
                    Text(keyword.trimmingCharacters(in: .whitespaces) == lastQuery
                         ? "搜索结果 \(results.count) 首"
                         : "上次结果 \(results.count) 首（改了关键词，点搜索刷新）")
                        .font(.headline)
                    ForEach(errors, id: \.self) { e in
                        Text(e).font(.caption).foregroundStyle(.orange)
                    }
                    VStack(spacing: 2) {
                        ForEach(results) { song in
                            Button {
                                player.play(song: song, in: results)
                                openPlayer()
                            } label: {
                                SongRow(song: song)
                            }
                            .buttonStyle(PressScaleStyle())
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
        guard !kw.isEmpty else {
            // 空输入：就地提示并聚焦，不弹 toast、不假装搜过
            inputNotice = true
            fieldFocused = true
            return
        }
        fieldFocused = false
        // 零音源搜了也白搜，别误导成「没搜到」：回到导入引导态
        guard !store.enabledPlugins.isEmpty else {
            searched = false
            results = []
            errors = []
            player.showToast("还没有启用的音源，先导入一个 JS 音源再搜")
            return
        }
        store.addSearchKeyword(kw)
        lastQuery = kw
        results = []
        errors = []
        searching = true
        searched = true
        let r = await store.searchAll(keyword: kw)
        results = r.songs
        errors = r.errors
        searching = false
        // 失败/无匹配只在页面内给一个主提示，不再叠 toast 三种解释
    }
}

// MARK: - 音源（导入 / 开关 / 删除，逻辑不变，换深色卡片皮）

struct SourcesView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @Environment(\.goSearchTab) private var goSearchTab

    var body: some View {
        NavigationStack {
            SourceImportHost { actions in
            List {
                Section {
                    if store.plugins.isEmpty {
                        VStack(spacing: 0) {
                            EmptyStateView(title: "还没有音源",
                                           detail: "导入一个你信任的 JS 音源，就能搜歌播放")
                            Button {
                                store.installOrEnableDemo()
                                player.showToast("示例音源已启用，去搜一首试试")
                                goSearchTab()
                            } label: {
                                Text("没音源？先体验演示（30 秒试听）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(MP.pink)
                                    .padding(.horizontal, 16).frame(minHeight: 44)
                                    .background(MP.pink.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                        .frame(maxWidth: .infinity).padding(.bottom, 18)
                        .listRowBackground(MP.card)
                    }
                    ForEach(store.plugins) { plugin in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(MP.overlay).frame(width: 36, height: 36)
                                    Image(systemName: "puzzlepiece.extension.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(MP.pink)
                                }
                                Text(plugin.name).font(.headline).lineLimit(2)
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
    @Environment(\.openPlayer) private var openPlayer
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
                VStack(alignment: .leading, spacing: 24) {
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
                        // 上方歌单区已有渐变主操作，这里动作降纯色
                        EmptyStateView(title: "还没有收藏和播放记录",
                                       detail: "搜一首歌播放，收藏和记录会出现在这里",
                                       actionTitle: "去搜歌", action: goSearch,
                                       gradientAction: false)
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
                .buttonStyle(PressScaleStyle())
                Button { showNewPlaylist = true } label: {
                    Label("新建", systemImage: "plus")
                        .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                        .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
            }
            if store.playlists.isEmpty {
                VStack(spacing: 12) {
                    Text("还没有歌单，新建一个，或导入歌单链接")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    // 大字体放不下并排时上下排；次按钮深底配亮字（原 1.10:1 近乎隐形）
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { newPlaylistButton; importPlaylistButton }
                        VStack(spacing: 12) { newPlaylistButton; importPlaylistButton }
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
                // 按实际行高展开（大字体不裁切、末条可达），不再用数量×76 固定高度
                VStack(spacing: 0) {
                    ForEach(Array(store.playlists.enumerated()), id: \.element.id) { i, playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.id)
                        } label: {
                            HStack(spacing: 12) {
                                PlaylistCover(playlist: playlist, size: 56)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(MP.textPrimary)
                                        .lineLimit(2).truncationMode(.tail)
                                    Text("\(playlist.songs.count) 首")
                                        .font(.caption).foregroundStyle(MP.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(MP.textSecondary)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                        .contextMenu {
                            Button {
                                renameText = playlist.name
                                renameTarget = playlist
                            } label: { Label("重命名", systemImage: "pencil") }
                            Button(role: .destructive) {
                                let undo = store.deletePlaylistWithUndo(playlist)
                                player.showToast("已删除歌单「\(playlist.name)」",
                                                 actionLabel: "撤销", action: undo)
                            } label: { Label("删除", systemImage: "trash") }
                        }
                        if i < store.playlists.count - 1 {
                            Divider().overlay(MP.cardStroke).padding(.leading, 82)
                        }
                    }
                }
                .background(MP.card)
                .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
                    .stroke(MP.cardStroke, lineWidth: 1))
            }
        }
    }


    private var newPlaylistButton: some View {
        Button { showNewPlaylist = true } label: {
            Text("新建歌单")
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                .padding(.horizontal, 22).frame(minHeight: 44)
                .background(MP.gradient).clipShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }

    private var importPlaylistButton: some View {
        Button { showImport = true } label: {
            Text("导入歌单")
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.textPrimary)
                .padding(.horizontal, 22).frame(minHeight: 44)
                .background(MP.overlay).clipShape(Capsule())
                .overlay(Capsule().stroke(MP.cardStroke, lineWidth: 1))
        }
        .buttonStyle(PressScaleStyle())
    }

    private var profileHeader: some View {
        HStack(spacing: 14) {
            ArcMotif(size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text("我的音乐").font(.title2.weight(.bold))
                Text("收藏 \(store.favorites.count) 首 · 听过 \(store.history.count) 首 · 音源 \(store.enabledPlugins.count) 个")
                    .font(.caption).foregroundStyle(MP.textSecondary)
                    .lineLimit(2)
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
            .buttonStyle(PressScaleStyle())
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
                    .buttonStyle(PressScaleStyle())
                    Button("完成") {
                        managingKind = nil
                        selectedKeys = []
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(PressScaleStyle())
                } else {
                    Button("管理") {
                        managingKind = kind
                        selectedKeys = []
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(MP.pink)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(PressScaleStyle())
                    Button("清空") { clearKind = kind }
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .buttonStyle(PressScaleStyle())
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
                                    Text(song.title).lineLimit(2)
                                        .truncationMode(.tail)
                                    Text(song.artist)
                                        .font(.caption).foregroundStyle(MP.textSecondary)
                                        .lineLimit(2).truncationMode(.tail)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                    } else {
                        Button {
                            player.play(song: song, in: songs)
                            openPlayer()
                        } label: {
                            SongRow(song: song)
                        }
                        .buttonStyle(PressScaleStyle())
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
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selectedKeys.isEmpty
                                         ? MP.textSecondary : Color.white)
                        .frame(maxWidth: .infinity).frame(minHeight: 46)
                        .background(selectedKeys.isEmpty
                                    ? MP.overlay : Color.red.opacity(0.85))
                        .clipShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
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
    @State private var pressed = false
    /// 拖动进度条时的临时位置：拖动中只改显示，松手才 seek（与播放页 Slider 一致），
    /// 避免拖动中反复调用 AVPlayer.seek。
    @State private var scrubbing = false
    @State private var scrubTime: Double = 0

    var body: some View {
        if let song = player.current {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    CoverThumb(cover: song.cover, size: 42, corner: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            .truncationMode(.tail)
                        // 状态词只出现在这里一次；失败=暂无音源、缓冲=加载中（P0-2）
                        Text(player.currentDisplayState == .playing
                             ? song.artist
                             : "\(player.currentDisplayState.label) · \(song.artist)")
                            .font(.caption)
                            .foregroundStyle(miniSubtitleColor)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { showQueue = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("播放队列")
                    Button { player.toggle() } label: {
                        ZStack {
                            Circle().fill(MP.pink).frame(width: 38, height: 38)
                            // 缓冲中可暂停，给暂停图标；纯解析（未缓冲）
                            // 转圈且禁用，与播放页主键一致（DESIGN-REVIEW5 §5.1.2）
                            if player.currentDisplayState == .loading,
                               !player.isBuffering {
                                ProgressView().tint(MP.onGradient).scaleEffect(0.8)
                            } else {
                                Image(systemName: player.currentDisplayState == .loading
                                      ? "pause.fill"
                                      : player.currentDisplayState.playButtonSymbol)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(MP.onGradient)
                                    .offset(x: player.currentDisplayState == .paused ? 1 : 0)
                            }
                        }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(
                        player.currentDisplayState == .loading && player.isBuffering
                            ? "暂停" : player.currentDisplayState.playButtonLabel)
                    .disabled(player.currentDisplayState == .loading
                              && !player.isBuffering)
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                progressBar
            }
            .background(.ultraThinMaterial)
            .background(MP.bg.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MP.cardStroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            // 整条按压反馈与 PressScaleStyle 同节奏（0.97 / 80ms 按下、140ms 回弹）；
            // simultaneous 不抢子按钮的点击
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.timingCurve(0.2, 0, 0, 1, duration: pressed ? 0.08 : 0.14),
                       value: pressed)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in pressed = true }
                    .onEnded { _ in pressed = false })
            .onTapGesture { onTap() }
            .accessibilityAddTraits(.isButton)
            .sheet(isPresented: $showQueue) { QueueView() }
        }
    }

    /// 迷你进度条：点按 / 拖动均 seek。
    /// 之前这里只是一条 2.5pt 高、无手势的纯展示 Rectangle，点按会冒泡到整条
    /// MiniPlayer 的 .onTapGesture，直接打开播放页，永远 seek 不了。
    /// 修复：视觉仍是 2.5pt 细条，但命中区扩到 18pt 高；子视图的
    /// DragGesture(minimumDistance: 0) 优先于父视图的 .onTapGesture，
    /// 所以落在进度条上的触摸会 seek 而不是打开播放页，条外点按仍打开播放页。
    /// minimumDistance: 0 让单纯点按也触发 onChanged/onEnded（点按即 seek）。
    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.12))
                Rectangle().fill(MP.gold)
                    .frame(width: geo.size.width * progressFraction)
            }
            .frame(height: 2.5)
            .frame(maxHeight: .infinity, alignment: .center)
            // 命中区是整个 18pt 高的条（contentShape 让透明区域也可点），
            // 手势必须挂在 GeometryReader 闭包内，geo 才在作用域里。
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard player.duration > 0 else { return }
                        scrubbing = true
                        scrubTime = seekTime(for: value.location.x, width: geo.size.width)
                    }
                    .onEnded { value in
                        guard player.duration > 0 else { return }
                        player.seek(to: seekTime(for: value.location.x, width: geo.size.width))
                        scrubbing = false
                    }
            )
        }
        .frame(height: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(formatTime(scrubbing ? scrubTime : player.currentTime)) / \(formatTime(player.duration))")
        .accessibilityAdjustableAction { direction in
            guard player.duration > 0 else { return }
            switch direction {
            case .increment: player.seek(to: min(player.currentTime + 10, player.duration))
            case .decrement: player.seek(to: max(player.currentTime - 10, 0))
            @unknown default: break
            }
        }
    }

    private func seekTime(for x: CGFloat, width: CGFloat) -> Double {
        guard width > 0, player.duration > 0 else { return 0 }
        let fraction = min(max(x / width, 0), 1)
        return Double(fraction) * player.duration
    }

    private var miniSubtitleColor: Color {
        switch player.currentDisplayState {
        case .unavailable: return MP.pink
        case .paused: return MP.gold
        case .loading, .playing: return MP.textSecondary
        }
    }

    private var progressFraction: CGFloat {
        let time = scrubbing ? scrubTime : player.currentTime
        guard player.duration > 0 else { return 0 }
        return min(max(CGFloat(time / player.duration), 0), 1)
    }
}
