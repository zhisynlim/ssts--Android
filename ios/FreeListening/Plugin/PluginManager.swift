import Foundation
import Combine
import CryptoKit

struct SearchResult {
    var books: [Book]
    var nextPage: Int?
    var totalPage: Int
}

struct CategoryPage {
    var books: [Book]
    var nextUrl: String?
    var currentPage: Int
    var totalPage: Int
}

struct PreparedPlugin {
    var id: String
    var dirName: String
    var name: String
    var version: String
    var author: String
    var desc: String
    var scripts: [String]
    var files: [String: Data]
}

final class PluginManager: ObservableObject {
    static let shared = PluginManager()

    @Published var plugins: [InstalledPlugin] = []
    @Published var sources: [SourceDescriptor] = []
    @Published var enabledSourceIds: Set<String> = []
    @Published var logs: [PluginLogEntry] = []
    @Published var ready = false
    @Published var installing = false
    @Published var sourceGroupOverrides: [String: String] = [:]
    @Published var customSourceGroups: [String] = []
    private var coverHeaderCache: [String: [String: String]] = [:]
    private let coverHeaderLock = NSLock()

    /// 推荐插件直链（来自上游仓库 README）。
    static let recommendedPlugins: [(title: String, url: String)] = [
        ("听书插件包 5.7（含 38 个听书源）", "https://gitee.com/whykan/ssxz/raw/master/Sources-v5.7.zip"),
        ("ebook 电子书插件合集", "https://gitee.com/whykan/ssxz/raw/master/ebook.zip")
    ]

    private enum Keys {
        static let plugins = "fl.installedPlugins"
        static let knownSources = "fl.knownSources"
        static let enabledSources = "fl.enabledSources"
        static let sourceOrder = "fl.sourceOrder"
        static let sourceGroupOverrides = "fl.sourceGroupOverrides"
        static let customSourceGroups = "fl.customSourceGroups"
    }

    private let defaults = UserDefaults.standard

    /// 插件 JSContext 不能跨线程并发执行，但不同 JSContext 各自串行执行可以真正并行。
    /// 分成播放解析、目录详情、搜索三组独立队列池，避免慢源搜索或大量目录翻页卡死音频解析。
    private final class PluginLane {
        let id: String
        let queue: DispatchQueue
        var runtimes: [String: PluginRuntime] = [:]
        init(id: String) {
            self.id = id
            self.queue = DispatchQueue(label: "com.freelist.plugins.lane." + id, qos: .userInitiated)
        }
    }

    private enum LaneGroup {
        case audio, detail, search
    }

    private lazy var audioLanes: [PluginLane] = (0..<2).map { PluginLane(id: "audio.\($0)") }
    private lazy var detailLanes: [PluginLane] = (0..<2).map { PluginLane(id: "detail.\($0)") }
    private lazy var searchLanes: [PluginLane] = (0..<4).map { PluginLane(id: "search.\($0)") }

    private var allLanes: [PluginLane] { audioLanes + detailLanes + searchLanes }
    private let schedulingLock = NSLock()
    private var roundRobin: [String: Int] = [:]
    private var lanePending: [String: Int] = [:]
    private var searchGeneration: Int = 0

    private var pluginsDirectory: URL { AppPaths.pluginsDirectory }

    private init() {
        loadPluginsState()
        reloadAll()
    }

    // MARK: - 持久化

    private func loadPluginsState() {
        if let data = defaults.data(forKey: Keys.plugins),
           let list = try? JSONDecoder().decode([InstalledPlugin].self, from: data) {
            plugins = list
        }
        // 清理磁盘上已不存在的插件目录记录
        plugins = plugins.filter { plugin in
            let dir = pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true)
            return FileManager.default.fileExists(atPath: dir.path)
        }
        let enabled = defaults.stringArray(forKey: Keys.enabledSources) ?? []
        enabledSourceIds = Set(enabled)
        sourceGroupOverrides = defaults.dictionary(forKey: Keys.sourceGroupOverrides) as? [String: String] ?? [:]
        customSourceGroups = defaults.stringArray(forKey: Keys.customSourceGroups) ?? []
    }

    private func savePlugins() {
        if let data = try? JSONEncoder().encode(plugins) {
            defaults.set(data, forKey: Keys.plugins)
        }
    }

    private func persistSourceState() {
        defaults.set(Array(enabledSourceIds), forKey: Keys.enabledSources)
    }

    // MARK: - 加载运行时

    func reloadAll() {
        let list = plugins.filter { $0.enabled }
        let base = pluginsDirectory
        invalidateAllLanes()
        DispatchQueue.global(qos: .userInitiated).async {
            var raw: [String: [[String: Any]]] = [:]
            var errors: [String] = []
            let group = DispatchGroup()
            let lock = NSLock()
            for plugin in list {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { group.leave() }
                    do {
                        let state = self.makeHostState(plugin: plugin)
                        let runtime = try PluginRuntime(pluginId: plugin.id, pluginName: plugin.name, directory: base.appendingPathComponent(plugin.dirName, isDirectory: true), scripts: plugin.scripts, state: state)
                        let descs = runtime.sourceDescriptors()
                        lock.lock()
                        raw[plugin.id] = descs
                        lock.unlock()
                    } catch {
                        lock.lock()
                        errors.append("\(plugin.name)：\(error.localizedDescription)")
                        lock.unlock()
                    }
                }
            }
            group.wait()
            let collected = raw
            let errorList = errors
            DispatchQueue.main.async {
                self.sources.removeAll()
                for plugin in list {
                    self.applyDescriptors(pluginId: plugin.id, pluginName: plugin.name, raw: collected[plugin.id] ?? [])
                }
                self.reconcileEnabled()
                self.ready = true
                for e in errorList { self.appendLog(plugin: "系统", message: e) }
                self.prewarmLanes()
            }
        }
    }

    private func makeHostState(plugin: InstalledPlugin) -> PluginHostState {
        let dir = pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true)
        let state = PluginHostState(pluginId: plugin.id, directory: dir)
        let pluginName = plugin.name
        state.onLog = { [weak self] msg in self?.appendLog(plugin: pluginName, message: msg) }
        state.onToast = { [weak self] msg in self?.appendLog(plugin: pluginName, message: "提示：" + msg) }
        return state
    }

    private func invalidateAllLanes() {
        let group = allLanes
        for lane in group {
            lane.queue.async { lane.runtimes.removeAll() }
        }
    }

    private func invalidateRuntime(pluginId: String) {
        let group = allLanes
        for lane in group {
            lane.queue.async { lane.runtimes.removeValue(forKey: pluginId) }
        }
    }

    private func prewarmLanes() {
        let list = plugins.filter { $0.enabled }
        guard !list.isEmpty else { return }
        let warmTargets: [PluginLane] = [audioLanes[0], detailLanes[0], searchLanes[0]]
        for lane in warmTargets {
            lane.queue.async {
                for plugin in list where lane.runtimes[plugin.id] == nil {
                    let dir = self.pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true)
                    let state = self.makeHostState(plugin: plugin)
                    if let rt = try? PluginRuntime(pluginId: plugin.id, pluginName: plugin.name, directory: dir, scripts: plugin.scripts, state: state) {
                        lane.runtimes[plugin.id] = rt
                    }
                }
            }
        }
    }

    private func loadRuntime(plugin: InstalledPlugin, completion: @escaping (Result<[[String: Any]], Error>) -> Void) {
        invalidateRuntime(pluginId: plugin.id)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let state = self.makeHostState(plugin: plugin)
                let runtime = try PluginRuntime(pluginId: plugin.id, pluginName: plugin.name, directory: self.pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true), scripts: plugin.scripts, state: state)
                let descs = runtime.sourceDescriptors()
                DispatchQueue.main.async { completion(.success(descs)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func applyDescriptors(pluginId: String, pluginName: String, raw: [[String: Any]]) {
        sources.removeAll { $0.pluginId == pluginId }
        for d in raw {
            let sid = d["id"] as? String ?? ""
            if sid.isEmpty { continue }
            let descriptor = SourceDescriptor(
                id: sid,
                pluginId: pluginId,
                pluginName: pluginName,
                name: (d["name"] as? String)?.nilIfEmpty ?? sid,
                url: d["url"] as? String ?? "",
                desc: d["description"] as? String ?? "",
                group: (d["group"] as? String)?.nilIfEmpty ?? "听书",
                enabledByDefault: (d["enabledByDefault"] as? Bool) ?? true,
                hasSearch: (d["hasSearch"] as? Bool) ?? false,
                hasCategory: (d["hasCategory"] as? Bool) ?? false,
                hasAudio: (d["hasAudio"] as? Bool) ?? false,
                hasLogin: (d["hasLogin"] as? Bool) ?? false,
                configJson: d["configJson"] as? String ?? "[]",
                loginUrl: d["loginUrl"] as? String ?? "",
                loginDesktop: (d["loginDesktop"] as? Bool) ?? false
            )
            sources.append(descriptor)
        }
    }

    private func reconcileEnabled() {
        var known = Set(defaults.stringArray(forKey: Keys.knownSources) ?? [])
        var enabled = enabledSourceIds
        for s in sources where !known.contains(s.id) {
            known.insert(s.id)
            if s.enabledByDefault { enabled.insert(s.id) }
        }
        let valid = Set(sources.map { $0.id })
        known = known.intersection(valid)
        enabled = enabled.intersection(valid)
        defaults.set(Array(known), forKey: Keys.knownSources)
        enabledSourceIds = enabled
        persistSourceState()

        let order = defaults.stringArray(forKey: Keys.sourceOrder) ?? []
        var index: [String: Int] = [:]
        for (i, id) in order.enumerated() { index[id] = i }
        sources.sort { a, b in
            let ia = index[a.id] ?? Int.max
            let ib = index[b.id] ?? Int.max
            if ia != ib { return ia < ib }
            return a.name < b.name
        }
    }

    // MARK: - 日志

    func appendLog(plugin: String, message: String) {
        let entry = PluginLogEntry(date: Date(), plugin: plugin, message: message)
        if Thread.isMainThread {
            pushLog(entry)
        } else {
            DispatchQueue.main.async { [weak self] in self?.pushLog(entry) }
        }
    }

    private func pushLog(_ entry: PluginLogEntry) {
        logs.insert(entry, at: 0)
        if logs.count > 300 { logs.removeLast(logs.count - 300) }
    }

    func clearLogs() {
        logs.removeAll()
    }

    // MARK: - 安装 / 卸载 / 开关

    func install(zipData: Data, origin: String, completion: @escaping (Result<InstalledPlugin, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let entries = try ZipReader.read(data: zipData)
                let prepared = try PluginManager.prepare(entries: entries)
                DispatchQueue.main.async {
                    self.commitInstall(prepared: prepared, origin: origin, completion: completion)
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func installFromURL(_ urlString: String, completion: @escaping (Result<InstalledPlugin, Error>) -> Void) {
        let trimmed = urlString.trimmed
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            completion(.failure(PluginError.runtime("请输入有效的插件包直链")))
            return
        }
        installing = true
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.installing = false
                if let error = error {
                    completion(.failure(PluginError.runtime("下载失败：" + error.localizedDescription)))
                    return
                }
                guard let data = data, !data.isEmpty else {
                    completion(.failure(PluginError.runtime("下载到的插件包是空的")))
                    return
                }
                self.install(zipData: data, origin: "网址") { result in completion(result) }
            }
        }.resume()
    }

    func installBuiltinSample(origin: String = "内置", completion: @escaping (Result<InstalledPlugin, Error>) -> Void) {
        guard let dir = Bundle.main.url(forResource: "BuiltinPlugins", withExtension: nil)?.appendingPathComponent("ShunSources", isDirectory: true) else {
            completion(.failure(PluginError.runtime("找不到内置示例源")))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                var entries: [String: Data] = [:]
                for name in names where !name.hasPrefix(".") {
                    let fileURL = dir.appendingPathComponent(name)
                    if let data = try? Data(contentsOf: fileURL) {
                        entries["ShunSources/" + name] = data
                    }
                }
                let prepared = try PluginManager.prepare(entries: entries)
                DispatchQueue.main.async {
                    self.commitInstall(prepared: prepared, origin: origin, completion: completion)
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func commitInstall(prepared: PreparedPlugin, origin: String, completion: @escaping (Result<InstalledPlugin, Error>) -> Void) {
        let fm = FileManager.default
        let dir = pluginsDirectory.appendingPathComponent(prepared.dirName, isDirectory: true)
        try? fm.removeItem(at: dir)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (rel, data) in prepared.files where !rel.contains("/") && !rel.contains("..") && !rel.isEmpty {
                try data.write(to: dir.appendingPathComponent(rel), options: .atomic)
            }
        } catch {
            completion(.failure(error))
            return
        }

        let record = InstalledPlugin(id: prepared.id,
                                     name: prepared.name,
                                     version: prepared.version,
                                     author: prepared.author,
                                     desc: prepared.desc,
                                     origin: origin,
                                     enabled: true,
                                     installedAt: Date(),
                                     dirName: prepared.dirName,
                                     scripts: prepared.scripts)

        loadRuntime(plugin: record) { result in
            switch result {
            case .failure(let error):
                try? fm.removeItem(at: dir)
                completion(.failure(PluginError.runtime("插件加载失败：" + error.localizedDescription)))
            case .success(let descs):
                if let idx = self.plugins.firstIndex(where: { $0.id == record.id }) {
                    self.plugins[idx] = record
                } else {
                    self.plugins.append(record)
                }
                self.savePlugins()
                self.applyDescriptors(pluginId: record.id, pluginName: record.name, raw: descs)
                self.reconcileEnabled()
                completion(.success(record))
            }
        }
    }

    func uninstall(_ plugin: InstalledPlugin) {
        invalidateRuntime(pluginId: plugin.id)
        sources.removeAll { $0.pluginId == plugin.id }
        plugins.removeAll { $0.id == plugin.id }
        try? FileManager.default.removeItem(at: pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true))
        savePlugins()
        reconcileEnabled()
    }

    func setPlugin(_ plugin: InstalledPlugin, enabled: Bool) {
        guard let idx = plugins.firstIndex(where: { $0.id == plugin.id }) else { return }
        var updated = plugins[idx]
        updated.enabled = enabled
        plugins[idx] = updated
        savePlugins()
        if enabled {
            loadRuntime(plugin: updated) { result in
                switch result {
                case .success(let descs):
                    self.applyDescriptors(pluginId: updated.id, pluginName: updated.name, raw: descs)
                    self.reconcileEnabled()
                case .failure(let error):
                    self.appendLog(plugin: updated.name, message: "启用失败：" + error.localizedDescription)
                    self.appendLog(plugin: "系统", message: "启用失败：" + error.localizedDescription)
                }
            }
        } else {
            invalidateRuntime(pluginId: updated.id)
            sources.removeAll { $0.pluginId == updated.id }
            reconcileEnabled()
        }
    }

    func setSource(_ id: String, enabled: Bool) {
        if enabled { enabledSourceIds.insert(id) } else { enabledSourceIds.remove(id) }
        persistSourceState()
    }

    // MARK: - 查询

    func source(id: String) -> SourceDescriptor? {
        sources.first { $0.id == id }
    }

    func enabledSources() -> [SourceDescriptor] {
        sources.filter { enabledSourceIds.contains($0.id) }
    }

    func sources(forPlugin pluginId: String) -> [SourceDescriptor] {
        sources.filter { $0.pluginId == pluginId }
    }

    var searchableSources: [SourceDescriptor] {
        enabledSources().filter { $0.hasSearch }
    }

    var categorySources: [SourceDescriptor] {
        enabledSources().filter { $0.hasCategory }
    }

    // MARK: - 插件调用

    func invalidatePendingSearches() {
        schedulingLock.lock()
        searchGeneration += 1
        schedulingLock.unlock()
    }

    private func currentSearchGeneration() -> Int {
        schedulingLock.lock()
        defer { schedulingLock.unlock() }
        return searchGeneration
    }

    private func pickLane(group: LaneGroup) -> PluginLane {
        let lanes: [PluginLane]
        switch group {
        case .audio: lanes = audioLanes
        case .detail: lanes = detailLanes
        case .search: lanes = searchLanes
        }
        schedulingLock.lock()
        defer { schedulingLock.unlock() }
        if group == .search {
            var best = lanes[0]
            var bestLoad = Int.max
            for lane in lanes {
                let load = (lanePending[lane.id] ?? 0)
                if load < bestLoad { bestLoad = load; best = lane }
            }
            lanePending[best.id, default: 0] += 1
            return best
        }
        let key = group == .audio ? "audio" : "detail"
        let idx = (roundRobin[key] ?? 0) % lanes.count
        roundRobin[key] = idx + 1
        let lane = lanes[idx]
        lanePending[lane.id, default: 0] += 1
        return lane
    }

    private func runtimeCall(sourceId: String, method: String, args: [Any],
                             laneGroup: LaneGroup,
                             expectedGeneration: Int? = nil,
                             completion: @escaping (Result<Any, PluginError>) -> Void) {
        guard let source = sources.first(where: { $0.id == sourceId }) else {
            completion(.failure(.call("找不到听书源")))
            return
        }
        guard let plugin = plugins.first(where: { $0.id == source.pluginId && $0.enabled }) else {
            completion(.failure(.call("插件未加载，请到插件页重新启用")))
            return
        }
        let lane = pickLane(group: laneGroup)
        lane.queue.async {
            defer {
                self.schedulingLock.lock()
                self.lanePending[lane.id] = max(0, (self.lanePending[lane.id] ?? 1) - 1)
                self.schedulingLock.unlock()
            }
            if let gen = expectedGeneration, self.currentSearchGeneration() != gen {
                DispatchQueue.main.async { completion(.failure(.call("搜索已取消"))) }
                return
            }
            if lane.runtimes[plugin.id] == nil {
                do {
                    let state = self.makeHostState(plugin: plugin)
                    let dir = self.pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true)
                    lane.runtimes[plugin.id] = try PluginRuntime(pluginId: plugin.id, pluginName: plugin.name, directory: dir, scripts: plugin.scripts, state: state)
                } catch {
                    DispatchQueue.main.async { completion(.failure(.runtime("插件加载失败：\(error.localizedDescription)"))) }
                    return
                }
            }
            guard let runtime = lane.runtimes[plugin.id] else {
                DispatchQueue.main.async { completion(.failure(.call("插件未加载，请到插件页重新启用"))) }
                return
            }
            let result = runtime.callSource(id: sourceId, method: method, args: args)
            DispatchQueue.main.async { completion(result) }
        }
    }

    func categoryMenus(sourceId: String, completion: @escaping (Result<[CategoryMenu], Error>) -> Void) {
        runtimeCall(sourceId: sourceId, method: "categoryMenus", args: [], laneGroup: .detail) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let value):
                var menus: [CategoryMenu] = []
                if let arr = value as? [[String: Any]] {
                    for m in arr {
                        var tabs: [SourceTab] = []
                        if let ts = m["tabs"] as? [[String: Any]] {
                            for t in ts {
                                let title = t.string("title").trimmed
                                let url = t.string("url").trimmed
                                if url.isEmpty { continue }
                                tabs.append(SourceTab(title: title.isEmpty ? url : title, url: url))
                            }
                        }
                        if tabs.isEmpty { continue }
                        let title = m.string("title").trimmed
                        menus.append(CategoryMenu(title: title.isEmpty ? "分类" : title, tabs: tabs))
                    }
                }
                completion(.success(menus))
            }
        }
    }

    func categoryPage(sourceId: String, url: String, completion: @escaping (Result<CategoryPage, Error>) -> Void) {
        runtimeCall(sourceId: sourceId, method: "categoryPage", args: [url], laneGroup: .detail) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let value):
                guard let dict = value as? [String: Any] else {
                    completion(.failure(PluginError.call("分类页没有返回数据")))
                    return
                }
                let books = self.mapBooks(dict["books"], sourceId: sourceId)
                let page = CategoryPage(books: books,
                                        nextUrl: dict.string("nextUrl").nilIfEmpty,
                                        currentPage: dict.int("currentPage", default: 1),
                                        totalPage: dict.int("totalPage", default: 1))
                completion(.success(page))
            }
        }
    }

    func search(sourceId: String, keyword: String, page: Int, completion: @escaping (Result<SearchResult, Error>) -> Void) {
        let gen = currentSearchGeneration()
        runtimeCall(sourceId: sourceId, method: "search", args: [keyword, page], laneGroup: .search, expectedGeneration: gen) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let value):
                guard let dict = value as? [String: Any] else {
                    completion(.failure(PluginError.call("搜索没有返回结果")))
                    return
                }
                let books = self.mapBooks(dict["books"], sourceId: sourceId)
                let total = dict.int("totalPage", default: page)
                let next: Int? = total > page ? page + 1 : nil
                completion(.success(SearchResult(books: books, nextPage: next, totalPage: total)))
            }
        }
    }

    func bookDetail(sourceId: String, bookUrl: String, fullPages: Bool = true, completion: @escaping (Result<BookDetailResult, Error>) -> Void) {
        runtimeCall(sourceId: sourceId, method: "bookDetail", args: [bookUrl, true, fullPages], laneGroup: .detail) { result in
            self.completeDetail(result: result, sourceId: sourceId, completion: completion)
        }
    }

    private func completeDetail(result: Result<Any, PluginError>, sourceId: String, completion: @escaping (Result<BookDetailResult, Error>) -> Void) {
        switch result {
        case .failure(let error):
            completion(.failure(error))
        case .success(let value):
            guard let dict = value as? [String: Any] else {
                completion(.failure(PluginError.call("没有读取到书籍详情")))
                return
            }
            var episodes: [Episode] = []
            if let arr = dict["episodes"] as? [[String: Any]] {
                for (i, e) in arr.enumerated() {
                    var url = e.string("url").trimmed
                    if !url.isEmpty { url = self.absolute(url, base: bookBaseURL(sourceId: sourceId)) }
                    var title = e.string("title").trimmed
                    if title.isEmpty { title = "第 \(i + 1) 集" }
                    if url.isEmpty { continue }
                    let ep = Episode(title: title,
                                     url: url,
                                     isFree: e.bool("isFree", default: true),
                                     live: e.bool("live", default: false),
                                     broadcastDate: e.string("broadcastDate").nilIfEmpty,
                                     startTime: e.double("startTime"))
                    episodes.append(ep)
                }
            }
            let detail = BookDetailResult(title: dict.string("title").nilIfEmpty,
                                          intro: dict.string("intro").nilIfEmpty,
                                          author: dict.string("author").nilIfEmpty,
                                          artist: dict.string("artist").nilIfEmpty,
                                          coverUrl: dict.string("coverUrl").nilIfEmpty.map { self.absolute($0, base: self.source(id: sourceId)?.url ?? "") },
                                          status: dict.string("status").nilIfEmpty,
                                          episodes: episodes)
            completion(.success(detail))
        }
    }

    private func bookBaseURL(sourceId: String) -> String {
        return source(id: sourceId)?.url ?? ""
    }

    /// 增量合并目录：传已知章节给插件的 updateEpisodes，避免每次从头重抓全部页面。
    func updateEpisodes(sourceId: String, bookUrl: String, known: [Episode], completion: @escaping (Result<BookDetailResult, Error>) -> Void) {
        let compact: [[String: Any]] = known.map { ["url": $0.url, "title": $0.title] }
        runtimeCall(sourceId: sourceId, method: "updateEpisodes", args: [bookUrl, compact], laneGroup: .detail) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let value):
                if value is NSNull || !(value is [String: Any]) {
                    self.bookDetail(sourceId: sourceId, bookUrl: bookUrl, fullPages: true, completion: completion)
                    return
                }
                self.completeDetail(result: .success(value), sourceId: sourceId, completion: completion)
            }
        }
    }

    private func normalizeAudioURL(_ raw: String, episodeUrl: String, sourceId: String) -> String {
        var u = raw.trimmed
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
        if u.isEmpty { return episodeUrl }
        if u.hasPrefix("//") { u = "https:" + u }
        if u.lowercased().hasPrefix("http://") || u.lowercased().hasPrefix("https://") { return u }
        let base = episodeUrl.hasPrefix("http") ? episodeUrl : (source(id: sourceId)?.url ?? "")
        if let b = URL(string: base), let resolved = URL(string: u, relativeTo: b)?.absoluteString {
            return resolved
        }
        return absolute(u, base: source(id: sourceId)?.url ?? "")
    }

    func resolveAudio(sourceId: String, episodeUrl: String, completion: @escaping (Result<AudioResolve, Error>) -> Void) {
        runtimeCall(sourceId: sourceId, method: "audio", args: [episodeUrl], laneGroup: .audio) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let value):
                if let s = value as? String, !s.isEmpty {
                    completion(.success(AudioResolve(url: self.normalizeAudioURL(s, episodeUrl: episodeUrl, sourceId: sourceId), headers: [:])))
                    return
                }
                guard let dict = value as? [String: Any] else {
                    completion(.success(AudioResolve(url: episodeUrl, headers: [:])))
                    return
                }
                let rawUrl = dict.string("url").trimmed.isEmpty ? episodeUrl : dict.string("url")
                let url = self.normalizeAudioURL(rawUrl, episodeUrl: episodeUrl, sourceId: sourceId)
                var headers: [String: String] = [:]
                if let h = dict["headers"] as? [String: Any] {
                    for (k, v) in h { headers[k] = "\(v)" }
                }
                completion(.success(AudioResolve(url: url, headers: headers)))
            }
        }
    }

    /// 常规 audio() 解析失败或防盗链 403 时的兜底：直接在隐藏 WKWebView 中打开章节页嗅探真实媒体地址（浏览器自带 Cookie/UA）。
    func fallbackAudio(sourceId: String, episodeUrl: String, completion: @escaping (Result<AudioResolve, Error>) -> Void) {
        runtimeCall(sourceId: sourceId, method: "sniffAudio", args: [episodeUrl, true], laneGroup: .audio) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let value):
                if let s = value as? String, !s.isEmpty {
                    completion(.success(AudioResolve(url: self.normalizeAudioURL(s, episodeUrl: episodeUrl, sourceId: sourceId), headers: [:])))
                    return
                }
                guard let dict = value as? [String: Any] else {
                    completion(.failure(PluginError.call("未嗅探到可用音频")))
                    return
                }
                let url = self.normalizeAudioURL(dict.string("url"), episodeUrl: episodeUrl, sourceId: sourceId)
                var headers: [String: String] = [:]
                if let h = dict["headers"] as? [String: Any] { for (k, v) in h { headers[k] = "\(v)" } }
                if url.isEmpty { completion(.failure(PluginError.call("未嗅探到可用音频"))) }
                else { completion(.success(AudioResolve(url: url, headers: headers))) }
            }
        }
    }

    // MARK: - 源分组与封面请求头 / 登录状态

    func addSourceGroup(name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        if !customSourceGroups.contains(clean) {
            customSourceGroups.append(clean)
            defaults.set(customSourceGroups, forKey: Keys.customSourceGroups)
        }
        return clean
    }

    func setSourceGroup(sourceId: String, group: String) {
        let clean = group.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            sourceGroupOverrides.removeValue(forKey: sourceId)
        } else {
            sourceGroupOverrides[sourceId] = clean
            addSourceGroup(name: clean)
        }
        defaults.set(sourceGroupOverrides, forKey: Keys.sourceGroupOverrides)
    }

    func removeSourceGroup(name: String) {
        customSourceGroups.removeAll { $0 == name }
        for (k, v) in sourceGroupOverrides where v == name {
            sourceGroupOverrides.removeValue(forKey: k)
        }
        defaults.set(customSourceGroups, forKey: Keys.customSourceGroups)
        defaults.set(sourceGroupOverrides, forKey: Keys.sourceGroupOverrides)
    }

    func sourceGroupName(_ source: SourceDescriptor) -> String {
        return sourceGroupOverrides[source.id] ?? (source.group.isEmpty ? "听书" : source.group)
    }

    /// 把 Swift 字符串安全编码为 JS 字符串字面量
    /// 通知插件播放状态变化（playing / paused / stopped）
    func notifyPlaybackState(_ state: String) {
        let code = "__notifyPlaybackState(" + jsQuoted(state) + ")"
        let lane = detailLanes[1]
        lane.queue.async {
            var seen = Set<ObjectIdentifier>()
            for runtime in lane.runtimes.values {
                let id = ObjectIdentifier(runtime)
                if seen.insert(id).inserted {
                    _ = runtime.evaluateString(code)
                }
            }
        }
    }

    private func jsQuoted(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]),
              let arrayText = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(arrayText.dropFirst().dropLast())
    }

    /// coverHeaders 在插件里只是 URL 判断，开销极小；按源+封面域名缓存后异步取一次。
    func coverHeaders(sourceId: String, coverUrl: String, completion: @escaping ([String: String]) -> Void) {
        let host = URL(string: coverUrl)?.host ?? coverUrl
        let cacheKey = sourceId + "|" + host
        coverHeaderLock.lock()
        if let cached = coverHeaderCache[cacheKey] {
            coverHeaderLock.unlock()
            completion(cached)
            return
        }
        coverHeaderLock.unlock()
        guard let source = sources.first(where: { $0.id == sourceId }),
              let plugin = plugins.first(where: { $0.id == source.pluginId && $0.enabled }) else {
            completion([:])
            return
        }
        let lane = detailLanes[0]
        lane.queue.async {
            var headers: [String: String] = [:]
            do {
                if lane.runtimes[plugin.id] == nil {
                    let state = self.makeHostState(plugin: plugin)
                    let dir = self.pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true)
                    lane.runtimes[plugin.id] = try PluginRuntime(pluginId: plugin.id, pluginName: plugin.name, directory: dir, scripts: plugin.scripts, state: state)
                }
                if let runtime = lane.runtimes[plugin.id],
                   let json = runtime.evaluateString("__coverHeaders(\(self.jsQuoted(sourceId)), \(self.jsQuoted(coverUrl)))"),
                   let data = json.data(using: .utf8),
                   let dict = try JSONSerialization.jsonObject(with: data) as? [String: String] {
                    headers = dict
                }
            } catch {}
            self.coverHeaderLock.lock()
            self.coverHeaderCache[cacheKey] = headers
            self.coverHeaderLock.unlock()
            DispatchQueue.main.async { completion(headers) }
        }
    }

    func checkLogin(sourceId: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard let source = sources.first(where: { $0.id == sourceId }),
              let plugin = plugins.first(where: { $0.id == source.pluginId && $0.enabled }) else {
            completion(.failure(PluginError.call("插件未加载")))
            return
        }
        let lane = detailLanes[1]
        lane.queue.async {
            do {
                if lane.runtimes[plugin.id] == nil {
                    let state = self.makeHostState(plugin: plugin)
                    let dir = self.pluginsDirectory.appendingPathComponent(plugin.dirName, isDirectory: true)
                    lane.runtimes[plugin.id] = try PluginRuntime(pluginId: plugin.id, pluginName: plugin.name, directory: dir, scripts: plugin.scripts, state: state)
                }
                guard let runtime = lane.runtimes[plugin.id],
                      let json = runtime.evaluateString("__checkLogin(" + self.jsQuoted(sourceId) + ")"),
                      let outData = json.data(using: .utf8),
                      let out = try JSONSerialization.jsonObject(with: outData) as? [String: Any] else {
                    DispatchQueue.main.async { completion(.failure(PluginError.call("查询登录状态失败"))) }
                    return
                }
                DispatchQueue.main.async {
                    if out.bool("ok", default: false) { completion(.success(out.string("result").isEmpty ? "已登录" : out.string("result"))) }
                    else { completion(.failure(PluginError.call(out.string("error").isEmpty ? "未登录" : out.string("error")))) }
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    // MARK: - 数据映射

    private func mapBooks(_ value: Any?, sourceId: String) -> [Book] {
        guard let list = value as? [[String: Any]] else { return [] }
        let source = sources.first { $0.id == sourceId }
        let sourceName = source?.name ?? ""
        let group = source?.group ?? "听书"
        let base = source?.url ?? ""
        var out: [Book] = []
        for d in list {
            let bookUrl = d.string("bookUrl").trimmed
            if bookUrl.isEmpty { continue }
            let title = d.string("title").trimmed
            let book = Book(sourceId: sourceId,
                            sourceName: sourceName,
                            bookUrl: bookUrl,
                            title: title.isEmpty ? bookUrl : title,
                            author: d.string("author").trimmed,
                            artist: d.string("artist").trimmed,
                            coverUrl: absolute(d.string("coverUrl").trimmed, base: base),
                            intro: d.string("intro").trimmed,
                            status: d.string("status").trimmed,
                            group: group)
            out.append(book)
        }
        return out
    }

    private func absolute(_ url: String, base: String) -> String {
        let u = url.trimmed
        if u.isEmpty { return "" }
        let lower = u.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return u }
        if u.hasPrefix("//") { return "https:" + u }
        guard let b = URL(string: base), let scheme = b.scheme, let host = b.host else { return u }
        let root = scheme + "://" + host
        if u.hasPrefix("/") { return root + u }
        if let resolved = URL(string: u, relativeTo: b)?.absoluteString { return resolved }
        return root + "/" + u
    }

    // MARK: - 解析插件包

    static func md5Hex(_ s: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(s.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func prepare(entries: [String: Data]) throws -> PreparedPlugin {
        func normalized(_ path: String) -> String {
            var p = path.replacingOccurrences(of: "\\", with: "/")
            while p.hasPrefix("./") { p = String(p.dropFirst(2)) }
            while p.hasPrefix("/") { p = String(p.dropFirst()) }
            return p
        }
        var files: [String: Data] = [:]
        for (k, v) in entries {
            let n = normalized(k)
            if n.isEmpty { continue }
            files[n] = v
        }
        guard !files.isEmpty else { throw PluginError.runtime("插件包里没有任何文件") }

        let manifestPaths = files.keys
            .filter { ($0 as NSString).lastPathComponent.lowercased() == "manifest.json" }
            .sorted { $0.split(separator: "/").count < $1.split(separator: "/").count }
        var manifest: PluginManifest?
        var prefix = ""
        if let mp = manifestPaths.first {
            if let data = files[mp] {
                manifest = try? JSONDecoder().decode(PluginManifest.self, from: data)
            }
            let dir = (mp as NSString).deletingLastPathComponent
            prefix = dir.isEmpty ? "" : dir + "/"
        } else {
            let tops = Set(files.keys.compactMap { $0.split(separator: "/").first.map(String.init) })
            if tops.count == 1, let only = tops.first, !only.lowercased().hasSuffix(".js"), !only.lowercased().hasSuffix(".json") {
                prefix = only + "/"
            }
        }

        let candidateScripts: [String]
        if let declared = manifest?.scripts, !declared.isEmpty {
            candidateScripts = declared
        } else {
            candidateScripts = files.keys
                .filter { path in
                    guard path.hasPrefix(prefix) else { return false }
                    let rel = String(path.dropFirst(prefix.count))
                    return rel.lowercased().hasSuffix(".js") && !rel.contains("/")
                }
                .sorted()
                .map { String($0.dropFirst(prefix.count)) }
        }
        var scripts: [String] = []
        for s in candidateScripts {
            var name = s.trimmed
            if name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)) }
            while name.hasPrefix("./") { name = String(name.dropFirst(2)) }
            if !name.isEmpty && !scripts.contains(name) { scripts.append(name) }
        }
        guard !scripts.isEmpty else { throw PluginError.runtime("插件包里没有找到脚本文件") }

        var folderName = ""
        if let first = files.keys.first {
            folderName = first.split(separator: "/").first.map(String.init) ?? ""
        }
        let prefixName = prefix.isEmpty ? "" : String(prefix.dropLast())
        let name = manifest?.name?.trimmed.nilIfEmpty ?? prefixName.nilIfEmpty ?? folderName.nilIfEmpty ?? "未命名插件"
        let id = "pl-" + String(md5Hex(name).prefix(12))
        let dirName = "plugin-" + String(md5Hex(name).prefix(12))

        var out: [String: Data] = [:]
        for (path, data) in files where path.hasPrefix(prefix) {
            let rel = String(path.dropFirst(prefix.count))
            if rel.isEmpty || rel.contains("/") { continue }
            out[rel] = data
        }
        for s in scripts where out[s] == nil {
            throw PluginError.runtime("缺少脚本：\(s)")
        }
        if out["manifest.json"] == nil {
            let m = PluginManifest(name: name,
                                   version: manifest?.version ?? "1.0",
                                   author: manifest?.author ?? "",
                                   description: manifest?.description ?? "",
                                   scripts: scripts)
            if let d = try? JSONEncoder().encode(m) { out["manifest.json"] = d }
        }

        return PreparedPlugin(id: id,
                              dirName: dirName,
                              name: name,
                              version: manifest?.version?.trimmed.nilIfEmpty ?? "1.0",
                              author: manifest?.author?.trimmed ?? "",
                              desc: manifest?.description?.trimmed ?? "",
                              scripts: scripts,
                              files: out)
    }
}