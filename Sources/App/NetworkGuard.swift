import Foundation

/// 网络请求守卫（评审 J1）：
/// - JS 发起的请求：初始 URL 与每一次重定向都必须落在用户授权域名内，
///   且禁止指向本机/局域网地址（SSRF 防护），即便该地址被写进授权列表。
/// - 封面请求：只允许 https 公网地址（http 自动升级 https 再试）。
/// - 媒体播放地址：禁止本机/局域网地址。注意 AVPlayer 内部的重定向与
///   分片子请求不经过 URLSession 委托，无法逐跳校验，这是已知边界，
///   已在 SECURITY.md 说明。
enum NetworkGuard {

    /// 主机名是否指向本机或局域网（SSRF 目标）。
    /// 覆盖 localhost/*.local、IPv4 私有/环回/链路本地/保留段、
    /// IPv6 环回/链路本地/唯一本地，以及单整数、十六进制等数字 IP 写法。
    static func isPrivateOrLocalHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host = String(host.dropLast()) }
        if host.isEmpty { return true }
        if host == "localhost" || host.hasSuffix(".local") { return true }

        // IPv6 字面量（URL.host 已去掉方括号）
        if host.contains(":") {
            if host == "::1" || host == "::" { return true }
            if host.hasPrefix("fe8") || host.hasPrefix("fe9")
                || host.hasPrefix("fea") || host.hasPrefix("feb") { return true } // fe80::/10
            if host.hasPrefix("fc") || host.hasPrefix("fd") { return true }       // fc00::/7
            if host.hasPrefix("::ffff:") {
                return isPrivateOrLocalHost(String(host.dropFirst("::ffff:".count)))
            }
            return false
        }

        // 单整数 / 十六进制数字 IP（如 2130706433、0x7f000001）
        if let value = parseNumericHost(host) {
            return isPrivateIPv4(UInt32(truncatingIfNeeded: value))
        }

        // 点分十进制 IPv4（每段允许十进制/八进制/十六进制写法）
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, let octets = parseIPv4Octets(parts) {
            return isPrivateIPv4(octets)
        }
        // 形似 IP 但段数不对（如 127.1）：按数字主机处理，保守拦截
        if parts.allSatisfy({ parseNumericHost(String($0)) != nil }) { return true }
        return false
    }

    private static func parseNumericHost(_ s: String) -> UInt64? {
        if s.hasPrefix("0x") { return UInt64(s.dropFirst(2), radix: 16) }
        if s.count > 1, s.hasPrefix("0"), s.allSatisfy({ $0.isNumber }) {
            return UInt64(s, radix: 8)
        }
        if !s.isEmpty, s.allSatisfy({ $0.isNumber }) { return UInt64(s) }
        return nil
    }

    private static func parseIPv4Octets(_ parts: [Substring]) -> UInt32? {
        var value: UInt32 = 0
        for part in parts {
            guard let n = parseNumericHost(String(part)), n <= 255 else { return nil }
            value = (value << 8) | UInt32(n)
        }
        return value
    }

    private static func isPrivateIPv4(_ ip: UInt32) -> Bool {
        let a = ip >> 24, b = (ip >> 16) & 0xff
        switch a {
        case 0, 10, 127: return true                 // 本网段 / 私有 / 环回
        case 100 where (64...127).contains(b): return true  // CGNAT 100.64/10
        case 169 where b == 254: return true          // 链路本地
        case 172 where (16...31).contains(b): return true   // 私有
        case 192 where b == 168: return true          // 私有
        case 192 where b == 0: return true            // 192.0.0/24、192.0.2/24 文档段
        case 198 where b == 51 || b == 18 || b == 19: return true // 文档/基准段
        case 203 where b == 0: return true            // 文档段
        case 224...255: return true                   // 组播/保留/广播
        default: return false
        }
    }

    /// JS 请求目标校验。返回 nil 表示放行，否则是给脚本看的拒绝原因。
    static func validateJSRequest(_ url: URL, approvedDomains: [String]) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return "只允许 http/https 请求"
        }
        guard url.user == nil, url.password == nil else {
            return "请求地址不允许包含账号信息"
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return "无效的请求地址"
        }
        if isPrivateOrLocalHost(host) {
            return "禁止访问本机/局域网地址: \(host)"
        }
        let approved = Set(approvedDomains.map { $0.lowercased() })
        if !approved.contains(host) {
            return "域名未授权: \(host)（在音源管理里重新导入并确认）"
        }
        return nil
    }

    /// 封面地址规范化：http 升级 https；非 https 或本机/局域网地址返回 nil（不请求）。
    static func validatedCoverURL(_ raw: String) -> URL? {
        guard var comps = URLComponents(string: raw),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host?.lowercased(), !host.isEmpty,
              !isPrivateOrLocalHost(host) else { return nil }
        comps.scheme = "https"
        return comps.url
    }

    /// 媒体播放地址校验。返回 nil 表示放行，否则是拒绝原因。
    /// AVPlayer 内部重定向/分片无法逐跳校验（已知边界），这里只把关首跳。
    static func validateMediaURL(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return "播放地址只允许 http/https"
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return "播放地址无效"
        }
        if isPrivateOrLocalHost(host) {
            return "禁止播放本机/局域网地址: \(host)"
        }
        return nil
    }
}

/// JS 请求的重定向逐跳校验委托：每一跳都按授权域名复核，
/// 越权跳转在发出请求前取消，并记录原因供调用方报错。
final class RedirectGuardDelegate: NSObject, URLSessionTaskDelegate {
    private let approvedDomains: [String]
    private let lock = NSLock()
    private var blockedReason: String?

    init(approvedDomains: [String]) {
        self.approvedDomains = approvedDomains
    }

    var blockedRedirectReason: String? {
        lock.lock(); defer { lock.unlock() }
        return blockedReason
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url else {
            lock.lock(); blockedReason = "重定向地址无效"; lock.unlock()
            completionHandler(nil)
            return
        }
        if let reason = NetworkGuard.validateJSRequest(url, approvedDomains: approvedDomains) {
            lock.lock()
            blockedReason = "重定向被拦截：\(reason)"
            lock.unlock()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// 封面请求重定向校验：允许跨 CDN 域名跳转，但每一跳都必须是
/// https 公网地址，禁止跳回 http 或本机/局域网（J1）。
final class PublicHTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url,
              NetworkGuard.validatedCoverURL(url.absoluteString) != nil,
              url.scheme?.lowercased() == "https" else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
