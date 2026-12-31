import SwiftUI

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var store: SourceStore
    @Environment(\.dismiss) var dismiss
    @AppStorage("lyricTheme") private var themeRaw = LyricTheme.vivid.rawValue
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    private var theme: LyricTheme { LyricTheme(rawValue: themeRaw) ?? .vivid }

    /// 按歌曲生成一组炫彩配色（封面取色留到第二版）
    private var palette: [Color] {
        let palettes: [[Color]] = [
            [.pink, .orange, .purple],
            [.blue, .cyan, .indigo],
            [.green, .mint, .teal],
            [.purple, .pink, .red],
            [.orange, .yellow, .pink],
        ]
        let seed = abs((player.current?.uniqueKey ?? "").hashValue)
        return palettes[seed % palettes.count]
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.035, blue: 0.043).ignoresSafeArea()
            if theme != .minimal {
                glow
            }
            VStack(spacing: 0) {
                header
                Spacer(minLength: 12)
                lyricsArea
                Spacer(minLength: 12)
                progress
                controls
                themePicker
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .preferredColorScheme(.dark)
    }

    private var glow: some View {
        ZStack {
            Circle().fill(palette[0]).frame(width: 340, height: 340)
                .offset(x: -130, y: -260)
            Circle().fill(palette[1]).frame(width: 300, height: 300)
                .offset(x: 150, y: 300)
            Circle().fill(palette[2]).frame(width: 220, height: 220)
                .offset(x: 120, y: -80)
        }
        .blur(radius: 90)
        .opacity(theme == .vivid ? 0.55 : 0.35)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.headline)
            }
            Spacer()
            VStack(spacing: 2) {
                Text(player.current?.title ?? "")
                    .font(.headline).lineLimit(1)
                Text(player.current?.artist ?? "")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let song = player.current {
                Button { store.toggleFavorite(song) } label: {
                    Image(systemName: store.isFavorite(song) ? "heart.fill" : "heart")
                        .foregroundStyle(store.isFavorite(song) ? .pink : .primary)
                }
            }
        }
    }

    @ViewBuilder
    private var lyricsArea: some View {
        if player.lyrics.isEmpty {
            VStack(spacing: 16) {
                AsyncImage(url: player.current?.cover.flatMap(URL.init)) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    ZStack {
                        LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "music.note").font(.system(size: 54))
                    }
                }
                .frame(width: 250, height: 250)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .shadow(color: palette[0].opacity(0.5), radius: 34)
                Text("这个音源没有歌词").foregroundStyle(.secondary)
            }
        } else {
            let idx = player.currentLyricIndex
            VStack(alignment: .leading, spacing: 14) {
                if idx > 0 {
                    Text(player.lyrics[idx - 1].text)
                        .font(.system(size: theme == .minimal ? 16 : 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.3))
                }
                if idx >= 0, idx < player.lyrics.count {
                    currentLine(player.lyrics[idx].text)
                } else {
                    Text(player.current?.title ?? "")
                        .font(.system(size: 30, weight: .bold))
                }
                if idx + 1 < player.lyrics.count {
                    Text(player.lyrics[idx + 1].text)
                        .font(.system(size: theme == .minimal ? 16 : 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.3))
                }
                if idx + 2 < player.lyrics.count {
                    Text(player.lyrics[idx + 2].text)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.16))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.35), value: idx)
        }
    }

    @ViewBuilder
    private func currentLine(_ text: String) -> some View {
        switch theme {
        case .vivid:
            Text(text)
                .font(.system(size: 38, weight: .heavy))
                .foregroundStyle(LinearGradient(
                    colors: [.white, Color(red: 0.98, green: 0.81, blue: 0.9),
                             Color(red: 0.99, green: 0.9, blue: 0.54)],
                    startPoint: .leading, endPoint: .trailing))
                .shadow(color: palette[0].opacity(0.65), radius: 18)
                .lineSpacing(6)
        case .classic:
            Text(text)
                .font(.system(size: 31, weight: .bold))
                .lineSpacing(5)
        case .minimal:
            Text(text)
                .font(.system(size: 24, weight: .semibold))
                .lineSpacing(4)
        }
    }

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
            .tint(.white)
            HStack {
                Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack(spacing: 30) {
            Button { player.shuffle.toggle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.shuffle ? .pink : .secondary)
            }
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title2)
            }
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(.white).frame(width: 66, height: 66)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2).foregroundStyle(.black)
                }
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title2)
            }
            Button { player.repeatOne.toggle() } label: {
                Image(systemName: player.repeatOne ? "repeat.1" : "repeat")
                    .foregroundStyle(player.repeatOne ? .pink : .secondary)
            }
        }
        .padding(.vertical, 14)
    }

    private var themePicker: some View {
        Picker("歌词主题", selection: $themeRaw) {
            ForEach(LyricTheme.allCases) { t in
                Text(t.rawValue).tag(t.rawValue)
            }
        }
        .pickerStyle(.segmented)
    }
}
