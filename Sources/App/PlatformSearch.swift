import Foundation

/// 内置平台搜索。LX 音源 JS 只负责取播放链接，搜索由播放器自己做。
/// 目前只接了验证可用的网易云（wy）和酷我（kw）；
/// QQ 搜索需要登录，酷狗/咪咕/汽水接口未验证，暂不提供，不做假结果。
enum PlatformSearch {
    static let supported = ["wy", "kw"]

    static func platformName(_ code: String) -> String {
        switch code {
        case "wy": return "网易云"
        case "kw": return "酷我"
        case "tx": return "QQ音乐"
        case "kg": return "酷狗"
        case "mg": return "咪咕"
        case "qs": return "汽水"
        default: return code
        }
    }

    static func search(platform: String, keyword: String,
                       plugin: SourcePlugin) async throws -> [Song] {
        switch platform {
        case "wy": return try await searchWy(keyword: keyword, plugin: plugin)
        case "kw": return try await searchKw(keyword: keyword, plugin: plugin)
        default: return []
        }
    }

    private static func getJSON(_ urlString: String,
                                headers: [String: String] = [:]) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw SourceError.badResult }
        var req = URLRequest(url: url, timeoutInterval: 15)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw SourceError.badResult }
        return obj
    }

    private static func interval(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private static func makeSong(platform: String, plugin: SourcePlugin,
                                 id: String, title: String, singer: String,
                                 album: String?, albumId: String?,
                                 duration: Double, cover: String?,
                                 musicInfo: [String: Any]) -> Song {
        let raw = (try? JSONSerialization.data(withJSONObject: musicInfo))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return Song(
            id: "\(platform):\(id)", title: title, artist: singer,
            album: album, duration: duration, cover: cover,
            sourceId: plugin.id,
            sourceName: "\(platformName(platform)) · \(plugin.name)",
            platform: platform, rawJSON: raw)
    }

    // MARK: - 网易云 wy

    private static func searchWy(keyword: String, plugin: SourcePlugin) async throws -> [Song] {
        let kw = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let url = "https://music.163.com/api/cloudsearch/pc?s=\(kw)&type=1&limit=30&offset=0"
        let obj = try await getJSON(url, headers: [
            "Referer": "https://music.163.com",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
        ])
        guard let result = obj["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else {
            throw SourceError.badResult
        }
        return songs.compactMap { item in
            guard let idNum = item["id"] as? NSNumber,
                  let name = item["name"] as? String else { return nil }
            let artists = (item["ar"] as? [[String: Any]] ?? [])
                .compactMap { $0["name"] as? String }
            let singer = artists.isEmpty ? "未知歌手" : artists.joined(separator: "、")
            let album = item["al"] as? [String: Any]
            let albumName = album?["name"] as? String
            let albumId = (album?["id"] as? NSNumber)?.stringValue
            let cover = (album?["picUrl"] as? String)?.replacingOccurrences(of: "http://", with: "https://")
            let duration = ((item["dt"] as? NSNumber)?.doubleValue ?? 0) / 1000
            guard duration >= 60 else { return nil } // 过滤少于1分钟（试听片段）
            var types: [String: Any] = [:]
            if item["l"] != nil { types["128k"] = [String: Any]() }
            if item["h"] != nil { types["320k"] = [String: Any]() }
            if item["sq"] != nil { types["flac"] = [String: Any]() }
            var info: [String: Any] = [
                "name": name, "singer": singer, "source": "wy",
                "songmid": idNum, "id": idNum,
                "interval": interval(duration), "_types": types,
            ]
            if let albumName { info["albumName"] = albumName; info["album"] = albumName }
            if let albumId { info["albumId"] = albumId }
            if let cover { info["img"] = cover }
            return makeSong(platform: "wy", plugin: plugin, id: idNum.stringValue,
                            title: name, singer: singer, album: albumName,
                            albumId: albumId, duration: duration, cover: cover,
                            musicInfo: info)
        }
    }

    // MARK: - 酷我 kw

    private static func searchKw(keyword: String, plugin: SourcePlugin) async throws -> [Song] {
        let kw = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let url = "http://search.kuwo.cn/r.s?client=kt&all=\(kw)&pn=0&rn=30"
            + "&uid=794762570&ver=kwplayer_ar_9.2.2.1&vipver=1&show_copyright_off=1"
            + "&newver=1&ft=music&cluster=0&strategy=2012&encoding=utf8"
            + "&rformat=json&vermerge=1&mobi=1&issubtitle=1"
        let obj = try await getJSON(url)
        guard let list = obj["abslist"] as? [[String: Any]] else {
            throw SourceError.badResult
        }
        return list.compactMap { item in
            let rid = (item["DC_TARGETID"] as? String)
                ?? (item["MUSICRID"] as? String)?.replacingOccurrences(of: "MUSIC_", with: "")
            guard let rid, !rid.isEmpty,
                  let name = (item["NAME"] as? String) ?? (item["SONGNAME"] as? String)
            else { return nil }
            let singer = (item["ARTIST"] as? String) ?? "未知歌手"
            let albumName = item["ALBUM"] as? String
            let albumId = item["ALBUMID"] as? String
            let duration = Double(item["DURATION"] as? String ?? "") ?? 0
            guard duration >= 60 else { return nil } // 过滤少于1分钟（试听片段）
            var cover: String?
            if let short = item["web_albumpic_short"] as? String, !short.isEmpty {
                // short 形如 120/s4s99/70/xxx.jpg，首段是尺寸，换 500 拿大图
                let path = short.split(separator: "/", maxSplits: 1).last.map(String.init) ?? short
                cover = "https://img1.kuwo.cn/star/albumcover/500/\(path)"
            } else if let mv = item["hts_MVPIC"] as? String, !mv.isEmpty {
                cover = mv
            }
            var info: [String: Any] = [
                "name": name, "singer": singer, "source": "kw",
                "songmid": rid, "id": rid, "hash": rid,
                "interval": interval(duration),
                "_types": ["128k": [String: Any](), "320k": [String: Any](),
                           "flac": [String: Any]()],
            ]
            if let albumName { info["albumName"] = albumName; info["album"] = albumName }
            if let albumId { info["albumId"] = albumId }
            if let cover { info["img"] = cover }
            return makeSong(platform: "kw", plugin: plugin, id: rid,
                            title: name, singer: singer, album: albumName,
                            albumId: albumId, duration: duration, cover: cover,
                            musicInfo: info)
        }
    }
}
