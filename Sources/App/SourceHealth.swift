import Foundation

// MARK: - 音源健康管理（可用性检测 / 成功率 / 失效标记 / 诊断）

/// 失败分类，诊断页展示，让用户分清是网络、超时、音源还是没资源
enum SourceFailureCategory: String, Codable {
    case network = "网络问题"
    case timeout = "响应超时"
    case sourceError = "音源错误"
    case noResource = "无可用资源"

    static func classify(_ error: Error) -> SourceFailureCategory {
        if let e = error as? SourceError {
            switch e {
            case .timeout: return .timeout
            case .badResult: return .sourceError
            case .script(let m): return classify(message: m)
            }
        }
        if error is URLError { return .network }
        return classify(message: error.localizedDescription)
    }

    static func classify(message: String) -> SourceFailureCategory {
        let m = message.lowercased()
        if m.contains("超时") || m.contains("timeout") || m.contains("timed out") {
            return .timeout
        }
        if m.contains("not_found") || m.contains("无可用") || m.contains("没有返回")
            || m.contains("not found") || m.contains("404") || m.contains("版权")
            || m.contains("vip") || m.contains("付费") || m.contains("试听") {
            return .noResource
        }
        if m.contains("网络") || m.contains("offline") || m.contains("cannot connect")
            || m.contains("connection") || m.contains("dns") || m.contains("host")
            || m.contains("无法连接") || m.contains("互联网") {
            return .network
        }
        return .sourceError
    }
}

enum SourceHealthStatus: String {
    case healthy = "健康"
    case unstable = "不稳定"
    case dead = "已失效"
    case unknown = "未检测"
}

/// 单个音源的健康统计，持久化到 health.json（按 plugin.id 索引）
struct SourceHealthStats: Codable {
    var attempts = 0
    var successes = 0
    var failures = 0
    var consecutiveFailures = 0
    var lastSuccessAt: Date?
    var lastFailureAt: Date?
    var lastError: String?
    var lastErrorCategory: SourceFailureCategory?
    /// 成功请求的平均响应毫秒（指数滑动平均，偏重最近）
    var avgResponseMs: Double?
    /// 最近 20 次结果（true=成功），健康判定以近期为准，旧账不拖累
    var recentOutcomes: [Bool] = []

    var successRate: Double? {
        guard attempts > 0 else { return nil }
        return Double(successes) / Double(attempts)
    }

    var recentRate: Double? {
        guard !recentOutcomes.isEmpty else { return nil }
        return Double(recentOutcomes.filter { $0 }.count) / Double(recentOutcomes.count)
    }

    var status: SourceHealthStatus {
        guard attempts > 0, let rate = recentRate else { return .unknown }
        if consecutiveFailures >= 3 || rate < 0.5 { return .dead }
        if rate >= 0.8 { return .healthy }
        return .unstable
    }

    mutating func record(success: Bool, responseMs: Double?, error: Error?) {
        attempts += 1
        recentOutcomes.append(success)
        if recentOutcomes.count > 20 { recentOutcomes.removeFirst(recentOutcomes.count - 20) }
        if success {
            successes += 1
            consecutiveFailures = 0
            lastSuccessAt = Date()
            if let ms = responseMs {
                avgResponseMs = avgResponseMs.map { $0 * 0.7 + ms * 0.3 } ?? ms
            }
        } else {
            failures += 1
            consecutiveFailures += 1
            lastFailureAt = Date()
            if let error {
                lastError = error.localizedDescription
                lastErrorCategory = SourceFailureCategory.classify(error)
            }
        }
    }
}

extension SourceStore {
    func health(for plugin: SourcePlugin) -> SourceHealthStats {
        healthStats[plugin.id] ?? SourceHealthStats()
    }

    /// 记录一次取链/搜索结果（播放路径与探针共用）
    func recordHealth(pluginId: String, success: Bool,
                      responseMs: Double? = nil, error: Error? = nil) {
        var stats = healthStats[pluginId] ?? SourceHealthStats()
        stats.record(success: success, responseMs: responseMs, error: error)
        healthStats[pluginId] = stats
        saveHealth()
    }

    func resetHealth(for plugin: SourcePlugin) {
        healthStats.removeValue(forKey: plugin.id)
        saveHealth()
    }

    /// 立即检测（探针）：搜一首固定测试歌并取播放链接，只取链不播放。
    /// 结果计入统计；探针歌曲无资源时可能误报，UI 已注明仅供参考。
    /// 返回给用户看的一句话结论。
    func probe(plugin: SourcePlugin) async -> String {
        guard let runtime = runtime(for: plugin) else {
            let e = SourceError.script("音源脚本读不到，可能已被删除")
            recordHealth(pluginId: plugin.id, success: false, error: e)
            return "检测失败：\(e.localizedDescription)"
        }
        let start = Date()
        do {
            let song: Song
            if plugin.isLX {
                let declared = runtime.lxSourceCodes.isEmpty
                    ? (plugin.lxSources ?? ["wy", "kw"]) : runtime.lxSourceCodes
                let platforms = declared.filter { PlatformSearch.supported.contains($0) }
                guard let platform = platforms.first else {
                    throw SourceError.script("该音源声明的平台暂无内置搜索，无法探针检测")
                }
                let results = try await PlatformSearch.search(
                    platform: platform, keyword: "晴天 周杰伦", plugin: plugin)
                guard let first = results.first else {
                    throw SourceError.script("探针搜索无结果（NOT_FOUND）")
                }
                song = first
            } else {
                let results = try await runtime.search(keyword: "周杰伦")
                guard let first = results.first else {
                    throw SourceError.script("探针搜索无结果（NOT_FOUND）")
                }
                song = first
            }
            // 有些音源 128k 取链失败但 320k 正常，逐档试，任一成功即通过
            var lastError: Error = SourceError.script("音源没有返回播放地址")
            var okQuality: String?
            for q in ["320k", "128k", "flac"] {
                do {
                    _ = try await runtime.playURL(song: song, quality: q, exactQuality: true)
                    okQuality = q
                    break
                } catch {
                    lastError = error
                }
            }
            guard let okQuality else { throw lastError }
            let ms = Date().timeIntervalSince(start) * 1000
            recordHealth(pluginId: plugin.id, success: true, responseMs: ms)
            return "检测通过：\(okQuality) 取链成功，耗时 \(Int(ms))ms（未播放）"
        } catch {
            let ms = Date().timeIntervalSince(start) * 1000
            recordHealth(pluginId: plugin.id, success: false, responseMs: ms, error: error)
            let cat = SourceFailureCategory.classify(error)
            return "检测未通过（\(cat.rawValue)）：\(error.localizedDescription)"
        }
    }
}
