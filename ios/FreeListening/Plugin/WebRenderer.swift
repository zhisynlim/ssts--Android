import Foundation
import WebKit

/// 隐藏的 WKWebView 渲染/嗅探器：给插件 host.render / host.sniff / host.webViewUA 使用。
/// JS 线程通过信号量同步等待这里的结果。
final class WebRenderer {
    static let shared = WebRenderer()
    private var sessions: [UUID: WebRenderSession] = [:]
    private var cachedUA: String?

    static func encode(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: data, encoding: .utf8) else { return "{\"ok\":false,\"error\":\"编码失败\"}" }
        return s
    }

    static func parseOptions(_ json: String) -> [String: Any] {
        guard let d = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }

    static func renderSync(urlString: String, optionsJSON: String) -> String {
        let options = parseOptions(optionsJSON)
        let waitMs = (options["waitMs"] as? Double) ?? 1200
        let timeout = max(20.0, waitMs / 1000.0 + 25.0)
        return runSync(urlString: urlString, options: options, sniff: false, timeout: timeout, waitMs: waitMs)
    }

    static func sniffSync(urlString: String, optionsJSON: String) -> String {
        let options = parseOptions(optionsJSON)
        let waitMs = (options["waitMs"] as? Double) ?? 4500
        let timeout = max(25.0, waitMs / 1000.0 + 25.0)
        return runSync(urlString: urlString, options: options, sniff: true, timeout: timeout, waitMs: waitMs)
    }

    private static func runSync(urlString: String, options: [String: Any], sniff: Bool, timeout: TimeInterval, waitMs: Double) -> String {
        let sem = DispatchSemaphore(value: 0)
        var output = encode(["ok": false, "error": "页面渲染不可用"])
        let desktop = (options["desktop"] as? Bool) ?? false
        let nativeUA = (options["nativeUA"] as? Bool) ?? false
        let script = (options["script"] as? String) ?? ""
        DispatchQueue.main.async {
            WebRenderer.shared.start(urlString: urlString,
                                     desktop: desktop,
                                     nativeUA: nativeUA,
                                     sniff: sniff,
                                     script: script,
                                     waitMs: waitMs,
                                     timeout: timeout) { result in
                switch result {
                case .success(let text):
                    var payload: [String: Any] = ["ok": true]
                    if sniff {
                        if let d = text.data(using: .utf8),
                           let arr = try? JSONSerialization.jsonObject(with: d) as? [String] {
                            payload["urls"] = arr
                        } else {
                            payload["urls"] = [String]()
                        }
                    } else {
                        payload["html"] = text
                    }
                    output = WebRenderer.encode(payload)
                case .failure(let error):
                    var payload: [String: Any] = ["ok": false, "error": error.localizedDescription]
                    let nserr = error as NSError
                    if nserr.domain == "WebRenderer", nserr.code == 2 {
                        payload["cancelled"] = true
                    }
                    output = WebRenderer.encode(payload)
                }
                sem.signal()
            }
        }
        if sem.wait(timeout: .now() + timeout + 10) == .timedOut {
            DispatchQueue.main.async { WebRenderer.shared.cancelAll() }
            return encode(["ok": false, "error": "页面加载超时", "cancelled": true])
        }
        return output
    }

    private func cancelAll() {
        let list = Array(sessions.values)
        sessions.removeAll()
        for session in list {
            session.cancel()
        }
    }

    private func start(urlString: String,
                       desktop: Bool,
                       nativeUA: Bool,
                       sniff: Bool,
                       script: String,
                       waitMs: Double,
                       timeout: TimeInterval,
                       completion: @escaping (Result<String, Error>) -> Void) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            completion(.failure(NSError(domain: "WebRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "无效的地址：\(urlString)"])))
            return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        if sniff {
            let hook = WKUserScript(source: WebRenderer.sniffHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            config.userContentController.addUserScript(hook)
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        if !nativeUA {
            webView.customUserAgent = desktop ? PluginRuntime.desktopUA() : PluginRuntime.mobileUA()
        }
        let session = WebRenderSession(webView: webView, sniff: sniff, script: script, waitMs: waitMs)
        let id = UUID()
        session.onFinish = { [weak self] result in
            completion(result)
            self?.sessions.removeValue(forKey: id)
            session.webView.stopLoading()
            session.webView.navigationDelegate = nil
        }
        sessions[id] = session
        webView.navigationDelegate = session
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: max(15, timeout - 5))
        if !nativeUA {
            request.setValue(desktop ? PluginRuntime.desktopUA() : PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
        }
        session.start(request)
    }

    func webViewUserAgentSync() -> String {
        if let cached = cachedUA { return cached }
        let sem = DispatchSemaphore(value: 0)
        var ua = ""
        DispatchQueue.main.async {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            webView.evaluateJavaScript("navigator.userAgent") { value, _ in
                if let s = value as? String { ua = s }
                sem.signal()
            }
        }
        if sem.wait(timeout: .now() + 6) == .success && !ua.isEmpty {
            cachedUA = ua
        }
        return ua.isEmpty ? PluginRuntime.mobileUA() : ua
    }

    // MARK: - 注入脚本

    static let sniffHookJS = """
    (function () {
      try {
        if (window.__flSniffInstalled) return;
        window.__flSniffInstalled = true;
        window.__sniffed = [];
        var add = function (u) {
          try { if (typeof u === 'string' && u) window.__sniffed.push(u); } catch (e) {}
        };
        var of = window.fetch;
        if (of) {
          window.fetch = function (input) {
            try { add(typeof input === 'string' ? input : (input && input.url)); } catch (e) {}
            return of.apply(this, arguments);
          };
        }
        var xo = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (m, u) { add(u); return xo.apply(this, arguments); };
        try {
          var d = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
          if (d && d.set) {
            Object.defineProperty(HTMLMediaElement.prototype, 'src', {
              get: d.get,
              set: function (v) { add(v); return d.set.call(this, v); },
              configurable: true
            });
          }
        } catch (e1) {}
        try {
          var oa = Element.prototype.setAttribute;
          Element.prototype.setAttribute = function (n, v) {
            if (String(n).toLowerCase() === 'src') add(v);
            return oa.apply(this, arguments);
          };
        } catch (e2) {}
      } catch (e) {}
    })();
    """

    static let collectSniffedJS = """
    (function () {
      var out = [];
      var seen = {};
      var add = function (u) {
        if (typeof u !== 'string' || !u) return;
        if (u.indexOf('blob:') === 0 || u.indexOf('data:') === 0) return;
        if (!seen[u]) { seen[u] = 1; out.push(u); }
      };
      try { (window.__sniffed || []).forEach(add); } catch (e) {}
      try { performance.getEntriesByType('resource').forEach(function (r) { add(r.name); }); } catch (e1) {}
      try { document.querySelectorAll('audio,video').forEach(function (el) { add(el.src); add(el.currentSrc); }); } catch (e2) {}
      try { document.querySelectorAll('source').forEach(function (el) { add(el.src); }); } catch (e3) {}
      return JSON.stringify(out);
    })()
    """
}

private final class WebRenderSession: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let sniff: Bool
    let script: String
    let waitMs: Double
    var onFinish: ((Result<String, Error>) -> Void)?
    private var finished = false
    private var watchdog: DispatchWorkItem?

    init(webView: WKWebView, sniff: Bool, script: String, waitMs: Double) {
        self.webView = webView
        self.sniff = sniff
        self.script = script
        self.waitMs = waitMs
        super.init()
    }

    func start(_ request: URLRequest) {
        let item = DispatchWorkItem { [weak self] in
            self?.finish(.failure(NSError(domain: "WebRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "页面加载超时"])))
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: item)
        webView.load(request)
    }

    func cancel() {
        finish(.failure(NSError(domain: "WebRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "已取消"])))
    }

    private func finish(_ result: Result<String, Error>) {
        if finished { return }
        finished = true
        watchdog?.cancel()
        let callback = onFinish
        onFinish = nil
        callback?(result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if finished { return }
        let wait = waitMs / 1000.0
        DispatchQueue.main.asyncAfter(deadline: .now() + min(1.0, wait * 0.4)) { [weak self] in
            guard let self = self, !self.finished else { return }
            self.syncCookies()
            if self.sniff {
                if !self.script.isEmpty {
                    webView.evaluateJavaScript(self.script) { _, _ in }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    guard let self = self, !self.finished else { return }
                    webView.evaluateJavaScript(WebRenderer.collectSniffedJS) { [weak self] value, _ in
                        guard let self = self else { return }
                        if let s = value as? String {
                            self.finish(.success(s))
                        } else {
                            self.finish(.success("[]"))
                        }
                    }
                }
            } else {
                let code = self.script.isEmpty ? "document.documentElement.outerHTML" : self.script
                webView.evaluateJavaScript(code) { [weak self] value, error in
                    guard let self = self else { return }
                    if let s = value as? String {
                        self.finish(.success(s))
                    } else if let value = value, !(value is NSNull) {
                        if JSONSerialization.isValidJSONObject(value),
                           let d = try? JSONSerialization.data(withJSONObject: value),
                           let s = String(data: d, encoding: .utf8) {
                            self.finish(.success(s))
                        } else {
                            self.finish(.success(String(describing: value)))
                        }
                    } else if let error = error {
                        self.finish(.failure(error))
                    } else {
                        self.finish(.success(""))
                    }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    private func syncCookies() {
        webView.evaluateJavaScript("document.cookie") { [weak self] value, _ in
            guard let cookieString = value as? String, !cookieString.isEmpty,
                  let url = self?.webView.url, let host = url.host else { return }
            for part in cookieString.split(separator: ";") {
                let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                let props: [HTTPCookiePropertyKey: Any] = [
                    .name: kv[0],
                    .value: kv[1],
                    .domain: host,
                    .path: "/"
                ]
                if let cookie = HTTPCookie(properties: props) {
                    HTTPCookieStorage.shared.setCookie(cookie)
                }
            }
        }
    }
}