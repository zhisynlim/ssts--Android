import Foundation
import Combine

enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("FreeListening", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var pluginsDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("Plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published var shelf: [ShelfEntry] = []
    @Published var progress: [String: EpisodeProgress] = [:]
    @Published var bookmarks: [Bookmark] = []
    @Published var bookSettings: [String: BookPlaybackSettings] = [:]
    @Published var books: [String: Book] = [:]
    @Published var episodeCache: [String: [Episode]] = [:]
    @Published var shelfCategories: [ShelfCategory] = []

    private struct Snapshot: Codable {
        var shelf: [ShelfEntry]?
        var progress: [String: EpisodeProgress]?
        var bookmarks: [Bookmark]?
        var bookSettings: [String: BookPlaybackSettings]?
        var books: [String: Book]?
        var episodeCache: [String: [Episode]]?
        var shelfCategories: [ShelfCategory]?
    }

    private var fileURL: URL {
        AppPaths.supportDirectory.appendingPathComponent("library.json")
    }
    private var saveWorkItem: DispatchWorkItem?
    private var loaded = false

    private init() {
        load()
    }

    // MARK: - 持久化

    private func load() {
        defer { loaded = true }
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        guard let snap = try? decoder.decode(Snapshot.self, from: data) else { return }
        shelf = snap.shelf ?? []
        progress = snap.progress ?? [:]
        bookmarks = snap.bookmarks ?? []
        bookSettings = snap.bookSettings ?? [:]
        books = snap.books ?? [:]
        episodeCache = snap.episodeCache ?? [:]
        shelfCategories = snap.shelfCategories ?? []
        for entry in shelf {
            books[entry.book.id] = entry.book
        }
    }

    private func saveNow() {
        let snap = Snapshot(shelf: shelf,
                            progress: progress,
                            bookmarks: bookmarks,
                            bookSettings: bookSettings,
                            books: books,
                            episodeCache: episodeCache,
                            shelfCategories: shelfCategories)
        guard let data = try? JSONEncoder().encode(snap) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// 播放进度等高频更新会合并写盘，避免每一秒都写文件。
    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveNow()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    func flush() {
        saveWorkItem?.cancel()
        saveNow()
    }

    // MARK: - 书籍缓存

    func remember(_ book: Book) {
        books[book.id] = book
        scheduleSave()
    }

    /// 详情页拿到更完整的书籍信息后，同步更新书架与缓存。
    func refreshBook(_ book: Book) {
        books[book.id] = book
        if let idx = shelf.firstIndex(where: { $0.book.id == book.id }) {
            shelf[idx].book = book
        }
        scheduleSave()
    }

    func cachedBook(_ id: String) -> Book? {
        if let b = books[id] { return b }
        if let e = shelf.first(where: { $0.book.id == id }) { return e.book }
        return nil
    }

    func cacheEpisodes(bookId: String, episodes: [Episode]) {
        episodeCache[bookId] = episodes
        scheduleSave()
    }

    func episodes(for bookId: String) -> [Episode] {
        episodeCache[bookId] ?? []
    }

    // MARK: - 书架

    func isOnShelf(_ book: Book) -> Bool {
        shelf.contains { $0.book.id == book.id }
    }

    func addToShelf(_ book: Book) {
        guard !isOnShelf(book) else { return }
        books[book.id] = book
        shelf.insert(ShelfEntry(book: book, addedAt: Date()), at: 0)
        saveNow()
    }

    func removeFromShelf(bookId: String) {
        shelf.removeAll { $0.book.id == bookId }
        saveNow()
    }

    func toggleShelf(_ book: Book) {
        if isOnShelf(book) {
            removeFromShelf(bookId: book.id)
        } else {
            addToShelf(book)
        }
    }

    // MARK: - 书架分类

    @discardableResult
    func addShelfCategory(name: String) -> ShelfCategory {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = trimmed.isEmpty ? "新建分类" : trimmed
        if let existing = shelfCategories.first(where: { $0.name == clean }) { return existing }
        let category = ShelfCategory(name: clean)
        shelfCategories.append(category)
        saveNow()
        return category
    }

    func renameShelfCategory(id: String, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = shelfCategories.firstIndex(where: { $0.id == id }) else { return }
        shelfCategories[idx].name = clean
        saveNow()
    }

    func deleteShelfCategory(id: String) {
        shelfCategories.removeAll { $0.id == id }
        for idx in shelf.indices where shelf[idx].categoryId == id {
            shelf[idx].categoryId = nil
        }
        saveNow()
    }

    func setBookCategory(bookId: String, categoryId: String?) {
        let valid = categoryId != nil && shelfCategories.contains { $0.id == categoryId } ? categoryId : nil
        for idx in shelf.indices where shelf[idx].book.id == bookId {
            shelf[idx].categoryId = valid
        }
        saveNow()
    }

    func categoryIdFor(bookId: String) -> String? {
        shelf.first { $0.book.id == bookId }?.categoryId
    }

    // MARK: - 播放进度

    func updateProgress(bookId: String,
                        episodeUrl: String,
                        episodeTitle: String,
                        position: Double,
                        duration: Double) {
        guard position > 0 || duration > 0 else { return }
        let item = EpisodeProgress(bookId: bookId,
                                   episodeUrl: episodeUrl,
                                   episodeTitle: episodeTitle,
                                   position: max(0, position),
                                   duration: max(0, duration),
                                   updatedAt: Date())
        progress[item.key] = item
        scheduleSave()
    }

    func progress(bookId: String, episodeUrl: String) -> EpisodeProgress? {
        progress[bookId + "|" + episodeUrl]
    }

    /// 某本书最近一次听到的位置。
    func lastProgress(bookId: String) -> EpisodeProgress? {
        progress.values
            .filter { $0.bookId == bookId }
            .sorted { $0.updatedAt > $1.updatedAt }
            .first
    }

    /// 最近播放的书（按最近收听时间倒序）。
    var recentItems: [(book: Book, progress: EpisodeProgress)] {
        var seen = Set<String>()
        var result: [(book: Book, progress: EpisodeProgress)] = []
        let sorted = progress.values.sorted { $0.updatedAt > $1.updatedAt }
        for p in sorted {
            if seen.contains(p.bookId) { continue }
            seen.insert(p.bookId)
            if let book = cachedBook(p.bookId) {
                result.append((book, p))
            }
        }
        return result
    }

    /// 清空某本书的播放记录（不删除书架）。
    func clearProgress(bookId: String) {
        progress = progress.filter { $0.value.bookId != bookId }
        saveNow()
    }

    func clearAllProgress() {
        progress.removeAll()
        saveNow()
    }

    // MARK: - 书签

    func addBookmark(book: Book, episode: Episode, position: Double, note: String) -> Bookmark {
        let mark = Bookmark(bookId: book.id,
                            bookTitle: book.title,
                            episodeTitle: episode.title,
                            episodeUrl: episode.url,
                            position: position,
                            note: note,
                            createdAt: Date())
        bookmarks.insert(mark, at: 0)
        saveNow()
        return mark
    }

    func removeBookmark(id: String) {
        bookmarks.removeAll { $0.id == id }
        saveNow()
    }

    func bookmarks(bookId: String) -> [Bookmark] {
        bookmarks.filter { $0.bookId == bookId }
    }

    // MARK: - 单书播放设置

    func settings(for bookId: String) -> BookPlaybackSettings {
        if let stored = bookSettings[bookId] { return stored }
        var fresh = BookPlaybackSettings()
        fresh.speed = SettingsStore.shared.defaultSpeed
        return fresh
    }

    func updateSettings(bookId: String, _ transform: (inout BookPlaybackSettings) -> Void) {
        var s = settings(for: bookId)
        transform(&s)
        bookSettings[bookId] = s
        scheduleSave()
    }
}