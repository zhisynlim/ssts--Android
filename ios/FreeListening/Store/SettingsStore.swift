import Foundation
import SwiftUI
import Combine

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard

    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var accentIndex: Int {
        didSet { defaults.set(accentIndex, forKey: Keys.accentIndex) }
    }
    @Published var mobileUA: String {
        didSet { defaults.set(mobileUA, forKey: Keys.mobileUA) }
    }
    @Published var desktopUA: String {
        didSet { defaults.set(desktopUA, forKey: Keys.desktopUA) }
    }
    @Published var seekBackward: Double {
        didSet { defaults.set(seekBackward, forKey: Keys.seekBackward) }
    }
    @Published var seekForward: Double {
        didSet { defaults.set(seekForward, forKey: Keys.seekForward) }
    }
    @Published var defaultSpeed: Double {
        didSet { defaults.set(defaultSpeed, forKey: Keys.defaultSpeed) }
    }
    @Published var autoPlayNext: Bool {
        didSet { defaults.set(autoPlayNext, forKey: Keys.autoPlayNext) }
    }

    enum Keys {
        static let appearance = "fl.appearance"
        static let accentIndex = "fl.accentIndex"
        static let mobileUA = "fl.mobileUA"
        static let desktopUA = "fl.desktopUA"
        static let seekBackward = "fl.seekBackward"
        static let seekForward = "fl.seekForward"
        static let defaultSpeed = "fl.defaultSpeed"
        static let autoPlayNext = "fl.autoPlayNext"
    }

    static let defaultMobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    static let defaultDesktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    private init() {
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        accentIndex = defaults.object(forKey: Keys.accentIndex) as? Int ?? 0
        mobileUA = defaults.string(forKey: Keys.mobileUA) ?? SettingsStore.defaultMobileUA
        desktopUA = defaults.string(forKey: Keys.desktopUA) ?? SettingsStore.defaultDesktopUA
        seekBackward = defaults.object(forKey: Keys.seekBackward) as? Double ?? 15
        seekForward = defaults.object(forKey: Keys.seekForward) as? Double ?? 30
        defaultSpeed = defaults.object(forKey: Keys.defaultSpeed) as? Double ?? 1.0
        autoPlayNext = defaults.object(forKey: Keys.autoPlayNext) as? Bool ?? true
    }

    var accentColor: Color {
        AppPalette.accents[min(max(accentIndex, 0), AppPalette.accents.count - 1)]
    }
}

enum AppPalette {
    static let accents: [Color] = [
        Color(red: 0.98, green: 0.24, blue: 0.22),
        Color(red: 1.00, green: 0.50, blue: 0.16),
        Color(red: 0.95, green: 0.72, blue: 0.14),
        Color(red: 0.20, green: 0.74, blue: 0.44),
        Color(red: 0.12, green: 0.66, blue: 0.74),
        Color(red: 0.22, green: 0.46, blue: 0.96),
        Color(red: 0.56, green: 0.38, blue: 0.94)
    ]

    static let accentNames = ["赤红", "橙", "金", "绿", "青", "蓝", "紫"]
}