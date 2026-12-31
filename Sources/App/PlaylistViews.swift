import SwiftUI

// MARK: - 歌单封面（前 4 首封面拼图，不够用首封面/渐变占位）

struct PlaylistCover: View {
    let playlist: Playlist
    var size: CGFloat = 56

    var body: some View {
        let covers = Array(playlist.songs.compactMap { $0.cover }.prefix(4))
        Group {
            if covers.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        CoverThumb(cover: covers[0], size: size / 2, corner: 0)
                        CoverThumb(cover: covers[1], size: size / 2, corner: 0)
                    }
                    HStack(spacing: 0) {
                        CoverThumb(cover: covers[2], size: size / 2, corner: 0)
                        CoverThumb(cover: covers[3], size: size / 2, corner: 0)
                    }
                }
            } else {
                CoverThumb(cover: playlist.cover ?? covers.first, size: size, corner: 0)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
    }
}

// MARK: - 加入歌单（播放页按钮用：菜单 + 新建）

struct AddToPlaylistControl: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    let song: Song
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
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
            Button { showNew = true } label: {
                Label("新建歌单…", systemImage: "plus")
            }
        } label: {
            Image(systemName: "text.badge.plus")
                .font(.system(size: 19))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .alert("新建歌单", isPresented: $showNew) {
            TextField("歌单名", text: $newName)
            Button("创建并加入") {
                let playlist = store.createPlaylist(name: newName)
                _ = store.addSong(song, to: playlist)
                player.showToast("已加入「\(playlist.name)」")
                newName = ""
            }
            Button("取消", role: .cancel) { newName = "" }
        }
    }
}

// MARK: - 歌单详情

struct PlaylistDetailView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    let playlistId: String
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDelete = false

    private var playlist: Playlist? { store.playlist(id: playlistId) }

    var body: some View {
        Group {
            if let playlist {
                content(playlist)
            } else {
                Text("歌单已删除").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MP.bg.ignoresSafeArea())
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ playlist: Playlist) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 16) {
                        PlaylistCover(playlist: playlist, size: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(playlist.name)
                                .font(.title3.weight(.bold))
                                .lineLimit(2)
                            Text("\(playlist.songs.count) 首")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button {
                                renameText = playlist.name
                                showRename = true
                            } label: { Label("重命名", systemImage: "pencil") }
                            Button(role: .destructive) {
                                showDelete = true
                            } label: { Label("删除歌单", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 22)).foregroundStyle(.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                    }
                    HStack(spacing: 12) {
                        Button { playAll(playlist, shuffle: false) } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(MP.gradient).clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        Button { playAll(playlist, shuffle: true) } label: {
                            Label("随机播放", systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(MP.card).clipShape(Capsule())
                                .overlay(Capsule().stroke(MP.cardStroke, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    .disabled(playlist.songs.isEmpty)
                    .opacity(playlist.songs.isEmpty ? 0.45 : 1)
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                if playlist.songs.isEmpty {
                    Text("还没有歌曲，长按任意歌曲可以加入歌单")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .listRowBackground(MP.card)
                } else {
                    ForEach(playlist.songs) { song in
                        Button { player.play(song: song, in: playlist.songs) } label: {
                            SongRow(song: song)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(MP.card)
                    }
                    .onDelete { offsets in
                        for i in offsets {
                            store.removeSong(playlist.songs[i], from: playlist)
                        }
                        player.showToast("已从歌单移除")
                    }
                }
            } header: {
                Text("歌曲（左滑移除）")
            }
        }
        .scrollContentBackground(.hidden)
        .background(MP.bg.ignoresSafeArea())
        .alert("重命名歌单", isPresented: $showRename) {
            TextField("歌单名", text: $renameText)
            Button("保存") { store.renamePlaylist(playlist, to: renameText) }
            Button("取消", role: .cancel) {}
        }
        .alert("删除歌单「\(playlist.name)」？", isPresented: $showDelete) {
            Button("删除", role: .destructive) {
                store.deletePlaylist(playlist)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删歌单，歌曲和收藏不受影响。")
        }
    }

    private func playAll(_ playlist: Playlist, shuffle: Bool) {
        guard let first = shuffle ? playlist.songs.randomElement()
                                  : playlist.songs.first else { return }
        player.shuffle = shuffle
        player.play(song: first, in: playlist.songs)
    }
}

// MARK: - 导入歌单（粘贴链接 → 预览 → 确认）

struct ImportPlaylistView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var linkText = ""
    @State private var loading = false
    @State private var preview: ImportedPlaylist?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("粘贴网易云歌单链接（分享文案、短链、歌单 id 都行），QQ 链接尽力解析。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    TextField("https://music.163.com/playlist?id=…", text: $linkText,
                              axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(MP.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(MP.cardStroke, lineWidth: 1))
                    Button { Task { await parse() } } label: {
                        HStack(spacing: 8) {
                            if loading { ProgressView().tint(.white) }
                            Text(loading ? "解析中…" : "解析歌单")
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(MP.gradient).clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(loading || linkText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(linkText.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)

                    if let errorText {
                        Text(errorText)
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    if let preview {
                        previewCard(preview)
                    }
                }
                .padding(16)
                .frame(maxWidth: MP.contentMaxWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(MP.bg.ignoresSafeArea())
            .navigationTitle("导入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func previewCard(_ preview: ImportedPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                CoverThumb(cover: preview.cover, size: 64, corner: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(preview.name).font(.headline).lineLimit(2)
                    Text("\(preview.songs.count) 首（已过滤少于 1 分钟的）")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            VStack(spacing: 2) {
                ForEach(Array(preview.songs.prefix(5))) { song in
                    SongRow(song: song)
                }
                if preview.songs.count > 5 {
                    Text("…还有 \(preview.songs.count - 5) 首")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
            }
            Button {
                store.addPlaylist(name: preview.name, cover: preview.cover,
                                  songs: preview.songs)
                player.showToast("已导入歌单「\(preview.name)」")
                dismiss()
            } label: {
                Text("确认导入")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(MP.gradient).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(MP.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(MP.cardStroke, lineWidth: 1))
    }

    private func parse() async {
        loading = true
        errorText = nil
        preview = nil
        do {
            preview = try await PlaylistImport.fetch(text: linkText, store: store)
        } catch {
            let msg = (error as? PlaylistImportError)?.errorDescription
                ?? error.localizedDescription
            errorText = msg
            player.showToast(msg)
        }
        loading = false
    }
}
