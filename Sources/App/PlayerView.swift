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

    private var theme: LyricTheme { LyricTheme(rawValue: themeRaw) ?? .vivid }

    /// 当前配色：优先封面真取色，无封面/取色失败回退按歌曲哈希的固定配色
    private var palette: [Color] {
        if let extractedPalette, extractedPalette.count >= 2 {
            return extractedPalette
        }
        return hashPalette
    }

    private var hashPalette: [Color] {
        let palettes: [[Color]] = [
            [MP.pink, MP.gold, MP.violet],
            [.blue, .cyan, .indigo],
            [.green, .mint, .teal],
            [MP.violet, MP.pink, .red],
            [MP.gold, .yellow, MP.pink],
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

    // MARK: - 上下滑切歌（汽水式：上滑下一曲，下滑上一曲，左右滑同理）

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
            Color.black.opacity(0.45).ignoresSafeArea()
            if theme != .minimal {
                ZStack {
                    Circle().fill(palette[0]).frame(width: 320, height: 320)
                        .offset(x: -140, y: -280)
                    Circle().fill(palette[1]).frame(width: 280, height: 280)
                        .offset(x: 160, y: 320)
                }
                .blur(radius: 100)
                .opacity(theme == .vivid ? 0.4 : 0.25)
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
            .buttonStyle(.plain)
            Spacer()
            VStack(spacing: 2) {
                Text(player.current?.title ?? "")
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(height: 22)
                Text(player.current?.artist ?? "")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: 16)
            }
            .frame(height: 40)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
    }

    // MARK: - 黑胶唱片（QQ 音乐标志性布局，点按切换歌词）

    private func discArea(diameter: CGFloat, expand: Bool = true) -> some View {
        ZStack(alignment: .topTrailing) {
            VinylDisc(cover: player.current?.cover, isPlaying: player.visualPlaying,
                      accent: palette[0], diameter: diameter)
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
                .fill(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.35)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 7, height: 118)
                .offset(y: 14)
            Circle()
                .fill(RadialGradient(colors: [.white, .gray],
                                     center: .center, startRadius: 2, endRadius: 16))
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.5), radius: 5)
            Circle().fill(palette[0]).frame(width: 9, height: 9)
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
                Text(player.lyrics.isEmpty ? "点唱片看歌词" : (player.current?.album ?? ""))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(height: 26)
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
                .font(.system(size: 19, weight: .heavy))
                .foregroundStyle(bright
                    ? AnyShapeStyle(LinearGradient(
                        colors: [.white, palette[0], palette[1]],
                        startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.white.opacity(0.32)))

                .lineLimit(1).minimumScaleFactor(0.7)
        case .classic:
            Text(text)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(bright ? 0.95 : 0.35))
                .lineLimit(1).minimumScaleFactor(0.7)
        case .minimal:
            Text(text)
                .font(.system(size: 15, weight: .light))
                .tracking(2)
                .foregroundStyle(.white.opacity(bright ? 0.85 : 0.3))
                .lineLimit(1).minimumScaleFactor(0.7)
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
            VStack(spacing: 14) {
                CoverThumb(cover: player.current?.cover,
                           size: max(140, min(w * 0.46, 210)), corner: 20)
                    .shadow(color: palette[0].opacity(0.5), radius: 34)
                // 无歌词也用当前主题渲染歌名，切换风格立刻可见
                currentLine(player.current?.title ?? "歌词", width: w)
                    .multilineTextAlignment(theme == .classic ? .leading : .center)
                    .frame(maxWidth: .infinity,
                           alignment: theme == .classic ? .leading : .center)
                    .frame(height: 96)
                Text("这个音源没有歌词 · 点任意处回唱片")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .animation(.easeInOut(duration: 0.3), value: theme)
        } else {
            let idx = player.currentLyricIndex
            VStack(alignment: theme == .classic ? .leading : .center,
                   spacing: theme == .minimal ? 20 : 16) {
                if idx > 1 {
                    Text(player.lyrics[idx - 2].text)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.18))
                }
                if idx > 0 {
                    Text(player.lyrics[idx - 1].text)
                        .font(.system(size: theme == .minimal ? 15 : (w < 380 ? 16 : 19), weight: .medium))
                        .foregroundStyle(.white.opacity(theme == .minimal ? 0.22 : 0.32))
                }
                if idx >= 0, idx < player.lyrics.count {
                    currentLine(player.lyrics[idx].text, width: w, progress: lineProgress)
                } else {
                    Text(player.current?.title ?? "")
                        .font(.system(size: max(24, min(w * 0.085, 34)), weight: .bold))
                        .lineLimit(2).minimumScaleFactor(0.7)
                }
                if idx + 1 < player.lyrics.count {
                    Text(player.lyrics[idx + 1].text)
                        .font(.system(size: theme == .minimal ? 15 : (w < 380 ? 16 : 19), weight: .medium))
                        .foregroundStyle(.white.opacity(theme == .minimal ? 0.22 : 0.32))
                }
                if idx + 2 < player.lyrics.count {
                    Text(player.lyrics[idx + 2].text)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.18))
                }
            }
            .frame(maxWidth: .infinity,
                   alignment: theme == .classic ? .leading : .center)
            .multilineTextAlignment(theme == .classic ? .leading : .center)
            .animation(.easeInOut(duration: 0.35), value: idx)
            .animation(.easeInOut(duration: 0.3), value: theme)
        }
    }

    /// 当前歌词行：主题排版 + 逐字填充。无歌词时 progress=1，整行点亮作风格预览。
    @ViewBuilder
    private func currentLine(_ text: String, width w: CGFloat, progress: Double = 1) -> some View {
        karaokeText(progress: progress) { bright in
            currentLineText(text, width: w, bright: bright)
        }
    }

    @ViewBuilder
    private func currentLineText(_ text: String, width w: CGFloat, bright: Bool) -> some View {
        switch theme {
        case .vivid:
            Text(text)
                .font(.system(size: max(27, min(w * 0.098, 42)), weight: .heavy))
                .minimumScaleFactor(0.65)
                .foregroundStyle(bright
                    ? AnyShapeStyle(LinearGradient(
                        colors: [.white, palette[0], palette[1]],
                        startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.white.opacity(0.3)))

                .multilineTextAlignment(.center)
                .lineSpacing(6)
        case .classic:
            Text(text)
                .font(.system(size: max(22, min(w * 0.075, 32)), weight: .semibold))
                .foregroundStyle(.white.opacity(bright ? 1 : 0.35))
                .minimumScaleFactor(0.65)
                .lineSpacing(5)
        case .minimal:
            Text(text)
                .font(.system(size: max(18, min(w * 0.055, 24)), weight: .light))
                .tracking(3)
                .foregroundStyle(.white.opacity(bright ? 0.9 : 0.3))
                .minimumScaleFactor(0.65)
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
                .buttonStyle(.plain)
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
            .buttonStyle(.plain)
            .accessibilityLabel("播放队列")
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() }
            } label: {
                Image(systemName: showLyrics ? "opticaldisc" : "text.quote")
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 44)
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
            .tint(palette[0])
            HStack {
                Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .frame(height: 16)
        }
        .frame(height: 52)
    }

    private func controls(compact: Bool) -> some View {
        HStack {
            Button {
                player.shuffle.toggle()
                player.showToast(player.shuffle ? "随机播放开" : "随机播放关")
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 19))
                    .foregroundStyle(player.shuffle ? palette[0] : .white.opacity(0.65))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 32)).foregroundStyle(.white)
                    .frame(width: 52, height: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(LinearGradient(
                        colors: [palette[0], palette[1]],
                        startPoint: .leading, endPoint: .trailing))
                        .frame(width: compact ? 62 : 74, height: compact ? 62 : 74)
                        .shadow(color: palette[0].opacity(0.55), radius: 20, y: 6)
                        .animation(.easeInOut(duration: 0.45), value: palette[0])
                    Image(systemName: player.visualPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: compact ? 25 : 30, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: player.visualPlaying ? 0 : 2)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 32)).foregroundStyle(.white)
                    .frame(width: 52, height: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                player.repeatOne.toggle()
                player.showToast(player.repeatOne ? "单曲循环开" : "单曲循环关")
            } label: {
                Image(systemName: player.repeatOne ? "repeat.1" : "repeat")
                    .font(.system(size: 19))
                    .foregroundStyle(player.repeatOne ? palette[0] : .white.opacity(0.65))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: compact ? 62 : 74)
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
        .frame(height: 32)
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
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.16), Color(white: 0.03)],
                                     center: .center, startRadius: diameter * 0.15,
                                     endRadius: diameter * 0.61))
                .shadow(color: .black.opacity(0.65), radius: 26, y: 12)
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
                    MP.softGradient
                    Image(systemName: "music.note")
                        .font(.system(size: diameter * 0.17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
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
