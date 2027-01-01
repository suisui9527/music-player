import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 导入成功后去搜索 tab 的动作（根视图注入）

private struct GoSearchTabKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var goSearchTab: () -> Void {
        get { self[GoSearchTabKey.self] }
        set { self[GoSearchTabKey.self] = newValue }
    }
}

// MARK: - 点歌行打开播放页的动作（根视图注入）

/// 点歌行只调 player.play() 并不打开播放页：
/// PlayerView 的 sheet 只由 ContentView 的 showPlayer 控制，
/// 而 showPlayer 之前只有迷你播放条和 CI mock 能置位，
/// 所以点歌只出声、迷你条出现，播放页永远不弹。
/// 用环境值把「打开播放页」递给各处歌行（搜索/首页/主题探索/我的/歌单详情），
/// 不动 Player.play()（自动切歌/全部播放/随机播放都不应弹页）。
private struct OpenPlayerKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openPlayer: () -> Void {
        get { self[OpenPlayerKey.self] }
        set { self[OpenPlayerKey.self] = newValue }
    }
}

// MARK: - Toast 操作按钮（撤销等）

/// 带可选操作按钮的 toast 层：根视图 / 播放页 / 队列页共用，
/// 保证 sheet 内也能看到并点「撤销」。
struct ToastOverlay: View {
    @EnvironmentObject var player: Player
    var bottomPadding: CGFloat = 28

    var body: some View {
        if let toast = player.toast {
            VStack {
                Spacer()
                HStack(spacing: 14) {
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let label = player.toastActionLabel {
                        Button(label) { player.performToastAction() }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(MP.pink)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                .padding(.horizontal, 24)
                .padding(.bottom, bottomPadding)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - 播放队列

struct QueueView: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            ZStack {
                MP.bg.ignoresSafeArea()
                if player.queue.isEmpty {
                    EmptyStateView(title: "队列是空的",
                                   detail: "搜一首歌播放，队列会出现在这里")
                } else {
                    List {
                        Section {
                            ForEach(Array(player.queue.enumerated()),
                                    id: \.offset) { i, song in
                                queueRow(index: i, song: song)
                                    .listRowBackground(
                                        i == player.index
                                            ? MP.pink.opacity(0.14) : MP.card)
                            }
                            .onDelete { offsets in
                                // 一次只处理一个，避免下标错位；撤销在 toast 里
                                if let i = offsets.first {
                                    player.removeFromQueue(at: i)
                                }
                            }
                        } header: {
                            Text("\(player.queue.count) 首 · 点任意一首跳转，左滑移除")
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
                ToastOverlay()
            }
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("清空") { showClearConfirm = true }
                        .disabled(player.queue.isEmpty)
                }
            }
            .confirmationDialog("清空播放队列？", isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button("清空并停止播放", role: .destructive) {
                    player.clearQueue()
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
        .preferredColorScheme(.dark)
    }

    private func queueRow(index i: Int, song: Song) -> some View {
        Button { player.jumpToQueueItem(at: i) } label: {
            HStack(spacing: 12) {
                if i == player.index {
                    // 图标只作视觉提示，状态词由副标题朗读一次（P0-2）
                    Group {
                        switch player.currentDisplayState {
                        case .loading:
                            ProgressView().tint(MP.pink)
                        case .unavailable:
                            Image(systemName: "exclamationmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(MP.pink)
                        case .playing:
                            Image(systemName: "waveform")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(MP.pink)
                        case .paused:
                            Image(systemName: "pause.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(MP.gold)
                        }
                    }
                    .frame(width: 32)
                    .accessibilityHidden(true)
                } else {
                    Text("\(i + 1)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MP.textSecondary)
                        .frame(minWidth: 32)
                }
                CoverThumb(cover: song.cover, size: 44, corner: 8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.body.weight(i == player.index ? .semibold : .regular))
                        .foregroundStyle(i == player.index
                                         && player.currentDisplayState == .playing
                                         ? MP.pink : MP.textPrimary)
                        .lineLimit(2).truncationMode(.tail)
                    // 统一状态：失败=暂无音源、缓冲=加载中，不误报已暂停（P0-2）
                    Text(i == player.index
                         ? "\(player.currentDisplayState.label) · \(song.artist)"
                         : song.artist)
                        .font(.caption)
                        .foregroundStyle(queueSubtitleColor(isCurrent: i == player.index))
                        .lineLimit(2).truncationMode(.tail)
                }
                Spacer()
                if let d = song.duration {
                    Text(formatTime(d))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func queueSubtitleColor(isCurrent: Bool) -> Color {
        guard isCurrent else { return MP.textSecondary }
        switch player.currentDisplayState {
        case .unavailable: return MP.pink
        case .paused: return MP.gold
        case .loading, .playing: return MP.textSecondary
        }
    }
}

// MARK: - 设置

struct SettingsView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @AppStorage("defaultQuality") private var defaultQuality = "320k"
    @AppStorage("lyricTheme") private var themeRaw = LyricTheme.vivid.rawValue

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "v\(v) (build \(b))"
    }

    var body: some View {
        List {
            Section("播放") {
                Picker("默认音质", selection: $defaultQuality) {
                    Text("128k · 省流量").tag("128k")
                    Text("320k · 均衡").tag("320k")
                    Text("flac · 无损").tag("flac")
                }
                .onChange(of: defaultQuality) { q in
                    // 设置里改默认音质：当前没在播就直接生效，
                    // 正在播不打断，下一首起用新音质（播放页切换则立即重取）
                    if player.current == nil { player.quality = q }
                    player.showToast("默认音质已设为 \(q)")
                }
                Picker("歌词主题", selection: $themeRaw) {
                    ForEach(LyricTheme.allCases) { t in
                        Text(t.rawValue).tag(t.rawValue)
                    }
                }
                HStack {
                    Text("睡眠定时")
                    Spacer()
                    Menu {
                        Button("关闭") { player.setSleepTimer(minutes: nil) }
                        ForEach([15, 30, 45, 60], id: \.self) { m in
                            Button("\(m) 分钟") { player.setSleepTimer(minutes: m) }
                        }
                    } label: {
                        Text(player.sleepEndsAt == nil
                             ? "未开启"
                             : "剩余 \(formatTime(player.sleepRemaining))")
                            .foregroundStyle(MP.pink)
                    }
                }
            }
            Section("数据") {
                HStack {
                    Text("收藏")
                    Spacer()
                    Text("\(store.favorites.count) 首").foregroundStyle(.secondary)
                }
                HStack {
                    Text("播放历史")
                    Spacer()
                    Text("\(store.history.count) 首").foregroundStyle(.secondary)
                }
                HStack {
                    Text("已导入音源")
                    Spacer()
                    Text("\(store.plugins.count) 个").foregroundStyle(.secondary)
                }
                Text("收藏、歌单、音源都只存在这台手机上，覆盖安装不会丢；删除 App 会清空。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("关于") {
                HStack {
                    Text("晶卫")
                    Spacer()
                    Text(versionText).foregroundStyle(.secondary)
                }
                if let url = URL(string: "https://github.com/suisui9527/music-player") {
                    Link(destination: url) {
                        HStack {
                            Label("GitHub 仓库 · 下载更新",
                                  systemImage: "arrow.down.circle.fill")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("github.com/suisui9527/music-player")
                    .font(.caption).foregroundStyle(.secondary)
                Text("播放器默认不带任何音源，音源由你自己导入；小技巧：播放页上下滑切歌，点唱片看歌词。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MP.bg.ignoresSafeArea())
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { ToastOverlay() }
    }
}

// MARK: - 音源导入统一组件

/// 导入动作句柄：各页面只放按钮，文件选择 / 链接下载 / 域名确认 /
/// 错误 toast 全部收敛到 SourceImportHost 一处，不再三处重复。
struct SourceImportActions {
    let importFile: () -> Void
    let importURL: () -> Void
}

struct SourceImportHost<Content: View>: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @Environment(\.goSearchTab) private var goSearchTab
    @ViewBuilder let content: (SourceImportActions) -> Content
    @State private var showImporter = false
    @State private var showURLAlert = false
    @State private var showConfirmAlert = false
    @State private var urlText = ""
    @State private var pendingScript: String?
    @State private var downloading = false

    var body: some View {
        content(SourceImportActions(
            importFile: { showImporter = true },
            importURL: {
                // 剪贴板里正好是链接就预填，省去长按粘贴
                if let clip = UIPasteboard.general.string?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   clip.hasPrefix("http://") || clip.hasPrefix("https://") {
                    urlText = clip
                }
                showURLAlert = true
            }))
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data, .plainText]) { result in
            switch result {
            case .success(let url):
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    validate(text)
                } else {
                    player.showToast("读不了这个文件，确认是 .js 文本文件")
                }
            case .failure(let error):
                player.showToast("选择文件失败：\(error.localizedDescription)")
            }
        }
        .alert("从链接导入", isPresented: $showURLAlert) {
            TextField("https://…/source.js", text: $urlText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(downloading ? "下载中…" : "下载") {
                Task { await download() }
            }
            .disabled(downloading)
            Button("取消", role: .cancel) {}
        } message: {
            Text("粘贴音源 JS 的直链，下载后会先让你确认它要访问的域名数量。")
        }
        .alert("确认导入这个音源？", isPresented: $showConfirmAlert) {
            Button("导入并启用") { confirmImport() }
            Button("取消", role: .cancel) { pendingScript = nil }
        } message: {
            if let script = pendingScript {
                let meta = SourceStore.parseMeta(script)
                let domains = SourceStore.extractDomains(script)
                let typeLine = SourceStore.isLXScript(script)
                    ? "类型：LX 音源（搜索走平台，取链走这个 JS）\n" : ""
                Text("\(meta.name) v\(meta.version)\n\(typeLine)脚本声明访问 \(domains.count) 个域名，确认并启用后只放行这些域名。\n只导入你信任来源的 JS。")
            }
        }
    }

    private func validate(_ text: String) {
        if SourceStore.looksLikeSource(text) {
            pendingScript = text
            showConfirmAlert = true
        } else {
            player.showToast("这不像音源 JS：没找到 LX 或 search/playUrl，请确认选的是音源文件")
        }
    }

    private func download() async {
        let trimmed = urlText.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed),
              url.scheme == "https" || url.scheme == "http" else {
            player.showToast("链接无效，粘贴完整的 https 链接")
            return
        }
        downloading = true
        defer { downloading = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let text = String(data: data, encoding: .utf8) else {
                player.showToast("下载到的不是文本 JS")
                return
            }
            validate(text)
        } catch {
            player.showToast("下载失败：\(error.localizedDescription)")
        }
    }

    private func confirmImport() {
        guard let script = pendingScript else { return }
        do {
            let plugin = try store.addPlugin(script: script)
            pendingScript = nil
            player.showToast("已导入「\(plugin.name)」，去搜歌吧")
            // 明确的下一步：落到已有搜索 tab，不停在导入页
            goSearchTab()
        } catch {
            // 保存失败：不报成功、不跳转，留在确认步骤，输入原样保留可直接重试
            player.showToast("保存失败，请重试")
            DispatchQueue.main.async { showConfirmAlert = true }
        }
    }
}
