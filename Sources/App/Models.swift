import Foundation

struct Song: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String?
    var duration: Double?
    var cover: String?
    var sourceId: String
    var sourceName: String
    /// LX 平台代码（wy/kw/tx/kg/mg/qs），自有格式音源为 nil。旧数据无此字段，解码兼容。
    var platform: String?
    /// 原始字段 JSON，playUrl 时原样传回 JS 音源（里面可能有它需要的私有字段）
    var rawJSON: String

    var uniqueKey: String { sourceId + "|" + id }
}

struct SourcePlugin: Identifiable, Codable {
    var id: String
    var name: String
    var version: String
    var enabled: Bool
    var isDemo: Bool
    /// 导入时用户确认过的域名，运行时访问其他域名会被拦截
    var approvedDomains: [String]
    var importedAt: Date
    /// "lx" = LX Music 自定义音源格式，nil/"own" = 自有格式。旧 plugins.json 无此字段。
    var kind: String?
    /// LX 音源 inited 声明的平台代码，如 ["wy","tx","kg","kw","mg","qs"]
    var lxSources: [String]?

    var isLX: Bool { kind == "lx" }
}

/// 本地歌单（自建或导入），歌曲快照存本地，播放时仍走导入的音源取链
struct Playlist: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var cover: String?
    var songs: [Song]
    var createdAt: Date
}

enum LyricTheme: String, CaseIterable, Identifiable {
    case vivid = "炫彩"
    case classic = "原味"
    case minimal = "极简"
    var id: String { rawValue }
}

struct LyricLine: Identifiable {
    var id: Int
    var time: Double
    var text: String
}

enum LRCParser {
    static func parse(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let pattern = #"\[(\d+):(\d+(?:\.\d+)?)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for rawLine in text.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            let matches = regex.matches(in: rawLine, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let content = ns.substring(from: last.range.location + last.range.length)
                .trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }
            for m in matches {
                let min = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let sec = Double(ns.substring(with: m.range(at: 2))) ?? 0
                lines.append(LyricLine(id: lines.count, time: min * 60 + sec, text: content))
            }
        }
        return lines.sorted { $0.time < $1.time }
            .enumerated().map { LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text) }
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds)
    return String(format: "%d:%02d", s / 60, s % 60)
}
