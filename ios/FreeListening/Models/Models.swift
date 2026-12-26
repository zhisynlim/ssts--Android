import Foundation

// MARK: - 书籍

struct Book: Codable, Hashable, Identifiable {
    var sourceId: String
    var sourceName: String
    var bookUrl: String
    var title: String
    var author: String = ""
    var artist: String = ""
    var coverUrl: String = ""
    var intro: String = ""
    var status: String = ""
    var group: String = "听书"

    var id: String { sourceId + "|" + bookUrl }

    init(sourceId: String,
         sourceName: String,
         bookUrl: String,
         title: String,
         author: String = "",
         artist: String = "",
         coverUrl: String = "",
         intro: String = "",
         status: String = "",
         group: String = "听书") {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.bookUrl = bookUrl
        self.title = title
        self.author = author
        self.artist = artist
        self.coverUrl = coverUrl
        self.intro = intro
        self.status = status
        self.group = group
    }
}

// MARK: - 章节

struct Episode: Codable, Hashable, Identifiable {
    var title: String
    var url: String
    var isFree: Bool = true
    var live: Bool = false
    var broadcastDate: String? = nil
    var startTime: Double? = nil

    var id: String { url }

    init(title: String,
         url: String,
         isFree: Bool = true,
         live: Bool = false,
         broadcastDate: String? = nil,
         startTime: Double? = nil) {
        self.title = title
        self.url = url
        self.isFree = isFree
        self.live = live
        self.broadcastDate = broadcastDate
        self.startTime = startTime
    }
}

// MARK: - 书架 / 进度 / 书签

struct ShelfEntry: Codable, Hashable, Identifiable {
    var book: Book
    var addedAt: Date
    var categoryId: String? = nil
    var id: String { book.id }
}

struct ShelfCategory: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
}

struct EpisodeProgress: Codable, Hashable {
    var bookId: String
    var episodeUrl: String
    var episodeTitle: String
    var position: Double
    var duration: Double
    var updatedAt: Date

    var key: String { bookId + "|" + episodeUrl }
    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }
}

struct Bookmark: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var bookId: String
    var bookTitle: String
    var episodeTitle: String
    var episodeUrl: String
    var position: Double
    var note: String = ""
    var createdAt: Date = Date()
}

// MARK: - 播放设置

enum PlayMode: String, Codable, CaseIterable, Identifiable {
    case sequential
    case repeatAll
    case repeatOne
    case shuffle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sequential: return "顺序播放"
        case .repeatAll: return "列表循环"
        case .repeatOne: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    var icon: String {
        switch self {
        case .sequential: return "arrow.right"
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

struct BookPlaybackSettings: Codable, Hashable {
    var speed: Double = 1.0
    var volume: Double = 1.0
    var skipIntroEnabled: Bool = false
    var skipOutroEnabled: Bool = false
    var introSeconds: Double = 0
    var outroSeconds: Double = 0
    var playMode: PlayMode = .sequential

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1.0
        skipIntroEnabled = try c.decodeIfPresent(Bool.self, forKey: .skipIntroEnabled) ?? false
        skipOutroEnabled = try c.decodeIfPresent(Bool.self, forKey: .skipOutroEnabled) ?? false
        introSeconds = try c.decodeIfPresent(Double.self, forKey: .introSeconds) ?? 0
        outroSeconds = try c.decodeIfPresent(Double.self, forKey: .outroSeconds) ?? 0
        playMode = try c.decodeIfPresent(PlayMode.self, forKey: .playMode) ?? .sequential
    }
}

// MARK: - 分类与发现

struct SourceTab: Codable, Hashable, Identifiable {
    var title: String
    var url: String
    var id: String { url }
}

struct CategoryMenu: Codable, Hashable, Identifiable {
    var title: String
    var tabs: [SourceTab]
    var id: String { title }
}

struct CategoryPageResult {
    var books: [Book]
    var currentPage: Int
    var totalPage: Int
    var nextUrl: String?
}

struct BookDetailResult {
    var title: String?
    var intro: String?
    var author: String?
    var artist: String?
    var coverUrl: String?
    var status: String?
    var episodes: [Episode]
}

struct AudioResolve {
    var url: String
    var headers: [String: String]
}

// MARK: - 小工具

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String {
        guard let value = self[key] else { return "" }
        if value is NSNull { return "" }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    func bool(_ key: String, default def: Bool) -> Bool {
        guard let value = self[key] else { return def }
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String { return s == "true" || s == "1" }
        return def
    }

    func double(_ key: String) -> Double? {
        guard let value = self[key] else { return nil }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    func int(_ key: String, default def: Int = 0) -> Int {
        guard let value = self[key] else { return def }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) ?? def }
        return def
    }

    func dict(_ key: String) -> [String: Any]? {
        return self[key] as? [String: Any]
    }

    func array(_ key: String) -> [Any]? {
        return self[key] as? [Any]
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var nilIfEmpty: String? {
        let t = trimmed
        return t.isEmpty ? nil : t
    }
}