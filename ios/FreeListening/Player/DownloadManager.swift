import Foundation

struct DownloadedAudio: Codable, Identifiable, Hashable {
    var id: String            // book.id + "|" + episode.url
    var book: Book
    var episode: Episode
    var fileName: String
    var sizeBytes: Int64
    var downloadedAt: Date
}

/// 管理单集离线音频下载，供书架「已下载」页与离线播放使用。
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = DownloadManager()

    @Published private(set) var items: [DownloadedAudio] = []
    @Published private(set) var progressMap: [String: Double] = [:]
    @Published private(set) var downloadingKeys: Set<String> = []
    @Published var toastMessage: String?

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var pendingMeta: [String: (book: Book, episode: Episode)] = [:]
    private let sessionDelegateQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.freelist.downloadSession"
        q.maxConcurrentOperationCount = 1
        return q
    }()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpShouldSetCookies = true
        return URLSession(configuration: config, delegate: self, delegateQueue: sessionDelegateQueue)
    }()

    private var dirURL: URL {
        let dir = AppPaths.supportDirectory.appendingPathComponent("DownloadedAudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var metaFile: URL {
        AppPaths.supportDirectory.appendingPathComponent("downloads.json")
    }

    private override init() {
        super.init()
        if let data = try? Data(contentsOf: metaFile),
           let saved = try? JSONDecoder().decode([DownloadedAudio].self, from: data) {
            items = saved
        }
        // 清理记录存在但文件已被删除的条目
        items = items.filter { item in
            FileManager.default.fileExists(atPath: dirURL.appendingPathComponent(item.fileName).path)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: metaFile, options: .atomic)
        }
    }

    func localURL(bookId: String, episodeUrl: String) -> URL? {
        let key = bookId + "|" + episodeUrl
        guard let item = items.first(where: { $0.id == key }) else { return nil }
        let url = dirURL.appendingPathComponent(item.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isDownloaded(_ book: Book, _ episode: Episode) -> Bool {
        localURL(bookId: book.id, episodeUrl: episode.url) != nil
    }

    func isDownloading(bookId: String, episodeUrl: String) -> Bool {
        downloadingKeys.contains(bookId + "|" + episodeUrl)
    }

    func progress(bookId: String, episodeUrl: String) -> Double {
        progressMap[bookId + "|" + episodeUrl] ?? 0
    }

    /// 下载指定书籍的指定单集（解析真实音频地址后走 URLSession 完整携带请求头下载）。
    func download(book: Book, episode: Episode) {
        let key = book.id + "|" + episode.url
        if isDownloaded(book, episode) {
            toastMessage = "这一集已下载过了"
            return
        }
        if downloadingKeys.contains(key) {
            toastMessage = "这一集正在下载中"
            return
        }
        downloadingKeys.insert(key)
        progressMap[key] = 0
        pendingMeta[key] = (book, episode)

        PluginManager.shared.resolveAudio(sourceId: book.sourceId, episodeUrl: episode.url) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let audio):
                self.startURLDownload(urlString: audio.url, extraHeaders: audio.headers, key: key, episodeUrl: episode.url)
            case .failure:
                PluginManager.shared.fallbackAudio(sourceId: book.sourceId, episodeUrl: episode.url) { [weak self] retry in
                    guard let self = self else { return }
                    switch retry {
                    case .success(let audio):
                        self.startURLDownload(urlString: audio.url, extraHeaders: audio.headers, key: key, episodeUrl: episode.url)
                    case .failure(let error):
                        self.fail(key: key, message: "解析下载地址失败：" + error.localizedDescription)
                    }
                }
            }
        }
    }

    private func startURLDownload(urlString: String, extraHeaders: [String: String], key: String, episodeUrl: String) {
        guard let url = URL(string: urlString) else {
            fail(key: key, message: "音频下载地址无效")
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
        }
        if req.value(forHTTPHeaderField: "Referer") == nil {
            req.setValue(episodeUrl.hasPrefix("http") ? episodeUrl : (PluginManager.shared.source(id: pendingMeta[key]?.book.sourceId ?? "")?.url ?? ""), forHTTPHeaderField: "Referer")
        }
        if req.value(forHTTPHeaderField: "Cookie") == nil,
           let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
            req.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        let task = session.downloadTask(with: req)
        task.taskDescription = key
        tasks[key] = task
        task.resume()
    }

    private func fail(key: String, message: String) {
        tasks.removeValue(forKey: key)
        pendingMeta.removeValue(forKey: key)
        downloadingKeys.remove(key)
        progressMap.removeValue(forKey: key)
        toastMessage = message
    }

    func delete(_ item: DownloadedAudio) {
        try? FileManager.default.removeItem(at: dirURL.appendingPathComponent(item.fileName))
        items.removeAll { $0.id == item.id }
        persist()
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let key = downloadTask.taskDescription else { return }
        let fraction: Double
        if totalBytesExpectedToWrite > 0 {
            fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else {
            fraction = 0.3
        }
        DispatchQueue.main.async { [weak self] in
            self?.progressMap[key] = fraction
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let key = downloadTask.taskDescription else { return }
        var rawExt = downloadTask.response?.url?.pathExtension.lowercased() ?? "mp3"
        if rawExt.count > 5 || rawExt.isEmpty { rawExt = "mp3" }
        rawExt = String(rawExt.filter { $0.isLetter || $0.isNumber })
        let ext = rawExt.isEmpty ? "mp3" : rawExt
        let filename = "\(UUID().uuidString).\(ext)"
        let dest = dirURL.appendingPathComponent(filename)

        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let meta = DispatchQueue.main.sync { self.pendingMeta[key] }
            let capturedBook = meta?.book
            let capturedEpisode = meta?.episode

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard let book = capturedBook, let episode = capturedEpisode else {
                    try? FileManager.default.removeItem(at: dest)
                    self.fail(key: key, message: "下载信息丢失")
                    return
                }
                self.tasks.removeValue(forKey: key)
                self.pendingMeta.removeValue(forKey: key)
                self.downloadingKeys.remove(key)
                self.progressMap.removeValue(forKey: key)
                self.items.removeAll { $0.id == key }
                self.items.insert(DownloadedAudio(id: key, book: book, episode: episode, fileName: filename, sizeBytes: size, downloadedAt: Date()), at: 0)
                self.persist()
                self.toastMessage = "已下载「\(episode.title)」"
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.fail(key: key, message: "保存下载文件失败：" + error.localizedDescription)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let key = task.taskDescription else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // didFinishDownloadingTo 已经处理过成功任务（file 已移走），这里仅处理失败
            if let error = error, (error as NSError).code != NSURLErrorCancelled {
                self.fail(key: key, message: "下载失败：" + error.localizedDescription)
            } else if self.downloadingKeys.contains(key) && self.items.first(where: { $0.id == key }) == nil {
                self.tasks.removeValue(forKey: key)
                self.pendingMeta.removeValue(forKey: key)
                self.downloadingKeys.remove(key)
                self.progressMap.removeValue(forKey: key)
            }
        }
    }
}
