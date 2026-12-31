import SwiftUI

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
                statRow("授权域名", "已授权 \(current.approvedDomains.count) 个域名")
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
    @Environment(\.goSearchTab) private var goSearchTab
    @State private var expanded = true

    var body: some View {
        SourceImportHost { actions in
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ArcMotif(size: 40)
                Text("带上你自己的音乐").font(.headline).lineLimit(2)
                Spacer()
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
            }
            if expanded {
                stepRow(1, "导入脚本", "从文件选，或粘贴音源链接下载")
                stepRow(2, "确认并启用", "脚本声明访问的域名会列给你确认，只放行你确认的")
                stepRow(3, "搜歌播放", "回搜索页输入歌名，点任意一首开始听")
                // 全屏唯一渐变给「导入文件」，链接次级纯色；大字体上下排
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { importFileButton(actions); importURLButton(actions) }
                    VStack(alignment: .leading, spacing: 10) {
                        importFileButton(actions); importURLButton(actions)
                    }
                }
                Button {
                    store.installOrEnableDemo()
                    player.showToast("示例音源已启用，去搜一首试试")
                    goSearchTab()
                } label: {
                    Text("没音源？先体验演示（30 秒试听）")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(MP.pink)
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                        .background(MP.pink.opacity(0.14)).clipShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                Text("播放器默认不带任何音源，音源由你自己导入；只导入你信任来源的 JS。「体验演示」会启用内置示例脚本（iTunes 30 秒试听），不用可随时在音源页删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MP.card)
        .clipShape(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.cardRadius, style: .continuous)
            .stroke(MP.pink.opacity(0.35), lineWidth: 1))
        }
    }

    private func stepRow(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold)).foregroundStyle(MP.gold)
                .frame(width: 22, height: 22)
                .background(MP.overlay).clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(MP.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func importFileButton(_ actions: SourceImportActions) -> some View {
        Button { actions.importFile() } label: {
            Label("导入文件", systemImage: "doc.badge.plus")
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.onGradient)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(MP.gradient).clipShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func importURLButton(_ actions: SourceImportActions) -> some View {
        Button { actions.importURL() } label: {
            Label("粘贴链接", systemImage: "link.badge.plus")
                .font(.subheadline.weight(.semibold)).foregroundStyle(MP.textPrimary)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(MP.overlay).clipShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}
