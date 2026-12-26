import Foundation
import JavaScriptCore
import CommonCrypto
import CryptoKit
import CoreFoundation

enum PluginError: LocalizedError {
    case runtime(String)
    case call(String)

    var errorDescription: String? {
        switch self {
        case .runtime(let m), .call(let m): return m
        }
    }
}

final class PluginHostState {
    let pluginId: String
    let directory: URL

    var onLog: ((String) -> Void)?
    var onToast: ((String) -> Void)?
    var onProgress: ((String?) -> Void)?

    init(pluginId: String, directory: URL) {
        self.pluginId = pluginId
        self.directory = directory
    }

    var cacheDirectory: URL {
        let dir = directory.appendingPathComponent("Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

final class PluginRuntime {
    let pluginId: String
    let pluginName: String
    let state: PluginHostState
    private let context: JSContext

    init(pluginId: String, pluginName: String, directory: URL, scripts: [String], state: PluginHostState) throws {
        self.pluginId = pluginId
        self.pluginName = pluginName
        self.state = state
        guard let ctx = JSContext() else { throw PluginError.runtime("无法创建 JavaScript 运行环境") }
        self.context = ctx
        ctx.exceptionHandler = { _, value in
            if let v = value, let s = v.toString() {
                NSLog("[Plugin] JS exception: %@", s)
            }
        }
        exposeNatives()
        guard let bridgePath = Bundle.main.path(forResource: "bridge", ofType: "js"),
              let bridge = try? String(contentsOfFile: bridgePath, encoding: .utf8) else {
            throw PluginError.runtime("缺少内置 bridge.js")
        }
        ctx.evaluateScript(bridge, withSourceURL: URL(string: "bridge.js"))
        if let ex = ctx.exception {
            let msg = ex.toString() ?? ""
            ctx.exception = nil
            throw PluginError.runtime("bridge.js 加载失败：\(msg)")
        }
        for script in scripts {
            let fileURL = directory.appendingPathComponent(script)
            guard let code = try? String(contentsOf: fileURL, encoding: .utf8) else {
                throw PluginError.runtime("缺少脚本：\(script)")
            }
            ctx.evaluateScript(code, withSourceURL: fileURL)
            if let ex = ctx.exception {
                let msg = ex.toString() ?? ""
                ctx.exception = nil
                throw PluginError.runtime("\(script) 加载失败：\(msg)")
            }
        }
    }

    func sourceDescriptors() -> [[String: Any]] {
        let value = context.evaluateScript("__sourceDescriptors()")
        if let ex = context.exception {
            context.exception = nil
            NSLog("[Plugin] __sourceDescriptors exception: %@", ex.toString() ?? "")
            return []
        }
        guard let json = value?.toString(), let data = json.data(using: .utf8),
              let anyObj = try? JSONSerialization.jsonObject(with: data),
              let arr = anyObj as? [[String: Any]] else { return [] }
        return arr
    }

    func callSource(id: String, method: String, args: [Any]) -> Result<Any, PluginError> {
        guard let fn = context.objectForKeyedSubscript("__callSource") else {
            return .failure(.call("插件运行环境未就绪"))
        }
        let argsData = (try? JSONSerialization.data(withJSONObject: args)) ?? Data("[]".utf8)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let res = fn.call(withArguments: [id, method, argsJson])
        if let ex = context.exception {
            let msg = ex.toString() ?? "插件执行失败"
            context.exception = nil
            return .failure(.call(msg))
        }
        guard let json = res?.toString(), let data = json.data(using: .utf8),
              let anyObj = try? JSONSerialization.jsonObject(with: data),
              let obj = anyObj as? [String: Any] else {
            return .failure(.call("插件返回了无法解析的结果"))
        }
        if (obj["ok"] as? Bool) == true {
            return .success(obj["result"] ?? NSNull())
        }
        return .failure(.call((obj["error"] as? String) ?? "插件执行失败"))
    }

    func evaluateString(_ code: String) -> String? {
        let res = context.evaluateScript(code)
        if context.exception != nil {
            context.exception = nil
            return nil
        }
        return res?.toString()
    }

    // MARK: - 原生能力

    private func exposeNatives() {
        let ctx = context
        let pluginId = self.pluginId
        let state = self.state

        let request: @convention(block) (String, String) -> String = { url, opts in
            return PluginRuntime.performRequest(urlString: url, optionsJSON: opts)
        }
        ctx.setObject(unsafeBitCast(request, to: AnyObject.self), forKeyedSubscript: "__nRequest" as NSString)

        let requestBatch: @convention(block) (String, String, Int) -> String = { urlsJson, opts, concurrency in
            return PluginRuntime.performBatch(urlsJSON: urlsJson, optionsJSON: opts, concurrency: concurrency)
        }
        ctx.setObject(unsafeBitCast(requestBatch, to: AnyObject.self), forKeyedSubscript: "__nRequestBatch" as NSString)

        let status: @convention(block) (String, String) -> Int = { url, opts in
            return PluginRuntime.probeStatus(urlString: url, optionsJSON: opts)
        }
        ctx.setObject(unsafeBitCast(status, to: AnyObject.self), forKeyedSubscript: "__nStatus" as NSString)

        let log: @convention(block) (String) -> Void = { message in
            let handler = state.onLog
            DispatchQueue.main.async { handler?(message) }
        }
        ctx.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "__nLog" as NSString)

        let toast: @convention(block) (String) -> Void = { message in
            let handler = state.onToast
            DispatchQueue.main.async { handler?(message) }
        }
        ctx.setObject(unsafeBitCast(toast, to: AnyObject.self), forKeyedSubscript: "__nToast" as NSString)

        let progress: @convention(block) (String) -> Void = { info in
            let handler = state.onProgress
            let value: String? = info.isEmpty ? nil : info
            DispatchQueue.main.async { handler?(value) }
        }
        ctx.setObject(unsafeBitCast(progress, to: AnyObject.self), forKeyedSubscript: "__nProgress" as NSString)

        let prefGet: @convention(block) (String) -> String = { key in
            return UserDefaults.standard.string(forKey: "fl.pref.\(pluginId).\(key)") ?? ""
        }
        ctx.setObject(unsafeBitCast(prefGet, to: AnyObject.self), forKeyedSubscript: "__nPrefGet" as NSString)

        let prefSet: @convention(block) (String, String) -> Void = { key, value in
            UserDefaults.standard.set(value, forKey: "fl.pref.\(pluginId).\(key)")
        }
        ctx.setObject(unsafeBitCast(prefSet, to: AnyObject.self), forKeyedSubscript: "__nPrefSet" as NSString)

        let cacheRead: @convention(block) (String) -> String = { name in
            let url = PluginRuntime.cacheFile(state: state, name: name)
            return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        ctx.setObject(unsafeBitCast(cacheRead, to: AnyObject.self), forKeyedSubscript: "__nCacheRead" as NSString)

        let cacheWrite: @convention(block) (String, String) -> Void = { name, text in
            let url = PluginRuntime.cacheFile(state: state, name: name)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        ctx.setObject(unsafeBitCast(cacheWrite, to: AnyObject.self), forKeyedSubscript: "__nCacheWrite" as NSString)

        let cacheAge: @convention(block) (String) -> Double = { name in
            let url = PluginRuntime.cacheFile(state: state, name: name)
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let date = attrs[.modificationDate] as? Date else { return -1 }
            return Date().timeIntervalSince(date) * 1000.0
        }
        ctx.setObject(unsafeBitCast(cacheAge, to: AnyObject.self), forKeyedSubscript: "__nCacheAge" as NSString)

        let cookies: @convention(block) (String) -> String = { urlString in
            guard let url = URL(string: urlString), let list = HTTPCookieStorage.shared.cookies(for: url), !list.isEmpty else { return "" }
            return list.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        }
        ctx.setObject(unsafeBitCast(cookies, to: AnyObject.self), forKeyedSubscript: "__nCookies" as NSString)

        let userAgent: @convention(block) (Int) -> String = { desktop in
            return desktop != 0 ? PluginRuntime.desktopUA() : PluginRuntime.mobileUA()
        }
        ctx.setObject(unsafeBitCast(userAgent, to: AnyObject.self), forKeyedSubscript: "__nUserAgent" as NSString)

        let webViewUA: @convention(block) () -> String = {
            return WebRenderer.shared.webViewUserAgentSync()
        }
        ctx.setObject(unsafeBitCast(webViewUA, to: AnyObject.self), forKeyedSubscript: "__nWebViewUA" as NSString)

        let base64Decode: @convention(block) (String) -> String = { s in
            guard let data = Data(base64Encoded: s, options: .ignoreUnknownCharacters) else { return "" }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        }
        ctx.setObject(unsafeBitCast(base64Decode, to: AnyObject.self), forKeyedSubscript: "__nBase64Decode" as NSString)

        let base64Encode: @convention(block) (String) -> String = { s in
            return Data(s.utf8).base64EncodedString()
        }
        ctx.setObject(unsafeBitCast(base64Encode, to: AnyObject.self), forKeyedSubscript: "__nBase64Encode" as NSString)

        let md5: @convention(block) (String) -> String = { s in
            let digest = Insecure.MD5.hash(data: Data(s.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(unsafeBitCast(md5, to: AnyObject.self), forKeyedSubscript: "__nMD5" as NSString)

        let sha256: @convention(block) (String) -> String = { s in
            let digest = SHA256.hash(data: Data(s.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(unsafeBitCast(sha256, to: AnyObject.self), forKeyedSubscript: "__nSHA256" as NSString)

        let uuid: @convention(block) () -> String = {
            return UUID().uuidString.lowercased()
        }
        ctx.setObject(unsafeBitCast(uuid, to: AnyObject.self), forKeyedSubscript: "__nUUID" as NSString)

        let htmlDecode: @convention(block) (String) -> String = { s in
            return PluginRuntime.htmlDecode(s)
        }
        ctx.setObject(unsafeBitCast(htmlDecode, to: AnyObject.self), forKeyedSubscript: "__nHtmlDecode" as NSString)

        let aes: @convention(block) (String, String) -> String = { data, keyHex in
            return PluginRuntime.aesEcbDecrypt(base64: data, keyHex: keyHex)
        }
        ctx.setObject(unsafeBitCast(aes, to: AnyObject.self), forKeyedSubscript: "__nAesEcbDecrypt" as NSString)

        let sleep: @convention(block) (Int) -> Void = { ms in
            if ms > 0 { Thread.sleep(forTimeInterval: Double(min(ms, 60000)) / 1000.0) }
        }
        ctx.setObject(unsafeBitCast(sleep, to: AnyObject.self), forKeyedSubscript: "__nSleep" as NSString)

        let renderOnce: @convention(block) (String, String) -> String = { url, opts in
            return WebRenderer.renderSync(urlString: url, optionsJSON: opts)
        }
        ctx.setObject(unsafeBitCast(renderOnce, to: AnyObject.self), forKeyedSubscript: "__nRenderOnce" as NSString)

        let sniffOnce: @convention(block) (String, String) -> String = { url, opts in
            return WebRenderer.sniffSync(urlString: url, optionsJSON: opts)
        }
        ctx.setObject(unsafeBitCast(sniffOnce, to: AnyObject.self), forKeyedSubscript: "__nSniffOnce" as NSString)
    }

    // MARK: - 静态工具

    static func mobileUA() -> String {
        return UserDefaults.standard.string(forKey: SettingsStore.Keys.mobileUA) ?? SettingsStore.defaultMobileUA
    }

    static func desktopUA() -> String {
        return UserDefaults.standard.string(forKey: SettingsStore.Keys.desktopUA) ?? SettingsStore.defaultDesktopUA
    }

    static func cacheFile(state: PluginHostState, name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        return state.cacheDirectory.appendingPathComponent(safe.isEmpty ? "cache" : safe)
    }

    private static let httpSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = URLCache(memoryCapacity: 24 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()

    static func jsonString(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    static func performRequest(urlString: String, optionsJSON: String) -> String {
        return jsonString(performRequestDict(urlString: urlString, optionsJSON: optionsJSON))
    }

    /// 批量并行请求（供 bridge.js 的 host.getStrings 使用），返回 [bodyString 或 NSNull] 的 JSON 数组。
    static func performBatch(urlsJSON: String, optionsJSON: String, concurrency: Int) -> String {
        guard let data = urlsJSON.data(using: .utf8),
              let urls = (try? JSONSerialization.jsonObject(with: data)) as? [String],
              !urls.isEmpty else { return "[]" }
        let limit = max(1, min(8, concurrency > 0 ? concurrency : 4))
        var results: [Any] = [Any](repeating: NSNull(), count: urls.count)
        let lock = NSLock()

        func worker(_ index: Int, _ urlString: String) {
            let r = performRequestDict(urlString: urlString, optionsJSON: optionsJSON)
            let status = (r["status"] as? NSNumber)?.intValue ?? (r["status"] as? Int ?? 0)
            let ok = (r["error"] is NSNull || r["error"] == nil) && status >= 200 && status < 300
            let body: Any = ok ? (r["body"] as? String ?? "") : NSNull()
            lock.lock()
            results[index] = body
            lock.unlock()
        }

        if urls.count == 1 || limit == 1 {
            for (i, u) in urls.enumerated() { worker(i, u) }
        } else {
            let group = DispatchGroup()
            let permits = DispatchSemaphore(value: limit)
            for (i, u) in urls.enumerated() {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    permits.wait()
                    worker(i, u)
                    permits.signal()
                    group.leave()
                }
            }
            group.wait()
        }
        return jsonString(results)
    }

    static func performRequestDict(urlString: String, optionsJSON: String) -> [String: Any] {
        var options: [String: Any] = [:]
        if let d = optionsJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            options = obj
        }
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return ["status": 0, "url": urlString, "body": "", "error": "无效的地址：\(urlString)"]
        }

        let desktop = (options["desktop"] as? Bool) ?? false
        let finalOnly = (options["__finalOnly"] as? Bool) ?? false
        var timeout: TimeInterval = 12
        if let ms = options["timeoutMs"] as? Double, ms >= 1000 {
            timeout = ms / 1000.0
        } else if let t = options["timeout"] as? Double, t > 0 {
            timeout = t > 200 ? t / 1000.0 : t
        }
        timeout = min(20, max(5, timeout))
        let cachePolicy: NSURLRequest.CachePolicy = finalOnly ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy

        var request = URLRequest(url: url, cachePolicy: cachePolicy, timeoutInterval: timeout)
        let method = ((options["method"] as? String) ?? "GET").uppercased()
        request.httpMethod = method

        var headers: [String: String] = [:]
        if let h = options["headers"] as? [String: Any] {
            for (k, v) in h {
                if v is NSNull { continue }
                headers[k] = "\(v)"
            }
        }
        var hasUA = false
        for k in headers.keys where k.lowercased() == "user-agent" { hasUA = true }
        if !hasUA { headers["User-Agent"] = desktop ? desktopUA() : mobileUA() }
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }

        if let bodyValue = options["body"], !(bodyValue is NSNull) {
            let bodyString: String
            if let s = bodyValue as? String {
                bodyString = s
            } else if let d = try? JSONSerialization.data(withJSONObject: bodyValue),
                      let s = String(data: d, encoding: .utf8) {
                bodyString = s
            } else {
                bodyString = "\(bodyValue)"
            }
            if method == "POST" || method == "PUT" || method == "PATCH" {
                request.httpBody = bodyString.data(using: .utf8)
                var hasCT = false
                for k in headers.keys where k.lowercased() == "content-type" { hasCT = true }
                if !hasCT {
                    let ct = (options["contentType"] as? String) ?? "application/x-www-form-urlencoded"
                    request.setValue(ct, forHTTPHeaderField: "Content-Type")
                }
            }
        }

        let forcedEncoding = options["encoding"] as? String

        let sem = DispatchSemaphore(value: 0)
        let box = ResultBox()
        let task = httpSession.dataTask(with: request) { data, response, error in
            defer { sem.signal() }
            if let error = error {
                box.value = ["status": (response as? HTTPURLResponse)?.statusCode ?? 0,
                             "url": trimmed, "body": "", "error": error.localizedDescription]
                return
            }
            let http = response as? HTTPURLResponse
            let statusCode = http?.statusCode ?? 0
            let finalURL = response?.url?.absoluteString ?? trimmed
            let raw = data ?? Data()
            let contentType = http?.value(forHTTPHeaderField: "Content-Type")
            let text = finalOnly ? "" : decodeText(data: raw, contentType: contentType, forced: forcedEncoding)
            box.value = ["status": statusCode, "url": finalURL, "body": text, "error": NSNull()]
        }
        task.resume()
        if sem.wait(timeout: .now() + timeout + 3) == .timedOut {
            task.cancel()
            return ["status": 0, "url": trimmed, "body": "", "error": "请求超时"]
        }
        return box.value
    }

    private final class ResultBox {
        var value: [String: Any] = [:]
    }

    static func probeStatus(urlString: String, optionsJSON: String) -> Int {
        var options: [String: Any] = [:]
        if let d = optionsJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            options = obj
        }
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return 0 }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "GET"
        let desktop = (options["desktop"] as? Bool) ?? false
        if let h = options["headers"] as? [String: Any] {
            for (k, v) in h {
                if v is NSNull { continue }
                request.setValue("\(v)", forHTTPHeaderField: k)
            }
        }
        request.setValue(desktop ? desktopUA() : mobileUA(), forHTTPHeaderField: "User-Agent")

        let probe = StatusProbe()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        let session = URLSession(configuration: config, delegate: probe, delegateQueue: nil)
        let sem = DispatchSemaphore(value: 0)
        probe.onDone = { _ in sem.signal() }
        let task = session.dataTask(with: request)
        task.resume()
        if sem.wait(timeout: .now() + 12) == .timedOut {
            task.cancel()
        }
        session.invalidateAndCancel()
        return probe.status
    }

    private final class StatusProbe: NSObject, URLSessionDataDelegate {
        var status = 0
        var onDone: ((Int) -> Void)?
        private var finished = false

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            completionHandler(.cancel)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if finished { return }
            finished = true
            onDone?(status)
        }
    }

    static func decodeText(data: Data, contentType: String?, forced: String?) -> String {
        if data.isEmpty { return "" }
        if let forced = forced, let enc = stringEncoding(named: forced), let s = String(data: data, encoding: enc) {
            return s
        }
        if let ct = contentType, let name = charsetName(in: ct), let enc = stringEncoding(named: name),
           let s = String(data: data, encoding: enc) {
            return s
        }
        let head = String(data: data.prefix(4096), encoding: .isoLatin1) ?? ""
        if let name = charsetName(in: head), let enc = stringEncoding(named: name), enc != .utf8,
           let s = String(data: data, encoding: enc) {
            return s
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let enc = stringEncoding(named: "gbk"), let s = String(data: data, encoding: enc) { return s }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func charsetName(in text: String) -> String? {
        let lower = text.lowercased()
        guard let range = lower.range(of: "charset=") else { return nil }
        var rest = lower[range.upperBound...]
        if rest.hasPrefix("\"") || rest.hasPrefix("'") {
            rest = rest.dropFirst()
        }
        var name = ""
        for ch in rest {
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" {
                name.append(ch)
                if name.count > 20 { break }
            } else {
                break
            }
        }
        return name.isEmpty ? nil : name
    }

    private static func stringEncoding(named name: String) -> String.Encoding? {
        let n = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch n {
        case "utf-8", "utf8":
            return .utf8
        case "gbk", "gb2312", "gb18030", "gb-2312", "x-gbk", "gb_2312-80":
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String.Encoding(rawValue: enc)
        case "big5", "big5-hkscs":
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
            return String.Encoding(rawValue: enc)
        case "iso-8859-1", "latin1", "latin-1", "windows-1252":
            return .isoLatin1
        default:
            return nil
        }
    }

    static func htmlDecode(_ s: String) -> String {
        var out = s
        let map: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"),
            ("&ndash;", "–"), ("&hellip;", "…"), ("&copy;", "©"), ("&ldquo;", "“"), ("&rdquo;", "”")
        ]
        for (k, v) in map {
            out = out.replacingOccurrences(of: k, with: v)
        }
        return out
    }

    static func aesEcbDecrypt(base64: String, keyHex: String) -> String {
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { return "" }
        let key = Data(hexString: keyHex)
        guard key.count == 16 || key.count == 24 || key.count == 32, !data.isEmpty, data.count % 16 == 0 else { return "" }
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var outLen = 0
        let options = CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding)
        let outCapacity = out.count
        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outBuf in
            data.withUnsafeBytes { dataBuf in
                key.withUnsafeBytes { keyBuf in
                    CCCrypt(CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            options,
                            keyBuf.baseAddress, key.count,
                            nil,
                            dataBuf.baseAddress, data.count,
                            outBuf.baseAddress, outCapacity,
                            &outLen)
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        let dec = out.prefix(outLen)
        return String(data: dec, encoding: .utf8) ?? String(data: dec, encoding: .isoLatin1) ?? ""
    }
}

extension Data {
    init(hexString: String) {
        var hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hex.hasPrefix("0X") { hex = String(hex.dropFirst(2)) }
        var bytes: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            let pair = String(hex[idx..<next])
            if let b = UInt8(pair, radix: 16) { bytes.append(b) }
            idx = next
        }
        self.init(bytes)
    }
}