import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @State private var showPlayer = false

    var body: some View {
        TabView {
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            SourcesView()
                .tabItem { Label("音源", systemImage: "puzzlepiece.extension") }
            LibraryView()
                .tabItem { Label("我的", systemImage: "heart") }
        }
        .tint(.pink)
        .safeAreaInset(edge: .bottom) {
            if player.current != nil {
                MiniPlayer { showPlayer = true }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 52)
            }
        }
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .alert("播放出错", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } })
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        .preferredColorScheme(.dark)
    }
}

struct SongRow: View {
    let song: Song
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: song.cover.flatMap(URL.init)) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(song.sourceName)
                .font(.caption2)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color.pink.opacity(0.18))
                .clipShape(Capsule())
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var errors: [String] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            Group {
                if searching {
                    ProgressView("搜索中…")
                } else if results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "music.mic")
                            .font(.system(size: 44)).foregroundStyle(.secondary)
                        Text(store.enabledPlugins.isEmpty
                             ? "还没有启用的音源，去「音源」页导入 JS"
                             : "搜歌名或歌手，多个音源一起出结果")
                            .foregroundStyle(.secondary)
                        ForEach(errors, id: \.self) { e in
                            Text(e).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    .padding()
                } else {
                    List(results) { song in
                        Button { player.play(song: song, in: results) } label: {
                            SongRow(song: song)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Music Player")
            .searchable(text: $keyword, prompt: "歌名 / 歌手")
            .onSubmit(of: .search) { Task { await search() } }
        }
    }

    private func search() async {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        searching = true
        let r = await store.searchAll(keyword: kw)
        results = r.songs
        errors = r.errors
        searching = false
    }
}

struct SourcesView: View {
    @EnvironmentObject var store: SourceStore
    @State private var showImporter = false
    @State private var showURLAlert = false
    @State private var urlText = ""
    @State private var pendingScript: String?
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.plugins) { plugin in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(plugin.name).font(.headline)
                                if plugin.isDemo {
                                    Text("示例").font(.caption2)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.25))
                                        .clipShape(Capsule())
                                }
                                if plugin.isLX {
                                    Text("LX").font(.caption2)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.purple.opacity(0.3))
                                        .clipShape(Capsule())
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { plugin.enabled },
                                    set: { store.setEnabled(plugin, $0) }))
                                    .labelsHidden()
                            }
                            Text("v\(plugin.version) · 访问域名：\(plugin.approvedDomains.joined(separator: "、"))")
                                .font(.caption).foregroundStyle(.secondary)
                            if plugin.isLX {
                                let codes = plugin.lxSources ?? ["wy", "kw"]
                                Text("平台：\(codes.map { PlatformSearch.platformName($0) }.joined(separator: "、"))（搜索已接：网易云、酷我）")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { store.removePlugin(store.plugins[i]) }
                    }
                } header: {
                    Text("已导入音源（左滑删除）")
                } footer: {
                    Text("音源 JS 在沙箱里运行，只能访问导入时确认过的域名，拿不到你的照片、通讯录和其他音源的数据。")
                }
                Section {
                    Button {
                        showImporter = true
                    } label: {
                        Label("从文件导入 JS", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showURLAlert = true
                    } label: {
                        Label("从链接导入 JS", systemImage: "link.badge.plus")
                    }
                }
            }
            .navigationTitle("音源")
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.data, .plainText]) { result in
                if case .success(let url) = result {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let text = try? String(contentsOf: url, encoding: .utf8) {
                        pendingScript = text
                    } else {
                        importError = "读不了这个文件，确认是 .js 文本文件"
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
                    let typeLine = SourceStore.isLXScript(script)
                        ? "类型：LX 音源（搜索走网易云/酷我，取链走这个 JS）\n" : ""
                    Text("\(meta.name) v\(meta.version)\n\(typeLine)将访问：\(domains.isEmpty ? "（代码里没写死域名）" : domains.joined(separator: "、"))\n只导入你信任来源的 JS。")
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } })
            ) {
                Button("好", role: .cancel) {}
            } message: { Text(importError ?? "") }
        }
    }

    private func download() async {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)) else {
            importError = "链接无效"; return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let text = String(data: data, encoding: .utf8) else {
                importError = "下载到的不是文本 JS"; return
            }
            pendingScript = text
        } catch {
            importError = error.localizedDescription
        }
    }

    private func confirmImport() {
        guard let script = pendingScript else { return }
        pendingScript = nil
        do {
            _ = try store.addPlugin(script: script)
        } catch {
            importError = error.localizedDescription
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player

    var body: some View {
        NavigationStack {
            List {
                if !store.favorites.isEmpty {
                    Section("收藏") {
                        ForEach(store.favorites) { song in
                            Button { player.play(song: song, in: store.favorites) } label: {
                                SongRow(song: song)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if !store.history.isEmpty {
                    Section("最近播放") {
                        ForEach(store.history) { song in
                            Button { player.play(song: song, in: store.history) } label: {
                                SongRow(song: song)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if store.favorites.isEmpty && store.history.isEmpty {
                    Text("还没有收藏和播放记录，去搜首歌听听")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("我的")
        }
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let onTap: () -> Void

    var body: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                AsyncImage(url: song.cover.flatMap(URL.init)) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: { Color.white.opacity(0.1) }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.subheadline).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.title3)
                }
            }
            .padding(10)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .onTapGesture { onTap() }
        }
    }
}
