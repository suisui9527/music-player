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
    /// 私有存储解码失败时置位：备份原件并禁止回写，避免空字典覆盖可恢复数据（S1）
    private var storageLoadFailed = false
    private let storageURL: URL
    private var pending: [String: (Result<String, Error>) -> Void] = [:]
    private(set) var logs: [String] = []

    init(plugin: SourcePlugin, script: String, storageURL: URL) throws {
        self.plugin = plugin
        self.storageURL = storageURL
        if FileManager.default.fileExists(atPath: storageURL.path) {
            if let data = try? Data(contentsOf: storageURL),
               let dict = try? JSONDecoder().decode([String: String].self, from: data) {
                storage = dict
            } else {
                storage = [:]
                storageLoadFailed = true
                Self.backupCorruptFile(storageURL)
            }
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
        if plugin.isLX {
            let hasHandler = context.evaluateScript(
                "!!(globalThis.__lxHandlers && typeof globalThis.__lxHandlers.request === 'function')"
            )?.toBool() ?? false
            if !hasHandler {
                throw SourceError.script("这个 LX 音源没有注册 request 处理器（on(EVENT_NAMES.request, ...)）")
            }
        } else {
            let hasSource = context.evaluateScript(
                "!!(globalThis.source && typeof globalThis.source.search === 'function' && typeof globalThis.source.playUrl === 'function')"
            )?.toBool() ?? false
            if !hasSource {
                throw SourceError.script("这个 JS 不是有效的音源：缺少 source.search / source.playUrl")
            }
        }
    }

    /// 损坏文件备份：复制为 <原名>.corrupt-<时间戳>，原件保留不动。
    static func backupCorruptFile(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.appendingPathExtension("corrupt-\(stamp)")
        try? FileManager.default.copyItem(at: url, to: backup)
        NSLog("[MusicPlayer] 数据文件损坏，已备份原件: %@ -> %@",
              url.lastPathComponent, backup.lastPathComponent)
    }

    // MARK: - 宿主桥

    private func installBridge() {
        let http: @convention(block) (String, String, String, String, String, Double) -> Void =
        { [weak self] callId, method, url, headersJSON, body, timeoutMs in
            self?.performHTTP(callId: callId, method: method, url: url,
                              headersJSON: headersJSON, body: body, timeoutMs: timeoutMs)
        }
        context.setObject(http, forKeyedSubscript: "__nativeHttp" as NSString)

        let timer: @convention(block) (Int, Double) -> Void = { [weak self] id, ms in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + max(0, ms) / 1000) { [weak self] in
                self?.context.evaluateScript("__fireTimer(\(id))")
            }
        }
        context.setObject(timer, forKeyedSubscript: "__nativeTimer" as NSString)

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
            // 原存储文件损坏时只改内存、不回写，保住原件待恢复（S1）
            if self.storageLoadFailed { return }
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
                             headersJSON: String, body: String, timeoutMs: Double = 15000) {
        func reply(ok: Bool, payload: String) {
            queue.async { [weak self] in
                self?.context.evaluateScript(
                    "__resolveHttp(\(Self.jsString(callId)), \(ok), \(Self.jsString(payload)))")
            }
        }
        guard let u = URL(string: url) else {
            reply(ok: false, payload: "无效的请求地址"); return
        }
        // 域名白名单 + SSRF 防护：导入时确认过的公网域名才放行（J1）
        if let reason = NetworkGuard.validateJSRequest(u, approvedDomains: plugin.approvedDomains) {
            reply(ok: false, payload: reason)
            return
        }
        var req = URLRequest(url: u, timeoutInterval: min(60, max(1, timeoutMs / 1000)))
        req.httpMethod = method
        if let data = headersJSON.data(using: .utf8),
           let headers = try? JSONDecoder().decode([String: String].self, from: data) {
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if method != "GET", !body.isEmpty { req.httpBody = Data(body.utf8) }
        // 专属会话 + 重定向逐跳校验：越权跳转在发包前拦截（J1）
        let guardDelegate = RedirectGuardDelegate(approvedDomains: plugin.approvedDomains)
        let session = URLSession(configuration: .ephemeral, delegate: guardDelegate,
                                 delegateQueue: nil)
        session.dataTask(with: req) { data, response, error in
            session.finishTasksAndInvalidate()
            if let blocked = guardDelegate.blockedRedirectReason {
                reply(ok: false, payload: blocked); return
            }
            if let error {
                reply(ok: false, payload: error.localizedDescription); return
            }
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let httpResponse = response as? HTTPURLResponse
            let status = httpResponse?.statusCode ?? 0
            var headers: [String: String] = [:]
            if let fields = httpResponse?.allHeaderFields {
                for (k, v) in fields { headers["\(k)"] = "\(v)" }
            }
            let obj: [String: Any] = ["status": status, "text": text, "headers": headers]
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

    /// 在 JS 里跑一段 async 表达式，结果 JSON.stringify 后回传。expr 引用 callId 占位符 __CALL_ID__。
    private func runAsync(_ expr: String) async throws -> String {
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
                let body = expr.replacingOccurrences(of: "__CALL_ID__",
                                                     with: Self.jsString(callId))
                let script = """
                (async () => {
                  try {
                    const r = await (\(body));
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

    func call(_ method: String, argsJSON: String) async throws -> String {
        let expr = """
        (async () => {
          const args = JSON.parse(\(Self.jsString(argsJSON)));
          const fn = globalThis.source && globalThis.source[\(Self.jsString(method))];
          if (typeof fn !== 'function') throw new Error('音源没有 \(method) 方法');
          return await fn(...args);
        })()
        """
        return try await runAsync(expr)
    }

    /// LX 格式调用：handler({action, source, info})，infoJSON 是 info 对象的 JSON 文本。
    func callLX(action: String, source: String, infoJSON: String) async throws -> String {
        let expr = """
        (async () => {
          const handler = globalThis.__lxHandlers && globalThis.__lxHandlers.request;
          if (typeof handler !== 'function') throw new Error('LX 音源没有 request 处理器');
          const info = JSON.parse(\(Self.jsString(infoJSON)));
          return await handler({ action: \(Self.jsString(action)),
                                 source: \(Self.jsString(source)), info: info });
        })()
        """
        return try await runAsync(expr)
    }

    /// LX 音源 inited 声明的平台代码；还没发 inited 时返回空数组。
    var lxSourceCodes: [String] {
        var codes: [String] = []
        queue.sync {
            let json = context.evaluateScript(
                "JSON.stringify(Object.keys((globalThis.__lxInited && globalThis.__lxInited.sources) || {}))"
            )?.toString() ?? "[]"
            if let data = json.data(using: .utf8),
               let list = try? JSONDecoder().decode([String].self, from: data) {
                codes = list
            }
        }
        return codes
    }

    /// LX 音源 inited 声明的音质（各平台 qualitys 合并去重），诊断页展示
    var lxQualities: [String] {
        var qualities: [String] = []
        queue.sync {
            let json = context.evaluateScript("""
            JSON.stringify(Object.values((globalThis.__lxInited && globalThis.__lxInited.sources) || {})
              .flatMap(s => (s && s.qualitys) || []))
            """)?.toString() ?? "[]"
            if let data = json.data(using: .utf8),
               let list = try? JSONDecoder().decode([String].self, from: data) {
                for q in list where !qualities.contains(q) { qualities.append(q) }
            }
        }
        return qualities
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

    func playURL(song: Song, quality: String, exactQuality: Bool = false) async throws -> (url: String, headers: [String: String]) {
        if plugin.isLX, let platform = song.platform {
            // LX：musicUrl 取链。所选音质失败时先补 320k 再降档，任一成功即播；
            // exactQuality 供健康探针逐档实测，不被内部兜底掩盖。
            var qualities = [quality]
            if !exactQuality {
                for q in ["320k", "128k", "flac"] where !qualities.contains(q) { qualities.append(q) }
            }
            var lastError: Error = SourceError.script("音源没有返回播放地址")
            for q in qualities {
                do {
                    let info = "{\"musicInfo\":\(song.rawJSON),\"type\":\(Self.jsString(q))}"
                    let json = try await callLX(action: "musicUrl", source: platform, infoJSON: info)
                    guard let data = json.data(using: .utf8) else { throw SourceError.badResult }
                    if let s = try? JSONDecoder().decode(String.self, from: data), !s.isEmpty {
                        return (s, [:])
                    }
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let url = obj["url"] as? String, !url.isEmpty {
                        return (url, obj["headers"] as? [String: String] ?? [:])
                    }
                    throw SourceError.script("音源没有返回播放地址")
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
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
        // LX 歌词可能只在 musicUrl 之后才有缓存，Player 保证先取链后取词。
        if plugin.isLX, let platform = song.platform {
            let info = "{\"musicInfo\":\(song.rawJSON)}"
            guard let json = try? await callLX(action: "lyric", source: platform, infoJSON: info),
                  let data = json.data(using: .utf8) else { return nil }
            if let s = try? JSONDecoder().decode(String.self, from: data) { return s }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return obj["lyric"] as? String
            }
            return nil
        }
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
        cb.resolve({ status: r.status, text: r.text, json: json, headers: r.headers || {} });
      } catch (e) { cb.reject(e); }
    };
    function __http(method, url, options) {
      options = options || {};
      return new Promise((resolve, reject) => {
        const id = String(++globalThis.__httpSeq);
        globalThis.__httpCallbacks[id] = { resolve, reject };
        __nativeHttp(id, method, String(url),
          JSON.stringify(options.headers || {}),
          options.body ? String(options.body) : '',
          Number(options.timeout) || 15000);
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

    // MARK: LX Music 自定义音源兼容层
    globalThis.console = {
      log: (...a) => __log(a.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' ')),
      info: (...a) => __log(a.join(' ')),
      warn: (...a) => __log(a.join(' ')),
      error: (...a) => __log(a.join(' ')),
    };
    globalThis.__timers = {};
    globalThis.__timerSeq = 0;
    globalThis.__fireTimer = function(id) {
      const t = globalThis.__timers[id];
      if (!t) return;
      delete globalThis.__timers[id];
      try { t.fn(...t.args); } catch (e) { __log('timer异常: ' + ((e && e.message) || e)); }
    };
    globalThis.setTimeout = function(fn, ms, ...args) {
      const id = ++globalThis.__timerSeq;
      globalThis.__timers[id] = { fn: fn, args: args };
      __nativeTimer(id, Number(ms) || 0);
      return id;
    };
    globalThis.clearTimeout = function(id) { delete globalThis.__timers[id]; };

    const __B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    globalThis.btoa = function(s) {
      s = String(s);
      let out = '';
      for (let i = 0; i < s.length; i += 3) {
        const a = s.charCodeAt(i) & 255;
        const b = i + 1 < s.length ? s.charCodeAt(i + 1) & 255 : 0;
        const c = i + 2 < s.length ? s.charCodeAt(i + 2) & 255 : 0;
        out += __B64[a >> 2] + __B64[((a & 3) << 4) | (b >> 4)];
        out += i + 1 < s.length ? __B64[((b & 15) << 2) | (c >> 6)] : '=';
        out += i + 2 < s.length ? __B64[c & 63] : '=';
      }
      return out;
    };
    globalThis.atob = function(s) {
      s = String(s).replace(/[^A-Za-z0-9+/=]/g, '');
      let out = '';
      for (let i = 0; i < s.length; i += 4) {
        const a = __B64.indexOf(s[i]);
        const b = __B64.indexOf(s[i + 1]);
        const c = s[i + 2] === '=' ? -1 : __B64.indexOf(s[i + 2]);
        const d = s[i + 3] === '=' ? -1 : __B64.indexOf(s[i + 3]);
        out += String.fromCharCode((a << 2) | (b >> 4));
        if (c >= 0) out += String.fromCharCode(((b & 15) << 4) | (c >> 2));
        if (d >= 0) out += String.fromCharCode(((c & 3) << 6) | d);
      }
      return out;
    };
    function __bufToString(buf, enc) {
      let bin = '';
      if (buf && buf.__bytes) {
        for (const b of buf.__bytes) bin += String.fromCharCode(b);
      } else {
        bin = String(buf == null ? '' : buf);
      }
      enc = String(enc || 'utf-8').toLowerCase();
      if (enc === 'base64') return globalThis.btoa(bin);
      if (enc === 'hex') {
        let h = '';
        for (let i = 0; i < bin.length; i++) {
          h += ('0' + bin.charCodeAt(i).toString(16)).slice(-2);
        }
        return h;
      }
      try { return decodeURIComponent(escape(bin)); } catch (e) { return bin; }
    }
    function __bufferFrom(str, enc) {
      str = String(str == null ? '' : str);
      enc = String(enc || 'utf-8').toLowerCase();
      let bin;
      if (enc === 'base64') bin = globalThis.atob(str);
      else if (enc === 'hex') {
        bin = '';
        for (let i = 0; i + 1 < str.length; i += 2) {
          bin += String.fromCharCode(parseInt(str.substr(i, 2), 16) || 0);
        }
      } else {
        bin = unescape(encodeURIComponent(str));
      }
      const bytes = [];
      for (let i = 0; i < bin.length; i++) bytes.push(bin.charCodeAt(i) & 255);
      return {
        __bytes: bytes,
        length: bytes.length,
        toString: function(e) { return __bufToString(this, e || 'utf-8'); },
      };
    }

    globalThis.__lxHandlers = {};
    globalThis.__lxInited = null;
    globalThis.lx = {
      EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
      env: { platform: 'ios', version: '0.2.0' },
      on: function(event, handler) { globalThis.__lxHandlers[event] = handler; },
      send: function(event, data) {
        if (event === 'inited') {
          globalThis.__lxInited = data || null;
        } else if (event === 'updateAlert') {
          // 只记录，不自动下载新版 JS
          __log('音源更新提示: ' + JSON.stringify(data || {}));
        }
      },
      request: function(url, options, callback) {
        if (typeof options === 'function') { callback = options; options = {}; }
        options = options || {};
        const headers = {};
        for (const k of Object.keys(options.headers || {})) {
          headers[k] = String(options.headers[k]);
        }
        let body = '';
        if (options.form && typeof options.form === 'object') {
          body = Object.keys(options.form)
            .map(k => encodeURIComponent(k) + '=' + encodeURIComponent(options.form[k]))
            .join('&');
          if (!headers['Content-Type'] && !headers['content-type']) {
            headers['Content-Type'] = 'application/x-www-form-urlencoded';
          }
        } else if (options.body != null) {
          if (typeof options.body === 'string') {
            body = options.body;
          } else if (options.body.__bytes) {
            body = __bufToString(options.body, 'utf-8');
          } else {
            body = JSON.stringify(options.body);
            if (!headers['Content-Type'] && !headers['content-type']) {
              headers['Content-Type'] = 'application/json';
            }
          }
        }
        __http(String(options.method || 'GET').toUpperCase(), url, {
          headers: headers, body: body, timeout: options.timeout,
        }).then(r => {
          callback(null, {
            statusCode: r.status,
            headers: r.headers || {},
            body: r.json != null ? r.json : r.text,
          });
        }).catch(e => callback(e instanceof Error ? e : new Error(String(e))));
      },
      utils: {
        buffer: { from: __bufferFrom, bufToString: __bufToString },
        crypto: {
          md5: (s) => __md5(String(s)),
          sha256: (s) => __sha256(String(s)),
        },
      },
    };
    """
}
