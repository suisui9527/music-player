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
                        currentLyricPreview
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { dismissSwipeHint(); withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() } }
            .offset(swipeOffset)
            .opacity(swipeOpacity)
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

    /// 横屏（iPhone 横置 / iPad 横置）：左唱片，右信息与控制
    private func landscapeLayout(width w: CGFloat, height h: CGFloat) -> some View {
        let disc = max(196, min(h * 0.74, w * 0.38, 360))
        let rightW = max(260, min(560, w - disc - 28 - 64))
        return HStack(spacing: 28) {
            discArea(diameter: disc, expand: false)
                .contentShape(Rectangle())
                .onTapGesture { dismissSwipeHint(); withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() } }
                .offset(swipeOffset)
                .opacity(swipeOpacity)
                .gesture(swipeGesture)
            VStack(spacing: 0) {
                header
                Spacer(minLength: 4)
                if showLyrics {
                    lyricsArea(width: w * 0.5)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { dismissSwipeHint(); withAnimation(.easeInOut(duration: 0.3)) { showLyrics = false } }
                        .offset(swipeOffset)
                        .opacity(swipeOpacity)
                        .gesture(swipeGesture)
                } else {
                    currentLyricPreview
                        .offset(swipeOffset)
                        .opacity(swipeOpacity)
                        .gesture(swipeGesture)
                    Spacer(minLength: 4)
                }
                actionRow
                progress
                controls(compact: h < 500)
                if showLyrics {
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
            // 统一深色衬底：浅色封面下歌词/控件也达标，封面色只留在氛围层
            Color.black.opacity(0.58).ignoresSafeArea()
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
                Text(player.current?.artist ?? "")
                    .font(.caption).foregroundStyle(MP.textSecondary)
                    .lineLimit(isAccessibilityType ? 2 : 1)
                    .truncationMode(.tail)
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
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
                     : (player.lyrics.isEmpty ? "点唱片看歌词"
                        : (player.current?.album ?? "")))
                    .font(.subheadline).foregroundStyle(MP.textSecondary)
                    .lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .frame(minHeight: min(previewMinHeight, 72))
        .padding(.top, 14)
        .animation(.easeInOut(duration: 0.3), value: idx)
    }

    /// 唱片下当前行预览，跟随主题并带逐字填充（高度固定 26，切换不跳版）
    @ViewBuilder
    private func previewLine(_ text: String) -> some View {
        karaokeText(progress: lineProgress) { bright in
            previewText(text, bright: bright)
        }
    }

    @ViewBuilder
    private func previewText(_ text: String, bright: Bool) -> some View {
        switch theme {
        case .vivid:
            Text(text)
                .font(.system(size: previewVividSize, weight: .heavy))
                .foregroundStyle(.white.opacity(bright ? 1 : 0.55))
                .lineLimit(isAccessibilityType ? 2 : 1)
                .minimumScaleFactor(isAccessibilityType ? 1 : 0.7)
        case .classic:
            Text(text)
                .font(.system(size: previewClassicSize, weight: .semibold))
                .foregroundStyle(.white.opacity(bright ? 0.95 : 0.55))
                .lineLimit(isAccessibilityType ? 2 : 1)
                .minimumScaleFactor(isAccessibilityType ? 1 : 0.7)
        case .minimal:
            Text(text)
                .font(.system(size: previewMinimalSize, weight: .light))
                .tracking(2)
                .foregroundStyle(.white.opacity(bright ? 0.9 : 0.55))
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
    private func lyricsArea(width w: CGFloat) -> some View {
        if player.lyrics.isEmpty {
            if player.lyricsLoading {
                VStack(spacing: 14) {
                    ProgressView().tint(MP.pink).scaleEffect(1.3)
                    Text("歌词加载中…").foregroundStyle(MP.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    CoverThumb(cover: player.current?.cover,
                               size: max(120, min(w * 0.4, 180)), corner: 20)
                        .shadow(color: MP.pink.opacity(0.5), radius: 34)
                    EmptyStateView(title: player.current?.title ?? "暂无歌词",
                                   detail: "暂无歌词 · 点任意处回唱片")
                }
                .frame(maxWidth: .infinity)
                .animation(.easeInOut(duration: 0.3), value: theme)
            }
        } else {
            // 固定槽位：上下各两句 + 当前句都预留高度（首尾/前奏用空槽占位），
            // 长句换行只在自己槽内长高，当前句中心不被邻句挤动
            GeometryReader { geo in
                let idx = player.currentLyricIndex
                // 槽位随字号长高；无障碍字号下收起远邻句，给当前句让空间防重叠
                let currentSlot = min(geo.size.height * 0.55,
                                      max(88, geo.size.height * 0.36) * typeCapFactor)
                let neighborSlot = min(geo.size.height * 0.22,
                                       max(38, geo.size.height * 0.13) * typeCapFactor)
                VStack(alignment: theme == .classic ? .leading : .center,
                       spacing: min(theme == .minimal ? lyricSpacing + 2 : lyricSpacing, 24)) {
                    if !isAccessibilityType {
                        neighborLine(idx - 2, far: true, width: w)
                            .frame(minHeight: neighborSlot,
                                   alignment: theme == .classic ? .leading : .center)
                    }
                    neighborLine(idx - 1, far: false, width: w)
                        .frame(minHeight: neighborSlot,
                               alignment: theme == .classic ? .leading : .center)
                    Group {
                        if idx >= 0, idx < player.lyrics.count {
                            currentLine(player.lyrics[idx].text, width: w,
                                        progress: lineProgress)
                        } else {
                            // 前奏：不提前点亮首句，当前槽显示歌名
                            Text(player.current?.title ?? "")
                                .font(.system(size: min(preludeTitleSize,
                                                        max(24, min(w * 0.085, 34)) * typeCapFactor),
                                              weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(3)
                        }
                    }
                    .frame(minHeight: currentSlot,
                           alignment: theme == .classic ? .leading : .center)
                    neighborLine(idx + 1, far: false, width: w)
                        .frame(minHeight: neighborSlot,
                               alignment: theme == .classic ? .leading : .center)
                    if !isAccessibilityType {
                        neighborLine(idx + 2, far: true, width: w)
                            .frame(minHeight: neighborSlot,
                                   alignment: theme == .classic ? .leading : .center)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: theme == .classic ? .leading : .center)
                .multilineTextAlignment(theme == .classic ? .leading : .center)
                .animation(.easeInOut(duration: 0.35), value: idx)
                .animation(.easeInOut(duration: 0.3), value: theme)
            }
        }
    }

    /// 邻句：远邻/近邻透明度保证在深色衬底上可读；越界返回空占位保槽位
    @ViewBuilder
    private func neighborLine(_ i: Int, far: Bool, width w: CGFloat) -> some View {
        if i >= 0, i < player.lyrics.count {
            Text(player.lyrics[i].text)
                .font(.system(size: min(far ? neighborFarSize
                                        : (theme == .minimal ? neighborFarSize
                                           : neighborNearSize),
                                        19 * typeCapFactor),
                              weight: .medium))
                .foregroundStyle(.white.opacity(far ? 0.45 : 0.65))
                .lineLimit(2)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    /// 当前歌词行：单行保留逐字填充；折行时整句高亮
    /// （矩形遮罩盖多行会让各行左边同时变亮，误导唱到哪了）。
    @ViewBuilder
    private func currentLine(_ text: String, width w: CGFloat, progress: Double = 1) -> some View {
        if progress >= 1 || !isSingleLine(text, width: w) {
            currentLineText(text, width: w, bright: true)
        } else {
            karaokeText(progress: progress) { bright in
                currentLineText(text, width: w, bright: bright)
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

    /// 估算是否单行放得下：全角字约 1em、半角约 0.55em、空格 0.3em，
    /// 极简主题另加字距。估宽偏保守，宁可整句高亮也不误用遮罩。
    private func isSingleLine(_ text: String, width w: CGFloat) -> Bool {
        let size = lyricFontSize(width: w)
        var em: CGFloat = 0
        for scalar in text.unicodeScalars {
            if scalar == " " { em += 0.3 }
            else if scalar.value > 0x2E7F { em += 1.0 }
            else { em += 0.55 }
        }
        let tracking: CGFloat = theme == .minimal ? 3 * CGFloat(text.count) : 0
        return em * size + tracking <= max(200, min(w, 680) - 56)
    }

    @ViewBuilder
    private func currentLineText(_ text: String, width w: CGFloat, bright: Bool) -> some View {
        switch theme {
        case .vivid:
            Text(text)
                .font(.system(size: lyricFontSize(width: w), weight: .heavy))
                .foregroundStyle(.white.opacity(bright ? 1 : 0.55))
                .multilineTextAlignment(.center)
                .lineSpacing(6)
        case .classic:
            Text(text)
                .font(.system(size: lyricFontSize(width: w), weight: .semibold))
                .foregroundStyle(.white.opacity(bright ? 1 : 0.55))
                .lineSpacing(5)
        case .minimal:
            Text(text)
                .font(.system(size: lyricFontSize(width: w), weight: .light))
                .tracking(3)
                .foregroundStyle(.white.opacity(bright ? 0.95 : 0.55))
                .lineSpacing(8)
        }
    }

    // MARK: - 操作行：收藏 / 来源 / 音质

    private var actionRow: some View {
        HStack(spacing: 2) {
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
                AddToPlaylistControl(song: song)
            }
            Spacer()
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
                .padding(.horizontal, 13).frame(minHeight: 44)
                .background(Color.white.opacity(0.09))
                .clipShape(Capsule())
            }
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
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("睡眠定时")
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("播放队列")
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() }
            } label: {
                Image(systemName: showLyrics ? "opticaldisc" : "text.quote")
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
        }
        .frame(minHeight: 44)
        .padding(.bottom, 4)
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
                    if player.isLoading {
                        ProgressView().tint(MP.onGradient).scaleEffect(1.2)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: compact ? 25 : 30, weight: .bold))
                            .foregroundStyle(MP.onGradient)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(player.isLoading ? "加载中"
                                : (player.isPlaying ? "暂停" : "播放"))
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
