import Foundation

/// 歌单导入：粘贴网易云 / QQ 音乐歌单链接，解析成本地歌单。
/// 歌曲只存元数据快照，播放取链仍走用户导入的 LX 音源。
struct ImportedPlaylist {
    var name: String
    var cover: String?
    var songs: [Song]
}

enum PlaylistImportError: LocalizedError {
    case unrecognizedLink
    case privateOrMissing
    case qqUnsupported
    case noPlugin
    case network(String)

    var errorDescription: String? {
        switch self {
        case .unrecognizedLink: return "没认出这个链接，粘贴网易云歌单链接试试"
        case .privateOrMissing: return "歌单不存在或是私密歌单，导入不了"
        case .qqUnsupported: return "QQ歌单暂不支持，请用网易云链接"
        case .noPlugin: return "先去「音源」导入一个音源，再导入歌单"
        case .network(let msg): return "网络出错：\(msg)"
        }
    }
}

enum PlaylistImport {

    /// 入口：text 可以是完整分享文案（含链接）、短链、或纯数字 id。
    /// plugin 由调用方按平台选好（store.pluginForImport），歌曲挂到它名下。
    @MainActor
    static func fetch(text: String, store: SourceStore) async throws -> ImportedPlaylist {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PlaylistImportError.unrecognizedLink }

        // QQ 链接
        if trimmed.contains("y.qq.com") || trimmed.contains("qq.com") {
            guard let id = extractId(from: trimmed) else {
                throw PlaylistImportError.qqUnsupported
            }
            guard let plugin = store.pluginForImport(platform: "tx") else {
                throw PlaylistImportError.noPlugin
            }
            return try await fetchQQ(id: id, plugin: plugin)
        }

        // 网易云短链：先跟随跳转拿到真实地址
        var candidate = trimmed
        if trimmed.contains("163cn.tv") {
            candidate = await resolveShortLink(from: trimmed) ?? trimmed
        }
        guard let id = extractId(from: candidate) else {
            throw PlaylistImportError.unrecognizedLink
        }
        guard let plugin = store.pluginForImport(platform: "wy") else {
            throw PlaylistImportError.noPlugin
        }
        return try await fetchWy(id: id, plugin: plugin)
    }

    // MARK: - 链接解析

    /// 从分享文案里抠歌单 id：playlist?id= / #/playlist?id= / /playlist/123 / 纯数字
    static func extractId(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.allSatisfy({ $0.isNumber }), t.count >= 5 { return t }
        let patterns = [
            #"playlist[/?#][^ \s]*?[?&]id=(\d+)"#,
            #"[?&]id=(\d+)"#,
            #"disstid=(\d+)"#,
            #"/playlist/(\d+)"#,
        ]
        let ns = t as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: t,
                      range: NSRange(location: 0, length: ns.length))
            else { continue }
            return ns.substring(with: m.range(at: 1))
        }
        return nil
    }

    private static func resolveShortLink(from text: String) async -> String? {
        // 分享文案里抠出第一个 http 链接
        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s]+"#),
              let m = regex.firstMatch(in: text,
                  range: NSRange(location: 0, length: ns.length)),
              let url = URL(string: ns.substring(with: m.range))
        else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
                     forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await URLSession.shared.data(for: req)
        else { return nil }
        return response.url?.absoluteString
    }

    private static func getJSON(_ urlString: String,
                                headers: [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else {
            throw PlaylistImportError.unrecognizedLink
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(for: req)
        } catch {
            throw PlaylistImportError.network(error.localizedDescription)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw PlaylistImportError.privateOrMissing }
        return obj
    }

    private static let wyHeaders = [
        "Referer": "https://music.163.com",
        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
    ]

    // MARK: - 网易云

    private static func fetchWy(id: String, plugin: SourcePlugin) async throws -> ImportedPlaylist {
        let obj = try await getJSON(
            "https://music.163.com/api/playlist/detail?id=\(id)", headers: wyHeaders)
        guard let result = obj["result"] as? [String: Any],
              let name = result["name"] as? String else {
            throw PlaylistImportError.privateOrMissing
        }
        let cover = (result["coverImgUrl"] as? String)?
            .replacingOccurrences(of: "http://", with: "https://")
        var tracks = result["tracks"] as? [[String: Any]] ?? []

        // 大歌单 tracks 会截断，只给 trackIds：按 id 分批补歌曲详情
        let trackIds: [String] = (result["trackIds"] as? [[String: Any]] ?? [])
            .compactMap { ($0["id"] as? NSNumber)?.stringValue }
        if trackIds.count > tracks.count {
            var byId: [String: [String: Any]] = [:]
            for t in tracks {
                if let tid = (t["id"] as? NSNumber)?.stringValue { byId[tid] = t }
            }
            let missing = trackIds.filter { byId[$0] == nil }
            for batch in stride(from: 0, to: missing.count, by: 200) {
                let slice = Array(missing[batch..<min(batch + 200, missing.count)])
                let idsParam = "[\(slice.joined(separator: ","))]"
                    .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                if let detail = try? await getJSON(
                    "https://music.163.com/api/song/detail?ids=\(idsParam)",
                    headers: wyHeaders),
                   let songs = detail["songs"] as? [[String: Any]] {
                    for s in songs {
                        if let sid = (s["id"] as? NSNumber)?.stringValue { byId[sid] = s }
                    }
                }
            }
            // 按 trackIds 顺序组装，补不到的跳过（不整单失败）
            let ordered = trackIds.compactMap { byId[$0] }
            if !ordered.isEmpty { tracks = ordered }
        }

        let songs = tracks.compactMap { wySong(from: $0, plugin: plugin) }
        guard !songs.isEmpty else { throw PlaylistImportError.privateOrMissing }
        return ImportedPlaylist(name: name, cover: cover, songs: songs)
    }

    /// 网易云 track → Song，字段映射与 PlatformSearch 搜索一致（LX musicInfo）
    private static func wySong(from item: [String: Any], plugin: SourcePlugin) -> Song? {
        guard let idNum = item["id"] as? NSNumber,
              let name = item["name"] as? String else { return nil }
        let artistList = (item["artists"] as? [[String: Any]])
            ?? (item["ar"] as? [[String: Any]]) ?? []
        let artists = artistList.compactMap { $0["name"] as? String }
        let singer = artists.isEmpty ? "未知歌手" : artists.joined(separator: "、")
        let album = (item["album"] as? [String: Any]) ?? (item["al"] as? [String: Any])
        let albumName = album?["name"] as? String
        let albumId = (album?["id"] as? NSNumber)?.stringValue
        let cover = (album?["picUrl"] as? String)?
            .replacingOccurrences(of: "http://", with: "https://")
        let durationMs = (item["duration"] as? NSNumber)?.doubleValue
            ?? (item["dt"] as? NSNumber)?.doubleValue ?? 0
        let duration = durationMs / 1000
        guard duration >= 60 else { return nil } // 过滤少于1分钟
        var info: [String: Any] = [
            "name": name, "singer": singer, "source": "wy",
            "songmid": idNum, "id": idNum,
            "interval": PlatformSearch.interval(duration),
            "_types": ["128k": [String: Any](), "320k": [String: Any](),
                       "flac": [String: Any]()],
        ]
        if let albumName { info["albumName"] = albumName; info["album"] = albumName }
        if let albumId { info["albumId"] = albumId }
        if let cover { info["img"] = cover }
        return PlatformSearch.makeSong(
            platform: "wy", plugin: plugin, id: idNum.stringValue,
            title: name, singer: singer, album: albumName, albumId: albumId,
            duration: duration, cover: cover, musicInfo: info)
    }

    // MARK: - QQ 音乐（尽力而为，结构不对就明确提示，不崩）

    private static func fetchQQ(id: String, plugin: SourcePlugin) async throws -> ImportedPlaylist {
        let url = "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg"
            + "?type=1&json=1&utf8=1&onlysong=0&new_format=1&disstid=\(id)"
            + "&g_tk=5381&loginUin=0&hostUin=0&format=json&inCharset=utf8"
            + "&outCharset=utf-8&notice=0&platform=yqq.json&needNewCode=0"
        let obj = try await getJSON(url, headers: ["Referer": "https://y.qq.com/"])
        guard let cdlist = obj["cdlist"] as? [[String: Any]],
              let cd = cdlist.first,
              let songlist = cd["songlist"] as? [[String: Any]],
              !songlist.isEmpty else {
            throw PlaylistImportError.qqUnsupported
        }
        let name = (cd["dissname"] as? String) ?? "QQ歌单"
        let cover = (cd["logo"] as? String)?
            .replacingOccurrences(of: "http://", with: "https://")
        let songs = songlist.compactMap { qqSong(from: $0, plugin: plugin) }
        guard !songs.isEmpty else { throw PlaylistImportError.qqUnsupported }
        return ImportedPlaylist(name: name, cover: cover, songs: songs)
    }

    private static func qqSong(from item: [String: Any], plugin: SourcePlugin) -> Song? {
        let mid = (item["songmid"] as? String) ?? (item["mid"] as? String)
        let name = (item["songname"] as? String) ?? (item["name"] as? String)
        guard let mid, !mid.isEmpty, let name else { return nil }
        let singers = (item["singer"] as? [[String: Any]] ?? [])
            .compactMap { $0["name"] as? String }
        let singer = singers.isEmpty ? "未知歌手" : singers.joined(separator: "、")
        let albumName = (item["albumname"] as? String)
            ?? ((item["album"] as? [String: Any])?["name"] as? String)
        let albumMid = (item["albummid"] as? String)
            ?? ((item["album"] as? [String: Any])?["mid"] as? String)
        let duration = (item["interval"] as? NSNumber)?.doubleValue ?? 0
        guard duration >= 60 else { return nil }
        var cover: String?
        if let albumMid, !albumMid.isEmpty {
            cover = "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg"
        }
        var info: [String: Any] = [
            "name": name, "singer": singer, "source": "tx",
            "songmid": mid, "id": mid,
            "interval": PlatformSearch.interval(duration),
            "_types": ["128k": [String: Any](), "320k": [String: Any](),
                       "flac": [String: Any]()],
        ]
        if let albumName { info["albumName"] = albumName; info["album"] = albumName }
        if let albumMid { info["albumId"] = albumMid }
        if let cover { info["img"] = cover }
        return PlatformSearch.makeSong(
            platform: "tx", plugin: plugin, id: mid,
            title: name, singer: singer, album: albumName, albumId: albumMid,
            duration: duration, cover: cover, musicInfo: info)
    }
}
