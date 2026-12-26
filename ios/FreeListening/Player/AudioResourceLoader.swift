import Foundation
import AVFoundation
import UniformTypeIdentifiers

/// 自定义 AVAssetResourceLoader：通过 URLSession 发起真实 HTTP 请求并把字节流交给 AVPlayer。
/// 解决 AVPlayer 原生 AVURLAsset 忽略 User-Agent / Referer 或重定向后丢失自定义请求头导致的 HTTP 403（“你没有访问所请求的资源的许可”）。
final class AudioResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    static let httpsScheme = "sxhttps"
    static let httpScheme = "sxhttp"

    static func assetURL(for original: URL) -> URL? {
        guard var comp = URLComponents(url: original, resolvingAgainstBaseURL: false) else { return nil }
        if comp.scheme?.lowercased() == "http" {
            comp.scheme = httpScheme
        } else {
            comp.scheme = httpsScheme
        }
        return comp.url
    }

    private static func originalURL(from assetURL: URL) -> URL? {
        guard var comp = URLComponents(url: assetURL, resolvingAgainstBaseURL: false) else { return nil }
        if comp.scheme?.lowercased() == httpScheme {
            comp.scheme = "http"
        } else {
            comp.scheme = "https"
        }
        return comp.url
    }

    private var session: URLSession!
    private let delegateQueue = OperationQueue()
    private let resourceQueue = DispatchQueue(label: "com.freelist.resourceLoader", qos: .userInitiated)
    private let lock = NSLock()

    private let headers: [String: String]
    private var contextsByTask: [Int: LoadingContext] = [:]
    private var invalidated = false

    private final class LoadingContext {
        let request: AVAssetResourceLoadingRequest
        let rangeStart: Int64
        var streamOffset: Int64 = 0      // 当前收到字节对应的文件绝对偏移
        var skipRemaining: Int64 = 0     // 服务器忽略 Range 时需跳过的字节数
        var deliveredEnd: Int64          // 已交给 AVPlayer 的数据末尾偏移
        var totalLength: Int64 = -1      // 文件总字节数（未知则为 -1）
        var finished = false
        var contentInfoSet = false

        init(request: AVAssetResourceLoadingRequest, rangeStart: Int64) {
            self.request = request
            self.rangeStart = rangeStart
            self.streamOffset = rangeStart
            self.deliveredEnd = rangeStart
        }
    }

    /// 创建并安装到 AVURLAsset 上；调用方必须强引用返回的 loader 直到播放结束。
    init(headers: [String: String]) {
        self.headers = headers
        delegateQueue.name = "com.freelist.resourceLoader.session"
        delegateQueue.maxConcurrentOperationCount = 1
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = nil
        super.init()
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func invalidate() {
        lock.lock()
        invalidated = true
        let all = Array(contextsByTask.values)
        contextsByTask.removeAll()
        lock.unlock()
        for ctx in all {
            if !ctx.finished {
                ctx.finished = true
                ctx.request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled, userInfo: nil))
            }
        }
        session.invalidateAndCancel()
    }

    func attach(to url: URL) -> AVPlayerItem? {
        guard let customURL = AudioResourceLoader.assetURL(for: url) else { return nil }
        let asset = AVURLAsset(url: customURL, options: nil)
        asset.resourceLoader.setDelegate(self, queue: resourceQueue)
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        lock.lock()
        if invalidated {
            lock.unlock()
            return false
        }
        lock.unlock()

        guard let requestURL = loadingRequest.request.url,
              let targetURL = AudioResourceLoader.originalURL(from: requestURL) else {
            loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL, userInfo: nil))
            return true
        }

        var rangeStart: Int64 = 0
        if let dataRequest = loadingRequest.dataRequest {
            rangeStart = max(0, dataRequest.requestedOffset)
        }

        var req = URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        var cookieHeader: String? = nil
        for (k, v) in headers {
            if k.lowercased() == "cookie" {
                cookieHeader = v
            }
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !hasHeader("User-Agent", in: headers) {
            req.setValue(PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
        }
        // 合并共享 CookieStorage 中已有的 Cookie（WebView 验证留下的会话令牌）
        let storageCookies = HTTPCookieStorage.shared.cookies(for: targetURL) ?? []
        if cookieHeader == nil && !storageCookies.isEmpty {
            let joined = storageCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            req.setValue(joined, forHTTPHeaderField: "Cookie")
        }
        if rangeStart > 0 {
            req.setValue("bytes=\(rangeStart)-", forHTTPHeaderField: "Range")
        }

        let ctx = LoadingContext(request: loadingRequest, rangeStart: rangeStart)
        ctx.streamOffset = rangeStart
        ctx.deliveredEnd = rangeStart
        let task = session.dataTask(with: req)
        lock.lock()
        if invalidated {
            lock.unlock()
            task.cancel()
            return true
        }
        contextsByTask[task.taskIdentifier] = ctx
        lock.unlock()
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        lock.lock()
        var foundKey: Int?
        for (key, ctx) in contextsByTask where ctx.request === loadingRequest {
            foundKey = key
            ctx.finished = true
            break
        }
        if let key = foundKey { contextsByTask.removeValue(forKey: key) }
        lock.unlock()
    }

    private func hasHeader(_ name: String, in dict: [String: String]) -> Bool {
        dict.keys.contains { $0.lowercased() == name.lowercased() }
    }

    // MARK: - URLSessionDataDelegate

    private func findContext(for task: URLSessionTask) -> LoadingContext? {
        lock.lock()
        defer { lock.unlock() }
        return contextsByTask[task.taskIdentifier]
    }

    private func removeContext(for task: URLSessionTask) -> LoadingContext? {
        lock.lock()
        defer { lock.unlock() }
        return contextsByTask.removeValue(forKey: task.taskIdentifier)
    }

    private func fillContentInfo(_ ctx: LoadingContext, response: HTTPURLResponse, contentTypeOverride: String? = nil) {
        guard !ctx.contentInfoSet, let info = ctx.request.contentInformationRequest else { return }
        var totalLength: Int64 = response.expectedContentLength > 0 ? response.expectedContentLength : -1
        let status = response.statusCode

        if let contentRange = headerValue("Content-Range", in: response.allHeaderFields) {
            // 形如 bytes 100-200/12345
            let parts = contentRange.components(separatedBy: CharacterSet(charactersIn: " /")).filter { !$0.isEmpty }
            if parts.count >= 3, parts[0].lowercased() == "bytes" {
                let rangeParts = parts[1].components(separatedBy: "-")
                if rangeParts.count == 2, let s = Int64(rangeParts[0]) {
                    ctx.streamOffset = s
                }
                if let t = Int64(parts[2]) { totalLength = t }
            }
        } else if status == 200 {
            // 服务器未按 Range 分段返回，从 0 开始发送：需要跳过 rangeStart 之前的字节
            ctx.streamOffset = 0
            if ctx.rangeStart > 0 { ctx.skipRemaining = ctx.rangeStart }
        }

        ctx.totalLength = totalLength
        info.contentLength = totalLength > 0 ? totalLength : ctx.rangeStart + max(0, response.expectedContentLength)
        info.isByteRangeAccessSupported = true

        let ext = (response.url?.pathExtension ?? "").lowercased()
        let mime = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        var contentType = contentTypeOverride
        if contentType == nil, let uti = UTType(filenameExtension: ext)?.identifier, uti != "public.data", !uti.contains("m3u8") {
            contentType = uti
        }
        if contentType == nil {
            if mime.contains("mpeg") || ext == "mp3" { contentType = AVFileType.mp3.rawValue }
            else if mime.contains("mp4") || mime.contains("m4a") || ext == "m4a" || ext == "aac" { contentType = AVFileType.m4a.rawValue }
            else if ext == "flac" { contentType = UTType("org.xiph.flac")?.identifier ?? AVFileType.m4a.rawValue }
            else if ext == "wav" { contentType = AVFileType.wav.rawValue }
            else { contentType = AVFileType.mp3.rawValue }
        }
        info.contentType = contentType
        ctx.contentInfoSet = true
    }

    private func headerValue(_ name: String, in headers: [AnyHashable: Any]) -> String? {
        for (k, v) in headers {
            if let key = k as? String, key.caseInsensitiveCompare(name) == .orderedSame {
                return "\(v)"
            }
        }
        return nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        guard let ctx = findContext(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        if http.statusCode < 200 || http.statusCode >= 300 {
            let desc = "服务器返回错误 (HTTP \(http.statusCode))"
            let err = NSError(domain: NSURLErrorDomain, code: NSURLErrorUnknown, userInfo: [
                NSLocalizedDescriptionKey: desc,
                "AVErrorHTTPStatusCodeKey": http.statusCode
            ])
            lock.lock()
            if !ctx.finished {
                ctx.finished = true
                contextsByTask.removeValue(forKey: dataTask.taskIdentifier)
            }
            lock.unlock()
            ctx.request.finishLoading(with: err)
            completionHandler(.cancel)
            return
        }
        fillContentInfo(ctx, response: http)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty, let ctx = findContext(for: dataTask), !ctx.finished else { return }

        var payload = data
        var chunkStart = ctx.streamOffset

        if ctx.skipRemaining > 0 {
            if Int64(payload.count) <= ctx.skipRemaining {
                ctx.skipRemaining -= Int64(payload.count)
                ctx.streamOffset += Int64(payload.count)
                return
            }
            let dropCount = Int(ctx.skipRemaining)
            payload = payload.subdata(in: dropCount..<payload.count)
            ctx.streamOffset += Int64(dropCount)
            chunkStart = ctx.streamOffset
            ctx.skipRemaining = 0
        }

        // 与 AVPlayer 当前需要的范围求交集（防止重复请求或重叠字节导致 currentOffset 错位）
        guard let dataRequest = ctx.request.dataRequest else {
            ctx.streamOffset = chunkStart + Int64(payload.count)
            return
        }
        let targetStart = max(chunkStart, ctx.deliveredEnd)
        if targetStart >= chunkStart + Int64(payload.count) {
            ctx.streamOffset = chunkStart + Int64(payload.count)
            return
        }
        let sliceStart = Int(targetStart - chunkStart)
        let slice = sliceStart == 0 ? payload : payload.subdata(in: sliceStart..<payload.count)
        dataRequest.respond(with: slice)
        ctx.deliveredEnd = targetStart + Int64(slice.count)
        ctx.streamOffset = chunkStart + Int64(payload.count)

        let consumed = dataRequest.currentOffset
        if !dataRequest.requestsAllDataToEndOfResource {
            let wantedEnd = dataRequest.requestedOffset + Int64(dataRequest.requestedLength)
            if consumed >= wantedEnd || (ctx.totalLength > 0 && consumed >= ctx.totalLength) {
                finish(ctx: ctx, task: dataTask, error: nil)
            }
        } else if ctx.totalLength > 0, consumed >= ctx.totalLength {
            finish(ctx: ctx, task: dataTask, error: nil)
        }
    }

    private func finish(ctx: LoadingContext, task: URLSessionTask, error: Error?) {
        lock.lock()
        if ctx.finished {
            lock.unlock()
            return
        }
        ctx.finished = true
        contextsByTask.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        if let error = error {
            ctx.request.finishLoading(with: error)
        } else {
            ctx.request.finishLoading()
        }
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let ctx = findContext(for: task) else { return }
        let nsErr = error as NSError?
        if let e = nsErr, e.code == NSURLErrorCancelled { return }
        if let ctxErr = error as? NSError, ctxErr.domain == NSURLErrorDomain, ctxErr.code == NSURLErrorCancelled { return }
        finish(ctx: ctx, task: task, error: error)
    }
}
