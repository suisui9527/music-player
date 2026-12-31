import SwiftUI
import UniformTypeIdentifiers

// MARK: - 音源健康（行内状态点 / 诊断页）

func healthColor(_ status: SourceHealthStatus) -> Color {
    switch status {
    case .healthy: return .green
    case .unstable: return .orange
    case .dead: return .red
    case .unknown: return .gray
    }
}

func relativeTimeText(_ date: Date?) -> String {
    guard let date else { return "从未" }
    let seconds = Date().timeIntervalSince(date)
    if seconds < 60 { return "刚刚" }
    if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
    if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
    return "\(Int(seconds / 86400)) 天前"
}

/// 音源行内的健康摘要：状态点 + 状态 + 成功率 + 最近成功
struct SourceHealthLine: View {
    let stats: SourceHealthStats
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(healthColor(stats.status)).frame(width: 8, height: 8)
            Text(stats.status.rawValue)
                .font(.caption.weight(.semibold))
                .foregroundStyle(healthColor(stats.status))
            if let rate = stats.successRate {
                Text("成功率 \(Int((rate * 100).rounded()))%")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("最近成功 \(relativeTimeText(stats.lastSuccessAt))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// 音源诊断页：统计 / 声明平台音质 / 域名 / 最近错误 / 立即检测
struct SourceDiagnosticsView: View {
    @EnvironmentObject var store: SourceStore
    let plugin: SourcePlugin
    @State private var probing = false
    @State private var probeResult: String?

    private var current: SourcePlugin {
        store.plugins.first(where: { $0.id == plugin.id }) ?? plugin
    }
    private var stats: SourceHealthStats { store.health(for: current) }

    var body: some View {
        List {
            Section("健康状态") {
                SourceHealthLine(stats: stats)
                statRow("总尝试", "\(stats.attempts) 次")
                statRow("成功 / 失败", "\(stats.successes) / \(stats.failures)")
                statRow("连续失败", "\(stats.consecutiveFailures) 次")
                statRow("平均响应", stats.avgResponseMs.map { "\(Int($0))ms" } ?? "暂无")
                statRow("最近成功", relativeTimeText(stats.lastSuccessAt))
                statRow("最近失败", relativeTimeText(stats.lastFailureAt))
            }
            if let error = stats.lastError {
                Section("最近错误") {
                    if let cat = stats.lastErrorCategory {
                        statRow("分类", cat.rawValue)
                    }
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("音源信息") {
                statRow("版本", "v\(current.version)")
                statRow("类型", current.isLX ? "LX 音源" : (current.isDemo ? "示例音源" : "自有格式"))
                if current.isLX {
                    let codes = current.lxSources ?? ["wy", "kw"]
                    statRow("声明平台",
                            codes.map { PlatformSearch.platformName($0) }.joined(separator: "、"))
                    let qualities = store.runtime(for: current)?.lxQualities ?? []
                    statRow("声明音质", qualities.isEmpty ? "未声明" : qualities.joined(separator: "、"))
                }
                statRow("授权域名", current.approvedDomains.isEmpty
                        ? "无" : current.approvedDomains.joined(separator: "、"))
            }
            Section {
                Button {
                    probing = true
                    probeResult = nil
                    Task {
                        probeResult = await store.probe(plugin: current)
                        probing = false
                    }
                } label: {
                    HStack {
                        Label(probing ? "检测中…" : "立即检测", systemImage: "stethoscope")
                        if probing { Spacer(); ProgressView() }
                    }
                }
                .disabled(probing)
                if let probeResult {
                    Text(probeResult).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("启用这个音源", isOn: Binding(
                    get: { current.enabled },
                    set: { store.setEnabled(current, $0) }))
                    .tint(MP.pink)
                Button(role: .destructive) {
                    store.resetHealth(for: current)
                    probeResult = nil
                } label: {
                    Label("重置统计", systemImage: "arrow.counterclockwise")
                }
            } footer: {
                Text("检测会搜一首测试歌并取播放链接，只取链不播放；测试歌本身无资源时可能误报，结果仅供参考。")
            }
        }
        .scrollContentBackground(.hidden)
        .background(MP.bg.ignoresSafeArea())
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

// MARK: - 首次使用引导（无启用音源时）

/// 三步引导卡：导入 JS -> 授权域名 -> 搜歌播放。
/// 有启用音源后自动消失；可折叠成一条，不挡路。
struct OnboardingCard: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @State private var expanded = true
    @State private var showImporter = false
    @State private var showURLAlert = false
    @State private var urlText = ""
    @State private var pendingScript: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(MP.pink)
                Text("先导入一个音源，就能听歌了").font(.headline)
                Spacer()
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if expanded {
                stepRow(1, "导入音源 JS", "从文件选，或粘贴音源链接下载")
                stepRow(2, "确认授权域名", "导入时会列出它要访问的域名，你确认才放行")
                stepRow(3, "搜歌播放", "回搜索页输入歌名，点任意一首开始听")
                HStack(spacing: 10) {
                    Button { showImporter = true } label: {
                        Label("导入文件", systemImage: "doc.badge.plus")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 44)
                            .background(MP.gradient).clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button { showURLAlert = true } label: {
                        Label("粘贴链接", systemImage: "link.badge.plus")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 14).frame(height: 44)
                            .background(Color.white.opacity(0.1)).clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.installOrEnableDemo()
                        player.showToast("示例音源已启用，去搜一首试试")
                    } label: {
                        Text("体验演示")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(MP.pink)
                            .padding(.horizontal, 14).frame(height: 44)
                            .background(MP.pink.opacity(0.14)).clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Text("播放器默认不带任何音源，音源由你自己导入；只导入你信任来源的 JS。「体验演示」会启用内置示例脚本（iTunes 30 秒试听），不用可随时在音源页删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MP.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(MP.pink.opacity(0.35), lineWidth: 1))
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data, .plainText]) { result in
            if case .success(let url) = result {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    validate(text)
                } else {
                    player.showToast("读不了这个文件，确认是 .js 文本文件")
                }
            }
        }
        .alert("从链接导入", isPresented: $showURLAlert) {
            TextField("https://…/source.js", text: $urlText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("下载") { Task { await download() } }
            Button("取消", role: .cancel) {}
        }
        .alert("确认导入这个音源？", isPresented: Binding(
            get: { pendingScript != nil },
            set: { if !$0 { pendingScript = nil } })
        ) {
            Button("导入并启用") { confirmImport() }
            Button("取消", role: .cancel) { pendingScript = nil }
        } message: {
            if let script = pendingScript {
                let meta = SourceStore.parseMeta(script)
                let domains = SourceStore.extractDomains(script)
                Text("\(meta.name) v\(meta.version)\n将访问：\(domains.isEmpty ? "（代码里没写死域名）" : domains.joined(separator: "、"))\n只导入你信任来源的 JS。")
            }
        }
    }

    private func stepRow(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(MP.gradient).clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func validate(_ text: String) {
        if SourceStore.looksLikeSource(text) {
            pendingScript = text
        } else {
            player.showToast("这不像音源 JS：没找到 LX 或 search/playUrl，请确认文件")
        }
    }

    private func download() async {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)) else {
            player.showToast("链接无效，粘贴完整的 https 链接")
            return
        }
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
        pendingScript = nil
        do {
            let plugin = try store.addPlugin(script: script)
            player.showToast("已导入「\(plugin.name)」，去搜歌吧")
        } catch {
            player.showToast("导入失败：\(error.localizedDescription)")
        }
    }
}
