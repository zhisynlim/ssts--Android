import Foundation

struct PluginManifest: Codable {
    var name: String?
    var version: String?
    var author: String?
    var description: String?
    var scripts: [String]?
}

struct InstalledPlugin: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var version: String
    var author: String
    var desc: String
    var origin: String
    var enabled: Bool
    var installedAt: Date
    var dirName: String
    var scripts: [String]

    var idString: String { id }
}

struct SourceDescriptor: Codable, Identifiable, Hashable {
    var id: String
    var pluginId: String
    var pluginName: String
    var name: String
    var url: String
    var desc: String
    var group: String
    var enabledByDefault: Bool
    var hasSearch: Bool
    var hasCategory: Bool
    var hasAudio: Bool
    var hasLogin: Bool
    var configJson: String
    var loginUrl: String = ""
    var loginDesktop: Bool = false
}

struct PluginLogEntry: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let plugin: String
    let message: String
}