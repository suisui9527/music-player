import Foundation
import JavaScriptCore
import CryptoKit

enum SourceError: LocalizedError {
    case script(String)
    case timeout
    case badResult
    var errorDescription: String? {
        switch self {
        case .script(let m): return m
        case .timeout: return "音源响应超时"
        case .badResult: return "音源返回了无法识别的数据"
        }
    }
}

/// 一个 JS 音源的运行环境。每个音源独立 JSContext，互不可见。
/// JS 只能用 host.http / host.crypto / host.storage / host.log。
final class SourceRuntime {
    let plugin: SourcePlugin
    private let context = JSContext()!
    private let queue = DispatchQueue(label: "source.runtime")
    private var storage: [String: String]
    private let storageURL: URL
    private var pending: [String: (Result<String, Error>) -> Void] = [:]
    private(set) var logs: [String] = []

    init(plugin: SourcePlugin, script: String, storageURL: URL) throws {
        self.plugin = plugin
        self.storageURL = storageURL
        if let data = try? Data(contentsOf: storageURL),
           let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            storage = dict
        } else {
            storage = [:]
        }
        context.exceptionHandler = { [weak self] _, exception in
            self?.logs.append("JS异常: \(exception?.toString() ?? "?")")
        }
        installBridge()
        context.evaluateScript(Self.shim)
        var code = script
        // 兼容 export default 写法
        code = code.replacingOccurrences(
            of: #"export\s+default\s+"#, with: "globalThis.source = ",
            options: .regularExpression)
        context.evaluateScript("var module = { exports: {} }; var exports = module.exports;")
        context.evaluateScript(code)
        context.evaluateScript("""
        if (!globalThis.source && module.exports && module.exports.search) {
          globalThis.source = module.exports;
        }
        """)
        let hasSource = context.evaluateScript(
            "!!(globalThis.source && typeof globalThis.source.search === 'function' && typeof globalThis.source.playUrl === 'function')"
        )?.toBool() ?? false
        if !hasSource {
            throw SourceError.script("这个 JS 不是有效的音源：缺少 source.search / source.playUrl")
        }
    }

    // MARK: - 宿主桥

    private func installBridge() {
        let http: @convention(block) (String, String, String, String, String) -> Void =
        { [weak self] callId, method, url, headersJSON, body in
            self?.performHTTP(callId: callId, method: method, url: url,
                              headersJSON: headersJSON, body: body)
        }
        context.setObject(http, forKeyedSubscript: "__nativeHttp" as NSString)

        let result: @convention(block) (String, Bool, String) -> Void =
        { [weak self] callId, ok, payload in
            guard let self else { return }
            self.queue.async {
                if let done = self.pending.removeValue(forKey: callId) {
                    done(ok ? .success(payload) : .failure(SourceError.script(payload)))
                }
            }
        }
        context.setObject(result, forKeyedSubscript: "__nativeResult" as NSString)

        let md5: @convention(block) (String) -> String = { s in
            Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let sha256: @convention(block) (String) -> String = { s in
            SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let b64e: @convention(block) (String) -> String = { Data($0.utf8).base64EncodedString() }
        let b64d: @convention(block) (String) -> String = { s in
            guard let d = Data(base64Encoded: s) else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }
        context.setObject(md5, forKeyedSubscript: "__md5" as NSString)
        context.setObject(sha256, forKeyedSubscript: "__sha256" as NSString)
        context.setObject(b64e, forKeyedSubscript: "__b64e" as NSString)
        context.setObject(b64d, forKeyedSubscript: "__b64d" as NSString)

        let get: @convention(block) (String) -> String? = { [weak self] key in self?.storage[key] }
        let set: @convention(block) (String, String) -> Void = { [weak self] key, value in
            guard let self else { return }
            self.storage[key] = value
            if let data = try? JSONEncoder().encode(self.storage) {
                try? data.write(to: self.storageURL, options: .atomic)
            }
        }
        context.setObject(get, forKeyedSubscript: "__storageGet" as NSString)
        context.setObject(set, forKeyedSubscript: "__storageSet" as NSString)

        let log: @convention(block) (String) -> Void = { [weak self] msg in
            self?.logs.append(msg)
            if (self?.logs.count ?? 0) > 100 { self?.logs.removeFirst() }
        }
        context.setObject(log, forKeyedSubscript: "__log" as NSString)
    }

    private func performHTTP(callId: String, method: String, url: String,
                             headersJSON: String, body: String) {
        func reply(ok: Bool, payload: String) {
            queue.async { [weak self] in
                self?.context.evaluateScript(
                    "__resolveHttp(\(Self.jsString(callId)), \(ok), \(Self.jsString(payload)))")
            }
        }
        guard let u = URL(string: url), let host = u.host else {
            reply(ok: false, payload: "无效的请求地址"); return
        }
        // 域名白名单：导入时确认过的才放行
        if !plugin.approvedDomains.contains(host) {
            reply(ok: false, payload: "域名未授权: \(host)（在音源管理里重新导入并确认）")
            return
        }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.httpMethod = method
        if let data = headersJSON.data(using: .utf8),
           let headers = try? JSONDecoder().decode([String: String].self, from: data) {
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if method != "GET", !body.isEmpty { req.httpBody = Data(body.utf8) }
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error {
                reply(ok: false, payload: error.localizedDescription); return
            }
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let obj: [String: Any] = ["status": status, "text": text]
            let json = (try? JSONSerialization.data(withJSONObject: obj))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            reply(ok: true, payload: json)
        }.resume()
    }

    static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data()
        let arr = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }

    // MARK: - 调用音源方法

    func call(_ method: String, argsJSON: String) async throws -> String {
        let callId = UUID().uuidString
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            let lock = NSLock()
            func finish(_ r: Result<String, Error>) {
                lock.lock(); defer { lock.unlock() }
                if resumed { return }
                resumed = true
                switch r {
                case .success(let v): cont.resume(returning: v)
                case .failure(let e): cont.resume(throwing: e)
                }
            }
            queue.async { [weak self] in
                guard let self else { finish(.failure(SourceError.badResult)); return }
                self.pending[callId] = finish
                let script = """
                (async () => {
                  try {
                    const args = JSON.parse(\(Self.jsString(argsJSON)));
                    const fn = globalThis.source[\(Self.jsString(method))];
                    if (typeof fn !== 'function') throw new Error('音源没有 \(method) 方法');
                    const r = await fn(...args);
                    __nativeResult(\(Self.jsString(callId)), true,
                      JSON.stringify(r === undefined ? null : r));
                  } catch (e) {
                    __nativeResult(\(Self.jsString(callId)), false,
                      String((e && e.message) || e));
                  }
                })();
                """
                self.context.evaluateScript(script)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak self] in
                self?.queue.async { self?.pending.removeValue(forKey: callId) }
                finish(.failure(SourceError.timeout))
            }
        }
    }

    func search(keyword: String, page: Int = 1) async throws -> [Song] {
        let args = try JSONSerialization.data(withJSONObject: [keyword, page])
        let json = try await call("search", argsJSON: String(data: args, encoding: .utf8) ?? "[]")
        guard let data = json.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { throw SourceError.badResult }
        return list.compactMap { item in
            guard let id = item["id"].map({ "\($0)" }),
                  let title = item["title"] as? String else { return nil }
            let raw = (try? JSONSerialization.data(withJSONObject: item))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return Song(
                id: id, title: title,
                artist: item["artist"] as? String ?? "未知歌手",
                album: item["album"] as? String,
                duration: (item["duration"] as? NSNumber)?.doubleValue,
                cover: item["cover"] as? String,
                sourceId: plugin.id, sourceName: plugin.name, rawJSON: raw)
        }
    }

    func playURL(song: Song, quality: String) async throws -> (url: String, headers: [String: String]) {
        let args = "[\(song.rawJSON), \(Self.jsString(quality))]"
        let json = try await call("playUrl", argsJSON: args)
        guard let data = json.data(using: .utf8) else { throw SourceError.badResult }
        if let s = try? JSONDecoder().decode(String.self, from: data), !s.isEmpty {
            return (s, [:])
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let url = obj["url"] as? String, !url.isEmpty {
            return (url, obj["headers"] as? [String: String] ?? [:])
        }
        throw SourceError.script("音源没有返回播放地址")
    }

    func lyric(song: Song) async -> String? {
        let args = "[\(song.rawJSON)]"
        guard let json = try? await call("lyric", argsJSON: args),
              let data = json.data(using: .utf8) else { return nil }
        if let s = try? JSONDecoder().decode(String.self, from: data) { return s }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj["lyric"] as? String
        }
        return nil
    }

    static let shim = """
    globalThis.__httpCallbacks = {};
    globalThis.__httpSeq = 0;
    globalThis.__resolveHttp = function(id, ok, payload) {
      const cb = globalThis.__httpCallbacks[id];
      if (!cb) return;
      delete globalThis.__httpCallbacks[id];
      if (!ok) { cb.reject(new Error(payload)); return; }
      try {
        const r = JSON.parse(payload);
        let json = null;
        try { json = JSON.parse(r.text); } catch (e) {}
        cb.resolve({ status: r.status, text: r.text, json: json });
      } catch (e) { cb.reject(e); }
    };
    function __http(method, url, options) {
      options = options || {};
      return new Promise((resolve, reject) => {
        const id = String(++globalThis.__httpSeq);
        globalThis.__httpCallbacks[id] = { resolve, reject };
        __nativeHttp(id, method, String(url),
          JSON.stringify(options.headers || {}),
          options.body ? String(options.body) : '');
      });
    }
    globalThis.host = {
      http: {
        get: (url, options) => __http('GET', url, options),
        post: (url, options) => __http('POST', url, options),
      },
      crypto: {
        md5: (s) => __md5(String(s)),
        sha256: (s) => __sha256(String(s)),
        base64Encode: (s) => __b64e(String(s)),
        base64Decode: (s) => __b64d(String(s)),
      },
      storage: {
        get: (k) => __storageGet(String(k)),
        set: (k, v) => __storageSet(String(k), String(v)),
      },
      log: (m) => __log(String(m)),
    };
    """
}
