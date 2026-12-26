import Foundation
import WebKit
import UIKit

/// 隐藏的 WKWebView 渲染/嗅探器：给插件 host.render / host.sniff / host.webViewUA 使用。
/// 支持多个会话并发（最多 3 个同时加载），单个会话超时只取消自己，不影响其他源。
final class WebRenderer {
    static let shared = WebRenderer()
    private var sessions: [UUID: WebRenderSession] = [:]
    private let uaLock = NSLock()
    private var cachedUA: String?
    private let webPermits = DispatchSemaphore(value: 3)

    static func encode(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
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
        let waitMs = (options["waitMs"] as? NSNumber)?.doubleValue ?? 1200
        let timeout = max(12.0, min(20.0, waitMs / 1000.0 + 8.0))
        return runSync(urlString: urlString, options: options, sniff: false, timeout: timeout, waitMs: waitMs)
    }

    static func sniffSync(urlString: String, optionsJSON: String) -> String {
        let options = parseOptions(optionsJSON)
        let waitMs = (options["waitMs"] as? NSNumber)?.doubleValue ?? 3500
        let timeout = max(14.0, min(22.0, waitMs / 1000.0 + 10.0))
        return runSync(urlString: urlString, options: options, sniff: true, timeout: timeout, waitMs: waitMs)
    }

    private static func runSync(urlString: String, options: [String: Any], sniff: Bool, timeout: TimeInterval, waitMs: Double) -> String {
        let shared = WebRenderer.shared
        if shared.webPermits.wait(timeout: .now() + 8) == .timedOut {
            return encode(["ok": false, "error": "页面渲染排队超时"])
        }
        let token = UUID()
        let sem = DispatchSemaphore(value: 0)
        let outputBox = RenderOutputBox()
        let desktop = (options["desktop"] as? Bool) ?? false
        let nativeUA = (options["nativeUA"] as? Bool) ?? false
        let script = (options["script"] as? String) ?? ""

        DispatchQueue.main.async {
            shared.start(token: token,
                         urlString: urlString,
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
                    outputBox.value = WebRenderer.encode(payload)
                case .failure(let error):
                    var payload: [String: Any] = ["ok": false, "error": error.localizedDescription]
                    let nserr = error as NSError
                    if nserr.domain == "WebRenderer", nserr.code == 2 {
                        payload["cancelled"] = true
                    }
                    outputBox.value = WebRenderer.encode(payload)
                }
                shared.webPermits.signal()
                sem.signal()
            }
        }
        if sem.wait(timeout: .now() + timeout + 6) == .timedOut {
            DispatchQueue.main.async { shared.cancelSession(token) }
            return encode(["ok": false, "error": "页面加载超时"])
        }
        return outputBox.value
    }

    private func cancelSession(_ token: UUID) {
        guard let session = sessions[token] else { return }
        session.cancel()
    }

    private func start(token: UUID,
                       urlString: String,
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
            // 名额由本方法提前释放，不会进入 onFinish
            completion(.failure(NSError(domain: "WebRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "无效的地址：\(urlString)"])))
            return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        if sniff {
            let hook = WKUserScript(source: WebRenderer.sniffHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            config.userContentController.addUserScript(hook)
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        webView.isUserInteractionEnabled = false
        webView.alpha = 0.01
        if !nativeUA {
            webView.customUserAgent = desktop ? PluginRuntime.desktopUA() : PluginRuntime.mobileUA()
        }

        let session = WebRenderSession(webView: webView, sniff: sniff, script: script, waitMs: waitMs, timeout: timeout)
        if sniff {
            config.userContentController.add(WeakScriptMessageHandler { [weak session] body in
                if let s = body as? String { session?.receive(url: s) }
            }, name: "flSniff")
        }
        if let window = WebRenderer.keyWindow() {
            window.addSubview(webView)
        }

        sessions[token] = session
        session.onFinish = { [weak self, weak session] result in
            guard let self = self else { return }
            self.sessions.removeValue(forKey: token)
            session?.webView.stopLoading()
            session?.webView.navigationDelegate = nil
            session?.webView.removeFromSuperview()
            session?.webView.configuration.userContentController.removeScriptMessageHandler(forName: "flSniff")
            completion(result)
        }
        webView.navigationDelegate = session
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: min(15, max(8, timeout - 4)))
        if !nativeUA {
            request.setValue(desktop ? PluginRuntime.desktopUA() : PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
        }
        session.start(request)
    }

    private static func keyWindow() -> UIWindow? {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            if let key = ws.windows.first(where: { $0.isKeyWindow }) { return key }
        }
        return UIApplication.shared.windows.first { $0.isKeyWindow }
    }

    func webViewUserAgentSync() -> String {
        uaLock.lock()
        if let cached = cachedUA, !cached.isEmpty {
            uaLock.unlock()
            return cached
        }
        uaLock.unlock()
        if let saved = UserDefaults.standard.string(forKey: "fl.webview.ua"), !saved.isEmpty {
            uaLock.lock()
            cachedUA = saved
            uaLock.unlock()
            return saved
        }
        if Thread.isMainThread { return PluginRuntime.mobileUA() }

        let sem = DispatchSemaphore(value: 0)
        let uaBox = RenderOutputBox()
        DispatchQueue.main.async {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            webView.evaluateJavaScript("navigator.userAgent") { value, _ in
                if let s = value as? String { uaBox.value = WebRenderer.encode(["ua": s]) }
                sem.signal()
            }
        }
        if sem.wait(timeout: .now() + 3) == .success,
           let data = uaBox.value.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
           let ua = obj["ua"], !ua.isEmpty {
            uaLock.lock()
            cachedUA = ua
            uaLock.unlock()
            UserDefaults.standard.set(ua, forKey: "fl.webview.ua")
            return ua
        }
        return PluginRuntime.mobileUA()
    }

    // MARK: - 注入脚本

    static let sniffHookJS = """
    (function () {
      try {
        if (window.__flSniffInstalled) return;
        window.__flSniffInstalled = true;
        window.__sniffed = [];
        var post = function (u) {
          try {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.flSniff) {
              window.webkit.messageHandlers.flSniff.postMessage(u);
            }
          } catch (e) {}
        };
        var add = function (u) {
          try {
            if (!u || typeof u !== 'string') return;
            u = new URL(u, location.href).href;
            if (window.__sniffed.indexOf(u) < 0) window.__sniffed.push(u);
            post(u);
          } catch (e) {}
        };
        window.__flAddSniffed = add;
        var of = window.fetch;
        if (of) {
          window.fetch = function (input) {
            try { add(typeof input === 'string' ? input : (input && input.url)); } catch (e) {}
            return of.apply(this, arguments);
          };
        }
        var xo = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (m, u) { add(String(u)); return xo.apply(this, arguments); };
        try {
          var d = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
          if (d && d.set) {
            Object.defineProperty(HTMLMediaElement.prototype, 'src', {
              get: d.get,
              set: function (v) { add(String(v)); return d.set.call(this, v); },
              configurable: true
            });
          }
        } catch (e1) {}
        try {
          var oa = Element.prototype.setAttribute;
          Element.prototype.setAttribute = function (n, v) {
            if (String(n).toLowerCase() === 'src' && this.tagName && /^(AUDIO|VIDEO|SOURCE)$/i.test(this.tagName)) add(String(v));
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
        try {
          if (!u || typeof u !== 'string') return;
          u = new URL(u, location.href).href;
          if (u.indexOf('blob:') === 0 || u.indexOf('data:') === 0) return;
          if (!seen[u]) { seen[u] = 1; out.push(u); }
        } catch (e) {}
      };
      try { (window.__sniffed || []).forEach(add); } catch (e0) {}
      try { performance.getEntriesByType('resource').forEach(function (r) { add(r.name); }); } catch (e1) {}
      try { document.querySelectorAll('audio,video').forEach(function (el) { add(el.src); add(el.currentSrc); }); } catch (e2) {}
      try { document.querySelectorAll('source').forEach(function (el) { add(el.src); }); } catch (e3) {}
      return JSON.stringify(out);
    })()
    """
}

private final class RenderOutputBox {
    var value = ""
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private let handler: (Any) -> Void
    init(_ handler: @escaping (Any) -> Void) { self.handler = handler }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        handler(message.body)
    }
}

private final class WebRenderSession: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let sniff: Bool
    let script: String
    let waitMs: Double
    let timeout: TimeInterval
    var onFinish: ((Result<String, Error>) -> Void)?
    private var finished = false
    private var extractionStarted = false
    private var watchdog: DispatchWorkItem?
    private var fallbackTimer: DispatchWorkItem?
    private var pollTimer: Timer?
    private var deadline: Date = .distantFuture
    private var collected: [String] = []
    private var collectedSet = Set<String>()
    private static let audioRegex = try? NSRegularExpression(pattern: #"(?i)\.(m4a|mp3|m4b|flac|aac|ogg|wav|mp4|m3u8)(\?|#|$)"#)

    init(webView: WKWebView, sniff: Bool, script: String, waitMs: Double, timeout: TimeInterval) {
        self.webView = webView
        self.sniff = sniff
        self.script = script
        self.waitMs = waitMs
        self.timeout = timeout
        super.init()
    }

    func start(_ request: URLRequest) {
        deadline = Date().addingTimeInterval(timeout)
        let item = DispatchWorkItem { [weak self] in
            self?.finish(.failure(NSError(domain: "WebRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "页面加载超时"])))
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)

        // 有的网站广告统计请求一直挂起，导致 didFinish 迟迟不回调；超时兜底直接提取
        let fallback = DispatchWorkItem { [weak self] in
            self?.beginExtraction()
        }
        fallbackTimer = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + min(4.0, waitMs / 1000.0 + 2.0), execute: fallback)

        webView.load(request)
    }

    func receive(url: String) {
        guard sniff, !finished else { return }
        addCollected(url)
        if hasAudioMatch() {
            finish(.success(serializedCollected()))
        }
    }

    func cancel() {
        finish(.failure(NSError(domain: "WebRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "已取消"])))
    }

    private func finish(_ result: Result<String, Error>) {
        if finished { return }
        finished = true
        watchdog?.cancel()
        fallbackTimer?.cancel()
        pollTimer?.invalidate()
        pollTimer = nil
        // 结束会话时把页面脚本生成的 Cookie（防盗链令牌、验证 Cookie 等）同步进共享 CookieStorage 供音频请求使用
        syncCookies()
        let callback = onFinish
        onFinish = nil
        callback?(result)
    }

    private func beginExtraction() {
        if finished || extractionStarted { return }
        extractionStarted = true
        fallbackTimer?.cancel()
        syncCookies()
        if sniff {
            if !script.isEmpty {
                webView.evaluateJavaScript(script) { _, _ in }
            }
            deadline = min(deadline, Date().addingTimeInterval(waitMs / 1000.0))
            collectOnce()
            pollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] timer in
                guard let self = self, !self.finished else { timer.invalidate(); return }
                self.collectOnce()
                if Date() >= self.deadline {
                    timer.invalidate()
                    self.pollTimer = nil
                    self.finish(.success(self.serializedCollected()))
                }
            }
        } else {
            let code = script.isEmpty ? "document.documentElement.outerHTML" : script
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

    private func collectOnce() {
        webView.evaluateJavaScript(WebRenderer.collectSniffedJS) { [weak self] value, _ in
            guard let self = self, !self.finished, let s = value as? String,
                  let data = s.data(using: .utf8),
                  let arr = (try? JSONSerialization.jsonObject(with: data)) as? [String] else { return }
            for u in arr { self.addCollected(u) }
            if self.hasAudioMatch() {
                self.finish(.success(self.serializedCollected()))
            }
        }
    }

    private func addCollected(_ url: String) {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, u.hasPrefix("http"), !collectedSet.contains(u) else { return }
        collectedSet.insert(u)
        collected.append(u)
    }

    private func hasAudioMatch() -> Bool {
        guard let re = WebRenderSession.audioRegex else { return false }
        for u in collected {
            let range = NSRange(location: 0, length: (u as NSString).length)
            if re.firstMatch(in: u, range: range) != nil { return true }
        }
        return false
    }

    private func serializedCollected() -> String {
        guard let re = WebRenderSession.audioRegex else { return "[]" }
        let matches = collected.filter { u in
            re.firstMatch(in: u, range: NSRange(location: 0, length: (u as NSString).length)) != nil
        }
        let rest = collected.filter { !matches.contains($0) }
        let data = (try? JSONSerialization.data(withJSONObject: matches + rest)) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if finished || extractionStarted { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.8, (waitMs / 1000.0) * 0.35)) { [weak self] in
            self?.beginExtraction()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(.failure(error))
    }

    private func syncCookies() {
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            for cookie in cookies {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }
}
