import SwiftUI
import UIKit

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var store: SourceStore
    @Environment(\.dismiss) var dismiss
    @AppStorage("lyricTheme") private var themeRaw = LyricTheme.vivid.rawValue
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showLyrics = MockSeed.opensLyrics
    /// 封面提取色（nil 时回退哈希配色）；切歌时旧色保留到新色就绪再平滑过渡
    @State private var extractedPalette: [Color]?
    /// 上下滑/左右滑切歌的视觉反馈位移
    @State private var swipeOffset: CGSize = .zero
    @State private var swipeOpacity: Double = 1
    /// 首次打开播放页的手势提示（只出现一次，消失即永久不再显示）
    @AppStorage("swipeHintShown") private var swipeHintShown = false
    @State private var showSwipeHint = false
    @State private var showQueue = false
    @State private var hintPulse = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // 歌词/标题字号随 Dynamic Type 缩放（基准值为默认字号下的尺寸）
    @ScaledMetric(relativeTo: .largeTitle) private var vividLyricSize: CGFloat = 38
    @ScaledMetric(relativeTo: .title) private var classicLyricSize: CGFloat = 29
    @ScaledMetric(relativeTo: .title3) private var minimalLyricSize: CGFloat = 21
    @ScaledMetric(relativeTo: .largeTitle) private var preludeTitleSize: CGFloat = 30
    @ScaledMetric(relativeTo: .headline) private var previewVividSize: CGFloat = 19
    @ScaledMetric(relativeTo: .headline) private var previewClassicSize: CGFloat = 17
    @ScaledMetric(relativeTo: .subheadline) private var previewMinimalSize: CGFloat = 15
    @ScaledMetric(relativeTo: .body) private var neighborNearSize: CGFloat = 17
    @ScaledMetric(relativeTo: .subheadline) private var neighborFarSize: CGFloat = 15
    @ScaledMetric(relativeTo: .body) private var lyricSpacing: CGFloat = 12
    @ScaledMetric(relativeTo: .headline) private var previewMinHeight: CGFloat = 26

    private var isAccessibilityType: Bool { dynamicTypeSize.isAccessibilitySize }
    /// 大字体时放宽宽度封顶的倍数，避免字号被屏宽封死、也避免 AX 档溢出重叠
    private var typeCapFactor: CGFloat {
        switch dynamicTypeSize {
        case .accessibility3, .accessibility4, .accessibility5: return 1.65
        case .accessibility2: return 1.5
        case .accessibility1: return 1.35
        case .xxxLarge: return 1.2
        case .xxLarge: return 1.1
        default: return 1
        }
    }

    private var theme: LyricTheme { LyricTheme(rawValue: themeRaw) ?? .vivid }

    /// 氛围配色（仅背景光晕）：优先封面真取色，无封面回退粉金变体。
    /// 主按钮/进度/歌词状态/母题等 UI 色一律只用 MP.pink / MP.gold，
    /// 不随封面或哈希变色（DESIGN-REVIEW2 §5.1.6）。
    private var ambiencePalette: [Color] {
        if let extractedPalette, extractedPalette.count >= 2 {
            return extractedPalette
        }
        return hashPalette
    }

    /// 无封面时的粉金变体（深浅粉 × 金的组合，不引入蓝青绿等第三色相）
    private var hashPalette: [Color] {
        let deepPink = Color(red: 0.94, green: 0.36, blue: 0.50)
        let softPink = Color(red: 1.0, green: 0.62, blue: 0.68)
        let deepGold = Color(red: 0.91, green: 0.66, blue: 0.36)
        let palettes: [[Color]] = [
            [MP.pink, MP.gold],
            [MP.gold, MP.pink],
            [deepPink, MP.gold],
            [softPink, deepGold],
            [MP.pink, deepGold],
        ]
        let seed = abs((player.current?.uniqueKey ?? "").hashValue)
        return palettes[seed % palettes.count]
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let landscape = w > h
            ZStack {
                blurredBackground
                if landscape {
                    landscapeLayout(width: w, height: h)
                } else {
                    portraitLayout(width: w, height: h)
                }
                if showSwipeHint {
                    swipeHint
                        .transition(.opacity)
                }
                // toast 必须在 sheet 内也可见（根视图的被 sheet 挡住），含撤销按钮
                ToastOverlay()
            }
            .frame(width: w, height: h)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueue) { QueueView() }
        .onAppear {
            // 首次打开播放页才提示；Mock 截图模式不显示，保证截图干净
            guard !swipeHintShown, MockSeed.mode == nil else { return }
            withAnimation(.easeInOut(duration: 0.5)) { showSwipeHint = true }
            hintPulse = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                dismissSwipeHint()
            }
        }
        .task(id: player.current?.cover ?? "") {
            // 封面真取色：后台提取，就绪后 0.45s 平滑过渡；无封面回退哈希配色
            let cover = player.current?.cover
            let extracted = await CoverPaletteExtractor.palette(forCover: cover)
            if Task.isCancelled { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                extractedPalette = extracted
            }
        }
    }

    /// 竖屏：唱片直径随屏宽/屏高缩放，小屏（SE 667pt）也保证控制区完整可见
    private func portraitLayout(width w: CGFloat, height h: CGFloat) -> some View {
        let compact = h < 750
        let disc = max(196, min(w * 0.72, h * 0.34, 320))
        let pad: CGFloat = w > 600 ? 40 : 24
        let contentW = max(240, min(w, 680) - pad * 2)
        return VStack(spacing: 0) {
            header
            Spacer(minLength: compact ? 4 : 10)
            Group {
                if showLyrics {
                    lyricsArea(width: w)
                } else {
                    VStack(spacing: 0) {
                        discArea(diameter: disc)
                            // 切歌淡出只限图像层，歌词保持亮度（§5.1.3）
                            .opacity(swipeOpacity)
                        currentLyricPreview
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { dismissSwipeHint(); withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() } }
            .offset(swipeOffset)
            .gesture(swipeGesture)
            Spacer(minLength: compact ? 4 : 10)
            actionRow
            progress
            controls(compact: compact)
            if showLyrics {
                themePicker
                    .padding(.top, 4)
            }
        }
        .frame(width: contentW)
        .padding(.vertical, compact ? 6 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 横屏（iPhone 横置 / iPad 横置）：左唱片+操作，右信息与控制。
    /// 歌词余量 = 总高 − 其余控件实测总高（顶栏按长歌名实测、操作行按
    /// 单排/双排实宽判定、进度/控制/主题按固定最小高），取消固定扣 200pt；
    /// 盘径上限按左栏实高反推，文字放大时操作行变双排、顶栏变高，盘再缩；
    /// 左栏宽按音质/倒计时实宽分配，不跟盘径一起缩（DESIGN-REVIEW5 §5.1.1）
    private func landscapeLayout(width w: CGFloat, height h: CGFloat) -> some View {
        let short = h < 400
        let vPad: CGFloat = 20          // .padding(.vertical, 10) 上下
        let progressH: CGFloat = 52     // progress minHeight
        let controlsH: CGFloat = 70     // compact：62 + 上下各 4
        let themeH: CGFloat = 48        // themePicker 44 + 顶部 4
        let actionWidths = measureActionWidths()
        let twoRowW = max(actionWidths.row1, actionWidths.row2)
        // 盘径上限：短屏左栏还要放操作行（按双排 94pt 保底算）与主题；
        // 非短屏左栏只有唱片。320pt 双排+主题例：320-20-4-8-94-8-48=138pt
        let discCap: CGFloat = short
            ? h - vPad - 4 - 8 - 94 - (showLyrics ? 8 + themeH : 0)
            : h - vPad - 4
        let discPreferred = short
            ? max(120, min(h * 0.48, w * 0.32, 200))
            : max(160, min(h * 0.62, w * 0.36, 320))
        let disc = max(80, min(discPreferred, discCap))
        // 左栏宽：取盘径与双排操作行实宽的大者，保证音质/倒计时不被盘径压窄
        let leftW = short
            ? min(max(disc, twoRowW), max(disc, w - 240 - 28 - 64))
            : disc
        let rightW = max(240, min(560, w - leftW - 28 - 64))
        // 顶栏实高：长歌名折到两行时比 44 高，按标题实测算
        let headerH = measuredHeaderHeight(width: rightW)
        // 操作行实高：按所在栏实宽判定单排 48pt / 双排 94pt
        let actionH: CGFloat = actionWidths.single <= (short ? leftW : rightW) ? 48 : 94
        // 歌词余量：短屏右栏只有顶栏/歌词/进度/控制；非短屏另扣操作行与主题
        let lyricsH: CGFloat = short
            ? h - vPad - headerH - 4 - progressH - controlsH
            : h - vPad - headerH - 4 - actionH - progressH - controlsH
                - (showLyrics ? themeH : 0)
        return HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 8) {
                discArea(diameter: disc, expand: false)
                    .contentShape(Rectangle())
                    .onTapGesture { dismissSwipeHint(); withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() } }
                    .offset(swipeOffset)
                    .gesture(swipeGesture)
                // 短屏：操作行与主题移到左栏，右栏只留歌词+进度+控制
                if short {
                    actionRow
                    if showLyrics { themePicker }
                }
            }
            .frame(width: leftW)
            VStack(spacing: 0) {
                header
                Spacer(minLength: 4)
                if showLyrics {
                    // 槽位预算按此实测高度收邻句，不足时正文内部收句读完
                    lyricsArea(width: rightW, landscape: true)
                        .frame(height: max(60, lyricsH))
                        .contentShape(Rectangle())
                        .onTapGesture { dismissSwipeHint(); withAnimation(.easeInOut(duration: 0.3)) { showLyrics = false } }
                        .gesture(swipeGesture)
                } else {
                    currentLyricPreview
                        .gesture(swipeGesture)
                    Spacer(minLength: 4)
                }
                if !short {
                    actionRow
                }
                progress
                controls(compact: true)
                if showLyrics, !short {
                    themePicker
                        .padding(.top, 4)
                }
            }
            .frame(width: rightW)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 操作行实测宽（与渲染同一字体计量）：收藏/加歌单各 44，
    /// 音质胶囊 = 图标 + 文字 + 两侧边距，倒计时 = 图标 + 剩余时间文字。
    private struct ActionWidths { let single: CGFloat; let row1: CGFloat; let row2: CGFloat }

    private func measureActionWidths() -> ActionWidths {
        let captionSize = UIFont.preferredFont(forTextStyle: .caption1).pointSize
        let qualityTextW = measuredTextSize(
            player.quality, fontSize: captionSize, weight: .semibold,
            tracking: 0, lineSpacing: 0, width: .greatestFiniteMagnitude).width
        let qualityW = max(44, 20 + 4 + qualityTextW + 26)
        var sleepW: CGFloat = 44
        if player.sleepEndsAt != nil {
            let timerTextW = measuredTextSize(
                formatTime(player.sleepRemaining), fontSize: captionSize,
                weight: .regular, tracking: 0, lineSpacing: 0,
                width: .greatestFiniteMagnitude).width
            sleepW = max(44, 20 + 3 + timerTextW)
        }
        // 单排：收藏 44 + 加歌单 44 + 间隔 8 + 音质 + 倒计时 + 队列 44 + 歌词 44
        let single = 44 + 44 + 8 + qualityW + 2 + sleepW + 2 + 44 + 2 + 44
        // 双排上行：收藏 + 加歌单 + 音质；下行：倒计时 + 队列 + 歌词
        let row1 = 44 + 44 + 8 + qualityW
        let row2 = sleepW + 2 + 44 + 2 + 44
        return ActionWidths(single: single, row1: row1, row2: row2)
    }

    /// 顶栏实高：按钮 44 保底；长歌名折行时按标题实测行高 + 副行计
    private func measuredHeaderHeight(width: CGFloat) -> CGFloat {
        guard let song = player.current else { return 44 }
        let titleSize = UIFont.preferredFont(forTextStyle: .headline).pointSize
        let titleH = estimatedHeight(
            song.title, fontSize: titleSize, width: max(1, width - 88),
            maxLines: isAccessibilityType ? 3 : 2, lineSpacing: 0,
            tracking: 0, weight: .semibold)
        let subtitleH = UIFont.preferredFont(forTextStyle: .caption1).lineHeight
        return max(44, titleH + 2 + subtitleH)
    }


    // MARK: - 首次手势提示（Apple 式 coach mark：呼吸箭头 + 玻璃胶囊，不挡操作）

    private var swipeHint: some View {
        VStack(spacing: 14) {
            Image(systemName: "chevron.up")
                .font(.system(size: 22, weight: .semibold))
                .offset(y: hintPulse ? -7 : 0)
                .opacity(hintPulse ? 0.45 : 0.9)
            Text("上下滑切歌")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
            Image(systemName: "chevron.down")
                .font(.system(size: 22, weight: .semibold))
                .offset(y: hintPulse ? 7 : 0)
                .opacity(hintPulse ? 0.45 : 0.9)
        }
        .foregroundStyle(.white.opacity(0.85))
        .shadow(color: .black.opacity(0.35), radius: 8)
        .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: hintPulse)
        .allowsHitTesting(false)
    }

    private func dismissSwipeHint() {
        guard showSwipeHint else { return }
        swipeHintShown = true
        withAnimation(.easeOut(duration: 0.4)) { showSwipeHint = false }
    }

    // MARK: - 上下滑切歌（上滑下一曲，下滑上一曲，左右滑同理）

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                if showSwipeHint { dismissSwipeHint() }
                let t = value.translation
                // 只跟随主导方向，位移阻尼 0.45 并封顶，避免画面被拖飞
                if abs(t.height) >= abs(t.width) {
                    swipeOffset = CGSize(width: 0,
                                         height: max(-90, min(90, t.height * 0.45)))
                } else {
                    swipeOffset = CGSize(width: max(-90, min(90, t.width * 0.45)),
                                         height: 0)
                }
            }
            .onEnded { value in
                let t = value.translation
                let vertical = abs(t.height) >= abs(t.width)
                let amount = vertical ? t.height : t.width
                guard abs(amount) >= 60 else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        swipeOffset = .zero
                    }
                    return
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if amount < 0 {
                    player.next()
                } else {
                    player.previous(force: true)
                }
                // 旧画面顺势滑出淡掉，新歌画面淡入回位
                withAnimation(.easeOut(duration: 0.18)) {
                    swipeOffset = vertical
                        ? CGSize(width: 0, height: amount < 0 ? -110 : 110)
                        : CGSize(width: amount < 0 ? -110 : 110, height: 0)
                    swipeOpacity = 0.2
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    swipeOffset = .zero
                    withAnimation(.easeInOut(duration: 0.3)) { swipeOpacity = 1 }
                }
            }
    }

    // MARK: - 背景：封面模糊 + 光晕

    private var blurredBackground: some View {
        ZStack {
            MP.bg.ignoresSafeArea()
            CachedCover(cover: player.current?.cover) {
                Color.clear
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .ignoresSafeArea()
            .blur(radius: 70)
            .opacity(0.55)
            if theme != .minimal {
                ZStack {
                    Circle().fill(ambiencePalette[0]).frame(width: 320, height: 320)
                        .offset(x: -140, y: -280)
                    Circle().fill(ambiencePalette[1]).frame(width: 280, height: 280)
                        .offset(x: 160, y: 320)
                }
                .blur(radius: 100)
                .opacity(theme == .vivid ? 0.28 : 0.18)
                .ignoresSafeArea()
            }
            // 统一深色衬底盖在光晕之上：字下局部亮度不被光晕抬高，
            // 浅色封面下歌词/控件也达标，封面色只留在氛围层（§5.1.3）
            Color.black.opacity(0.58).ignoresSafeArea()
        }
        // 配色随歌曲平滑过渡，不瞬间跳变（只动画颜色/透明度，不动布局）
        .animation(.easeInOut(duration: 0.45), value: player.current?.uniqueKey)
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.headline.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            Spacer()
            VStack(spacing: 2) {
                Text(player.current?.title ?? "")
                    .font(.headline)
                    .lineLimit(isAccessibilityType ? 3 : 2)
                    .multilineTextAlignment(.center)
                // 状态词只在这里出现一次：失败=暂无音源、缓冲=加载中（P0-2）
                Text(headerSubtitle)
                    .font(.caption).foregroundStyle(headerSubtitleColor)
                    .lineLimit(isAccessibilityType ? 2 : 1)
                    .truncationMode(.tail)
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
    }

    private var headerSubtitle: String {
        guard let song = player.current else { return "" }
        return player.currentDisplayState == .playing
            ? song.artist
            : "\(player.currentDisplayState.label) · \(song.artist)"
    }

    private var headerSubtitleColor: Color {
        switch player.currentDisplayState {
        // 白封面模型下粉色小字约 4.3:1 不过线，金色约 6.8:1（P0-3）
        case .unavailable, .paused: return MP.gold
        case .loading, .playing: return MP.textSecondary
        }
    }

    // MARK: - 黑胶唱片（点按切换歌词）

    private func discArea(diameter: CGFloat, expand: Bool = true) -> some View {
        ZStack(alignment: .topTrailing) {
            VinylDisc(cover: player.current?.cover, isPlaying: player.visualPlaying,
                      accent: MP.pink, diameter: diameter)
                .frame(width: diameter, height: diameter)
            tonearm(scale: diameter / 262)
                .offset(x: -diameter * 0.07, y: -6)
        }
        .frame(width: diameter, height: diameter)
        .frame(maxWidth: expand ? .infinity : diameter)
        .padding(.top, 4)
    }

    private func tonearm(scale: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Capsule()
                .fill(Color.white.opacity(0.65))
                .frame(width: 7, height: 118)
                .offset(y: 14)
            Circle()
                .fill(Color(white: 0.85))
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.5), radius: 5)
            Circle().fill(MP.pink).frame(width: 9, height: 9)
                .offset(y: 124)
        }
        .scaleEffect(scale, anchor: .top)
        .rotationEffect(.degrees(player.visualPlaying ? 14 : -4), anchor: .top)
        .animation(.easeInOut(duration: 0.7), value: player.visualPlaying)
    }

    @ViewBuilder
    private var currentLyricPreview: some View {
        let idx = player.currentLyricIndex
        Group {
            if idx >= 0, idx < player.lyrics.count {
                previewLine(player.lyrics[idx].text)
            } else {
                Text(player.lyricsLoading ? "歌词加载中…"
                     : (player.lyrics.isEmpty
                        ? (player.lyricState == .emptyConfirmed ? "暂无歌词" : "暂未获取到歌词")
                        : (player.current?.album ?? "")))
                    .font(.subheadline).foregroundStyle(MP.textSecondary)
                    .lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .frame(minHeight: min(previewMinHeight, 72))
        .padding(.top, 14)
        .animation(.easeInOut(duration: 0.3), value: idx)
    }

    /// 唱片下当前行预览，跟随主题并带逐字填充；
    /// 遮罩与否按预览实宽实测行数决定：只有真正单行才逐字填充，
    /// 折行时整句高亮，不让矩形遮罩同时点亮两行左侧（§5.1.5）
    @ViewBuilder
    private func previewLine(_ text: String) -> some View {
        GeometryReader { geo in
            if lineProgress >= 1
                || previewLineCount(text, width: geo.size.width) > 1 {
                previewText(text, bright: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                karaokeText(progress: lineProgress) { bright in
                    previewText(text, bright: bright)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// 预览实际行数：与渲染同一字重/字距（极简 2pt），按预览实宽量高 ÷ 单行行高
    private func previewLineCount(_ text: String, width: CGFloat) -> Int {
        let fontSize = previewFontSize()
        let weight: Font.Weight
        let tracking: CGFloat
        switch theme {
        case .vivid: weight = .heavy; tracking = 0
        case .classic: weight = .semibold; tracking = 0
        case .minimal: weight = .light; tracking = 2
        }
        let size = measuredTextSize(text, fontSize: fontSize, weight: weight,
                                    tracking: tracking, lineSpacing: 0,
                                    width: max(width, 1))
        let lineHeight = max(1, uiFont(size: fontSize, weight: weight).lineHeight)
        return max(1, Int(ceil(size.height / lineHeight)))
    }

    private func previewFontSize() -> CGFloat {
        switch theme {
        case .vivid: return previewVividSize
        case .classic: return previewClassicSize
        case .minimal: return previewMinimalSize
        }
    }

    @ViewBuilder
    private func previewText(_ text: String, bright: Bool) -> some View {
        switch theme {
        case .vivid:
            Text(text)
                .font(.system(size: previewVividSize, weight: .heavy))
                .foregroundStyle(bright ? Color.white : MP.textSecondary)
                .lineLimit(isAccessibilityType ? 2 : 1)
                .minimumScaleFactor(isAccessibilityType ? 1 : 0.7)
        case .classic:
            Text(text)
                .font(.system(size: previewClassicSize, weight: .semibold))
                .foregroundStyle(bright ? Color.white.opacity(0.95) : MP.textSecondary)
                .lineLimit(isAccessibilityType ? 2 : 1)
                .minimumScaleFactor(isAccessibilityType ? 1 : 0.7)
        case .minimal:
            Text(text)
                .font(.system(size: previewMinimalSize, weight: .light))
                .tracking(2)
                .foregroundStyle(bright ? Color.white.opacity(0.9) : MP.textSecondary)
                .lineLimit(isAccessibilityType ? 2 : 1)
                .minimumScaleFactor(isAccessibilityType ? 1 : 0.7)
        }
    }

    // MARK: - 逐字歌词填充（模拟卡拉 OK：按行内进度从左到右点亮）

    /// 当前行唱到的比例：(now - 本行时间) / (下一行时间 - 本行时间)，
    /// 最后一行或时长未知按 4 秒估。时间观察器 0.25s 更新一次，
    /// 填充宽度用 0.25s 线性动画衔接，视觉上连续滑动。
    private var lineProgress: Double {
        let idx = player.currentLyricIndex
        guard idx >= 0, idx < player.lyrics.count else { return 0 }
        let start = player.lyrics[idx].time
        let end = idx + 1 < player.lyrics.count ? player.lyrics[idx + 1].time : start + 4
        let span = max(end - start, 0.1)
        return min(max((player.currentTime - start) / span, 0), 1)
    }

    /// 暗底字 + 亮字遮罩：亮字只露出左侧 progress 比例的宽度。
    /// 两层同字同排版，遮罩按文本实际宽度裁切，多行/居中/左对齐都不错位。
    @ViewBuilder
    private func karaokeText<Content: View>(
        progress: Double,
        @ViewBuilder content: @escaping (Bool) -> Content
    ) -> some View {
        ZStack(alignment: theme == .classic ? .leading : .center) {
            content(false)
            content(true)
                .mask(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle()
                            .frame(width: max(0, geo.size.width * progress))
                            .frame(maxWidth: .infinity, maxHeight: .infinity,
                                   alignment: .leading)
                    }
                }
                .animation(.linear(duration: 0.25), value: progress)
        }
    }

    // MARK: - 歌词（C 炫彩大字默认，A/B 可切换）

    @ViewBuilder
    private func lyricsArea(width w: CGFloat, landscape: Bool = false) -> some View {
        if player.lyrics.isEmpty {
            if player.lyricsLoading {
                VStack(spacing: 14) {
                    ProgressView().tint(MP.pink).scaleEffect(1.3)
                    Text("歌词加载中…").foregroundStyle(MP.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 已知无词只留一句准确说明 + 至多一枚母题（EmptyState 自带）：
                // 顶栏已显示歌名，这里不再重复歌名、不叠封面缩图，
                // 坏图也不再多一枚母题；横屏左栏已有唱片，右侧只留状态文字
                let statusText = player.lyricState == .emptyConfirmed
                    ? "暂无歌词" : "暂未获取到歌词"
                if landscape {
                    Text(statusText)
                        .font(.subheadline).foregroundStyle(MP.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyStateView(title: statusText, detail: "")
                        .frame(maxWidth: .infinity)
                        .animation(.easeInOut(duration: 0.3), value: theme)
                }
            }
        } else {
            // 槽位按可用高度预算（P0-1）：先扣实际间距，再按估算行高
            // 决定保留几句邻词——先收远邻、再收近邻，总高不超视口
            // （300pt 视口在默认/XXXL/AX3 下都放得下）。
            // 有富余时槽位向原期望高度扩张保稳定，扩张总量封顶在可用高度内。
            GeometryReader { geo in
                let idx = player.currentLyricIndex
                let isPrelude = !(idx >= 0 && idx < player.lyrics.count)
                let currentText = isPrelude ? (player.current?.title ?? "")
                                            : player.lyrics[idx].text
                let layout = lyricLayout(idx: idx, isPrelude: isPrelude,
                                         currentText: currentText, width: w,
                                         available: geo.size.height,
                                         textWidth: max(1, geo.size.width))
                if layout.overflow > 0 {
                    // 邻句收完、正文仍超高：纵向滚动读到末字。
                    // 纵向拖动归 ScrollView，横向切歌仍走外层 swipeGesture；
                    // 竖直滚动不误触切歌（DESIGN-REVIEW5 §5.1.1）
                    ScrollView(.vertical, showsIndicators: true) {
                        lyricLinesStack(idx: idx, isPrelude: isPrelude,
                                        currentText: currentText, width: w,
                                        layout: layout)
                    }
                } else {
                    lyricLinesStack(idx: idx, isPrelude: isPrelude,
                                    currentText: currentText, width: w,
                                    layout: layout)
                }
            }
        }
    }

    /// 歌词行栈（当前句 + 保留的邻句），供正常排布与超高滚动共用
    @ViewBuilder
    private func lyricLinesStack(idx: Int, isPrelude: Bool, currentText: String,
                                 width w: CGFloat, layout: LyricLayout) -> some View {
        VStack(alignment: theme == .classic ? .leading : .center,
               spacing: layout.spacing) {
            if layout.showFar {
                neighborLine(idx - 2, far: true, width: w)
                    .frame(minHeight: layout.farPrevSlot,
                           alignment: theme == .classic ? .leading : .center)
            }
            if layout.showNear {
                neighborLine(idx - 1, far: false, width: w)
                    .frame(minHeight: layout.nearPrevSlot,
                           alignment: theme == .classic ? .leading : .center)
            }
            Group {
                if isPrelude {
                    // 前奏：不提前点亮首句，当前槽显示歌名
                    Text(currentText)
                        .font(.system(size: layout.currentSize, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                } else {
                    currentLine(currentText, width: w,
                                progress: lineProgress,
                                fontSize: layout.currentSize)
                }
            }
            .frame(minHeight: layout.currentSlot,
                   alignment: theme == .classic ? .leading : .center)
            if layout.showNear {
                neighborLine(idx + 1, far: false, width: w)
                    .frame(minHeight: layout.nearNextSlot,
                           alignment: theme == .classic ? .leading : .center)
            }
            if layout.showFar {
                neighborLine(idx + 2, far: true, width: w)
                    .frame(minHeight: layout.farNextSlot,
                           alignment: theme == .classic ? .leading : .center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: theme == .classic ? .leading : .center)
        .multilineTextAlignment(theme == .classic ? .leading : .center)
        .animation(.easeInOut(duration: 0.35), value: idx)
        .animation(.easeInOut(duration: 0.3), value: theme)
        .animation(.easeInOut(duration: 0.35), value: layout.showFar)
        .animation(.easeInOut(duration: 0.35), value: layout.showNear)
    }

    /// 歌词槽位预算结果：保留几句邻词 + 每槽高度 + 当前句字号；
    /// overflow > 0 表示邻句收完、字号收到 17pt 后正文仍超高，
    /// 需纵向滚动读到末字
    private struct LyricLayout {
        let showFar: Bool
        let showNear: Bool
        let spacing: CGFloat
        let currentSize: CGFloat
        let farPrevSlot: CGFloat
        let nearPrevSlot: CGFloat
        let currentSlot: CGFloat
        let nearNextSlot: CGFloat
        let farNextSlot: CGFloat
        let overflow: CGFloat
    }

    /// 按可用高度预算槽位：扣实际间距，按估算行高先收远邻、再收近邻；
    /// 富余空间让槽位向期望高度扩张，扩张后总高（含间距）不超可用高度。
    private func lyricLayout(idx: Int, isPrelude: Bool, currentText: String,
                             width w: CGFloat, available: CGFloat,
                             textWidth: CGFloat) -> LyricLayout {
        let spacing = min(theme == .minimal ? lyricSpacing + 2 : lyricSpacing, 24)
        let baseSize = isPrelude
            ? min(preludeTitleSize, max(24, min(w * 0.085, 34)) * typeCapFactor)
            : lyricFontSize(width: w)
        let currentLineSpacing: CGFloat = theme == .vivid ? 6
            : (theme == .classic ? 5 : 8)
        let currentTracking: CGFloat = !isPrelude && theme == .minimal ? 3 : 0
        var currentSize = baseSize
        var estCurrent = estimatedHeight(currentText, fontSize: currentSize,
                                         width: textWidth,
                                         maxLines: isPrelude ? 3 : nil,
                                         lineSpacing: currentLineSpacing,
                                         tracking: currentTracking)
        // 单句本身就超高（极长句+大字体）：缩小字号保整句放得下，不被控件遮
        if estCurrent > available, available > 0 {
            currentSize = max(17, baseSize * available / estCurrent)
            estCurrent = estimatedHeight(currentText, fontSize: currentSize,
                                         width: textWidth,
                                         maxLines: isPrelude ? 3 : nil,
                                         lineSpacing: currentLineSpacing,
                                         tracking: currentTracking)
        }
        let estFarPrev = estimatedNeighborHeight(idx - 2, far: true, width: textWidth)
        let estNearPrev = estimatedNeighborHeight(idx - 1, far: false, width: textWidth)
        let estNearNext = estimatedNeighborHeight(idx + 1, far: false, width: textWidth)
        let estFarNext = estimatedNeighborHeight(idx + 2, far: true, width: textWidth)
        // 先收远邻、再收近邻：按估算行高+实际间距判定，不再按字号档一刀切
        let showFar = estCurrent + estNearPrev + estNearNext
            + estFarPrev + estFarNext + spacing * 4 <= available
        let showNear = showFar || estCurrent + estNearPrev + estNearNext
            + spacing * 2 <= available
        let desiredCurrent = max(estCurrent,
                                 min(available * 0.55,
                                     max(88, available * 0.36) * typeCapFactor))
        let ests: [CGFloat] = showFar
            ? [estFarPrev, estNearPrev, estCurrent, estNearNext, estFarNext]
            : (showNear ? [estNearPrev, estCurrent, estNearNext] : [estCurrent])
        let desireds: [CGFloat] = showFar
            ? [desiredNeighborSlot(estFarPrev, available: available),
               desiredNeighborSlot(estNearPrev, available: available),
               desiredCurrent,
               desiredNeighborSlot(estNearNext, available: available),
               desiredNeighborSlot(estFarNext, available: available)]
            : (showNear
               ? [desiredNeighborSlot(estNearPrev, available: available),
                  desiredCurrent,
                  desiredNeighborSlot(estNearNext, available: available)]
               : [desiredCurrent])
        let gaps = CGFloat(max(ests.count - 1, 0)) * spacing
        let leftover = max(0, available - gaps - ests.reduce(0, +))
        let extra = desireds.reduce(0, +) - ests.reduce(0, +)
        let expand = extra > 0 ? min(1, leftover / extra) : 0
        return LyricLayout(
            showFar: showFar, showNear: showNear, spacing: spacing,
            currentSize: currentSize,
            farPrevSlot: slotHeight(estFarPrev,
                                    desired: desiredNeighborSlot(estFarPrev,
                                                                 available: available),
                                    expand: expand),
            nearPrevSlot: slotHeight(estNearPrev,
                                     desired: desiredNeighborSlot(estNearPrev,
                                                                  available: available),
                                     expand: expand),
            currentSlot: slotHeight(estCurrent, desired: desiredCurrent,
                                    expand: expand),
            nearNextSlot: slotHeight(estNearNext,
                                     desired: desiredNeighborSlot(estNearNext,
                                                                  available: available),
                                     expand: expand),
            farNextSlot: slotHeight(estFarNext,
                                    desired: desiredNeighborSlot(estFarNext,
                                                                 available: available),
                                    expand: expand),
            // 邻句收完仍超高：正文槽保持实测全高，由外层纵向滚动读完
            overflow: max(0, estCurrent - available))
    }

    /// 邻句期望槽高（空间富余时扩张到此为止，与旧固定槽位同公式）
    private func desiredNeighborSlot(_ est: CGFloat, available: CGFloat) -> CGFloat {
        max(est, min(available * 0.22, max(38, available * 0.13) * typeCapFactor))
    }

    /// 槽高 = 估算行高 + 按富余比例分到的扩张量；总和（含间距）不超可用高度
    private func slotHeight(_ est: CGFloat, desired: CGFloat, expand: CGFloat) -> CGFloat {
        est + max(0, desired - est) * expand
    }

    private func neighborFontSize(far: Bool) -> CGFloat {
        min(far ? neighborFarSize
                : (theme == .minimal ? neighborFarSize : neighborNearSize),
            19 * typeCapFactor)
    }

    /// 真实排版测量（§5.1.1）：用与正文相同字体/字重/字距/行距的
    /// NSAttributedString 量宽高，不再用 Unicode 标量估宽。
    private func uiFont(size: CGFloat, weight: Font.Weight) -> UIFont {
        let w: UIFont.Weight
        switch weight {
        case .heavy: w = .heavy
        case .bold: w = .bold
        case .semibold: w = .semibold
        case .light: w = .light
        case .regular: w = .regular
        default: w = .regular
        }
        return UIFont.systemFont(ofSize: size, weight: w)
    }

    private func measuredTextSize(_ text: String, fontSize: CGFloat,
                                  weight: Font.Weight, tracking: CGFloat,
                                  lineSpacing: CGFloat, width: CGFloat) -> CGSize {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: uiFont(size: fontSize, weight: weight),
            .kern: tracking,
            .paragraphStyle: style,
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let rect = attributed.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil)
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    private func currentWeight() -> Font.Weight {
        switch theme {
        case .vivid: return .heavy
        case .classic: return .semibold
        case .minimal: return .light
        }
    }

    /// 单行实测宽度
    private func estimatedTextWidth(_ text: String, fontSize: CGFloat,
                                    tracking: CGFloat) -> CGFloat {
        measuredTextSize(text, fontSize: fontSize, weight: currentWeight(),
                         tracking: tracking, lineSpacing: 0,
                         width: .greatestFiniteMagnitude).width
    }

    /// 实测文本高度：按实测折行，行高含行距
    private func estimatedHeight(_ text: String, fontSize: CGFloat, width: CGFloat,
                                 maxLines: Int?, lineSpacing: CGFloat,
                                 tracking: CGFloat,
                                 weight: Font.Weight? = nil) -> CGFloat {
        let w = weight ?? currentWeight()
        let size = measuredTextSize(text, fontSize: fontSize, weight: w,
                                    tracking: tracking, lineSpacing: lineSpacing,
                                    width: max(width, 1))
        guard let maxLines else { return size.height }
        let lineHeight = fontSize * 1.25 + lineSpacing
        return min(size.height, CGFloat(maxLines) * lineHeight)
    }

    /// 邻句估算高度；越界（首尾/前奏）按单行占位，保当前句位置稳定
    private func estimatedNeighborHeight(_ i: Int, far: Bool, width: CGFloat) -> CGFloat {
        let size = neighborFontSize(far: far)
        guard i >= 0, i < player.lyrics.count else { return size * 1.25 }
        return estimatedHeight(player.lyrics[i].text, fontSize: size, width: width,
                               maxLines: 2, lineSpacing: 0, tracking: 0,
                               weight: far ? .regular : .semibold)
    }

    /// 邻句：实色次文字（白封面模型约 5.5:1，过 4.5 线），
    /// 远近靠字号/字重区分，不再用 45%/65% 白压对比度（P0-3）；越界空占位保槽位
    @ViewBuilder
    private func neighborLine(_ i: Int, far: Bool, width w: CGFloat) -> some View {
        if i >= 0, i < player.lyrics.count {
            Text(player.lyrics[i].text)
                .font(.system(size: neighborFontSize(far: far),
                              weight: far ? .regular : .semibold))
                .foregroundStyle(MP.textSecondary)
                .lineLimit(2)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    /// 当前歌词行：单行保留逐字填充；折行时整句高亮
    /// （矩形遮罩盖多行会让各行左边同时变亮，误导唱到哪了）。
    @ViewBuilder
    private func currentLine(_ text: String, width w: CGFloat, progress: Double = 1,
                             fontSize: CGFloat) -> some View {
        if progress >= 1 || !isSingleLine(text, width: w, fontSize: fontSize) {
            currentLineText(text, width: w, bright: true, fontSize: fontSize)
        } else {
            karaokeText(progress: progress) { bright in
                currentLineText(text, width: w, bright: bright, fontSize: fontSize)
            }
        }
    }

    /// 当前句字号：@ScaledMetric 随 Dynamic Type 缩放，
    /// 上限为原屏宽基准 × typeCapFactor，大字体变大但不溢出重叠
    private func lyricFontSize(width w: CGFloat) -> CGFloat {
        switch theme {
        case .vivid: return min(vividLyricSize, max(27, min(w * 0.098, 42)) * typeCapFactor)
        case .classic: return min(classicLyricSize, max(22, min(w * 0.075, 32)) * typeCapFactor)
        case .minimal: return min(minimalLyricSize, max(18, min(w * 0.055, 24)) * typeCapFactor)
        }
    }

    /// 估算是否单行放得下（与槽位预算共用估宽，偏保守：
    /// 宁可整句高亮也不误用遮罩）
    private func isSingleLine(_ text: String, width w: CGFloat, fontSize: CGFloat) -> Bool {
        estimatedTextWidth(text, fontSize: fontSize,
                           tracking: theme == .minimal ? 3 : 0)
            <= max(200, min(w, 680) - 56)
    }

    @ViewBuilder
    private func currentLineText(_ text: String, width w: CGFloat, bright: Bool,
                                 fontSize: CGFloat) -> some View {
        switch theme {
        case .vivid:
            Text(text)
                .font(.system(size: fontSize, weight: .heavy))
                .foregroundStyle(bright ? Color.white : MP.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(6)
        case .classic:
            Text(text)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(bright ? Color.white : MP.textSecondary)
                .lineSpacing(5)
        case .minimal:
            Text(text)
                .font(.system(size: fontSize, weight: .light))
                .tracking(3)
                .foregroundStyle(bright ? Color.white.opacity(0.95) : MP.textSecondary)
                .lineSpacing(8)
        }
    }

    // MARK: - 操作行：收藏 / 加歌单 / 音质 / 定时 / 队列 / 歌词
    // 单排放不下（小屏、大字体、定时倒计时）时分两排，
    // 每项触区始终 >=44，不截断、不重叠（P0-1）

    private var actionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                favoriteAndPlaylist
                Spacer(minLength: 8)
                qualityMenu
                sleepMenu
                queueButton
                lyricsButton
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    favoriteAndPlaylist
                    Spacer(minLength: 8)
                    qualityMenu
                }
                HStack(spacing: 2) {
                    sleepMenu
                    queueButton
                    lyricsButton
                    Spacer(minLength: 8)
                }
            }
        }
        .frame(minHeight: 44)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var favoriteAndPlaylist: some View {
        if let song = player.current {
            Button {
                let was = store.isFavorite(song)
                store.toggleFavorite(song)
                player.showToast(was ? "已取消收藏" : "已收藏")
            } label: {
                Image(systemName: store.isFavorite(song) ? "heart.fill" : "heart")
                    .font(.system(size: 21))
                    .foregroundStyle(store.isFavorite(song) ? MP.pink : .white.opacity(0.85))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(store.isFavorite(song) ? "取消收藏" : "收藏")
            AddToPlaylistControl(song: song)
        }
    }

    private var qualityMenu: some View {
        Menu {
            ForEach(["128k", "320k", "flac"], id: \.self) { q in
                Button {
                    player.setQuality(q)
                } label: {
                    if player.quality == q {
                        Label(q, systemImage: "checkmark")
                    } else {
                        Text(q)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                Text(player.quality)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 13).frame(minWidth: 44, minHeight: 44)
            .background(Color.white.opacity(0.09))
            .clipShape(Capsule())
            .contentShape(Rectangle())
        }
        .accessibilityLabel("音质，当前 \(player.quality)")
    }

    private var sleepMenu: some View {
        Menu {
            Button("关闭") { player.setSleepTimer(minutes: nil) }
            ForEach([15, 30, 45, 60], id: \.self) { m in
                Button("\(m) 分钟后停止") { player.setSleepTimer(minutes: m) }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: player.sleepEndsAt == nil
                      ? "moon.zzz" : "moon.zzz.fill")
                if player.sleepEndsAt != nil {
                    Text(formatTime(player.sleepRemaining))
                        .font(.caption.monospacedDigit())
                }
            }
            .font(.system(size: 17))
            .foregroundStyle(player.sleepEndsAt == nil
                             ? .white.opacity(0.85) : MP.gold)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(player.sleepEndsAt == nil
                            ? "睡眠定时"
                            : "睡眠定时，剩余 \(formatTime(player.sleepRemaining))")
    }

    private var queueButton: some View {
        Button { showQueue = true } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 19))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("播放队列")
    }

    private var lyricsButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() }
        } label: {
            Image(systemName: showLyrics ? "opticaldisc" : "text.quote")
                .font(.system(size: 19))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(showLyrics ? "关闭歌词" : "查看歌词")
    }

    // MARK: - 进度 / 控制

    private var progress: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : player.currentTime },
                    set: { scrubValue = $0 }),
                in: 0...max(player.duration, 1),
                onEditingChanged: { editing in
                    scrubbing = editing
                    if !editing { player.seek(to: scrubValue) }
                })
            .tint(MP.pink)
            HStack {
                Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(MP.textSecondary)
        }
        .frame(minHeight: 52)
    }

    private func controls(compact: Bool) -> some View {
        HStack {
            Button {
                player.shuffle.toggle()
                player.showToast(player.shuffle ? "随机播放开" : "随机播放关")
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 19))
                    .foregroundStyle(player.shuffle ? MP.pink : .white.opacity(0.65))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 32)).foregroundStyle(.white)
                    .frame(width: 52, height: 52).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            Spacer()
            Button { player.toggle() } label: {
                ZStack {
                    // 播放页唯一渐变给主键；图标用深色，亮封面取色下也达标
                    Circle().fill(LinearGradient(
                        colors: [MP.pink, MP.gold],
                        startPoint: .leading, endPoint: .trailing))
                        .frame(width: compact ? 62 : 74, height: compact ? 62 : 74)
                        .shadow(color: MP.pink.opacity(0.55), radius: 20, y: 6)
                    // 加载/缓冲转圈；缓冲中可暂停，给暂停图标；
                    // 失败显示重试图标，不冒充可直接播放（P0-2）
                    if player.currentDisplayState == .loading, !player.isBuffering {
                        ProgressView().tint(MP.onGradient).scaleEffect(1.2)
                    } else {
                        Image(systemName: player.currentDisplayState == .loading
                              ? "pause.fill"
                              : player.currentDisplayState.playButtonSymbol)
                            .font(.system(size: compact ? 25 : 30, weight: .bold))
                            .foregroundStyle(MP.onGradient)
                            .offset(x: player.currentDisplayState == .paused ? 2 : 0)
                    }
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(
                player.currentDisplayState == .loading && player.isBuffering
                    ? "暂停" : player.currentDisplayState.playButtonLabel)
            // 纯解析（未缓冲）不可操作：转圈且禁用，与迷你条一致
            .disabled(player.currentDisplayState == .loading && !player.isBuffering)
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 32)).foregroundStyle(.white)
                    .frame(width: 52, height: 52).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            Spacer()
            Button {
                player.repeatOne.toggle()
                player.showToast(player.repeatOne ? "单曲循环开" : "单曲循环关")
            } label: {
                Image(systemName: player.repeatOne ? "repeat.1" : "repeat")
                    .font(.system(size: 19))
                    .foregroundStyle(player.repeatOne ? MP.pink : .white.opacity(0.65))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
        }
        .frame(minHeight: compact ? 62 : 74)
        .padding(.vertical, compact ? 4 : 8)
    }

    private var themePicker: some View {
        Picker("歌词主题", selection: $themeRaw) {
            ForEach(LyricTheme.allCases) { t in
                Text(t.rawValue).tag(t.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 44)
    }
}

// MARK: - 旋转黑胶唱片

struct VinylDisc: View {
    let cover: String?
    let isPlaying: Bool
    let accent: Color
    var diameter: CGFloat = 262
    @State private var angle: Double = 0
    @State private var lastTick: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { context in
            disc
                .rotationEffect(.degrees(angle))
                .onChange(of: context.date) { now in
                    if let last = lastTick {
                        angle += now.timeIntervalSince(last) * 20 // 20°/s，一圈 18 秒
                    }
                    lastTick = now
                }
        }
        .onChange(of: isPlaying) { playing in
            if !playing { lastTick = nil }
        }
    }

    private var disc: some View {
        ZStack {
            // 实色盘面 + 细环：播放页唯一 UI 渐变只留给播放主键
            Circle()
                .fill(Color(white: 0.07))
                .shadow(color: .black.opacity(0.65), radius: 26, y: 12)
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
            // 唱片纹路
            ForEach([0.92, 0.82, 0.72, 0.62], id: \.self) { scale in
                Circle()
                    .stroke(Color.white.opacity(0.07), lineWidth: 1)
                    .scaleEffect(scale)
            }
            Circle()
                .stroke(accent.opacity(0.35), lineWidth: 1.5)
                .scaleEffect(0.97)
                .animation(.easeInOut(duration: 0.45), value: accent)
            // 中心封面
            CachedCover(cover: cover) {
                ZStack {
                    MP.overlay
                    ArcMotif(size: diameter * 0.64 * 0.62)
                }
            }
            .frame(width: diameter * 0.64, height: diameter * 0.64)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
            // 中心孔
            Circle().fill(MP.bg)
                .frame(width: diameter * 0.07, height: diameter * 0.07)
            Circle().stroke(Color.white.opacity(0.35), lineWidth: 1)
                .frame(width: diameter * 0.07, height: diameter * 0.07)
        }
    }
}
