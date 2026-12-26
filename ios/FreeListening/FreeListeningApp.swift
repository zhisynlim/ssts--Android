import SwiftUI
import Combine

@main
struct SuixinTingshuApp: App {
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var plugins = PluginManager.shared
    @StateObject private var player = PlayerController.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(library)
                .environmentObject(plugins)
                .environmentObject(player)
                .preferredColorScheme(settings.appearance.colorScheme)
                .tint(settings.accentColor)
                .onChange(of: scenePhase) { phase in
                    if phase != .active {
                        library.flush()
                    }
                }
        }
    }
}

extension Notification.Name {
    /// 跨页面切换底部 Tab，object 传 FLTab.rawValue
    static let flSwitchTab = Notification.Name("flSwitchTab")
}

enum FLTab: String, CaseIterable, Identifiable {
    case shelf
    case discover
    case search
    case plugins
    case me

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: return "书架"
        case .discover: return "发现"
        case .search: return "搜索"
        case .plugins: return "插件"
        case .me: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .shelf: return "books.vertical"
        case .discover: return "safari"
        case .search: return "magnifyingglass"
        case .plugins: return "puzzlepiece.extension"
        case .me: return "person.crop.circle"
        }
    }

    var selectedIcon: String {
        switch self {
        case .shelf: return "books.vertical.fill"
        case .discover: return "safari.fill"
        case .search: return "magnifyingglass"
        case .plugins: return "puzzlepiece.extension.fill"
        case .me: return "person.crop.circle.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var player: PlayerController
    @State private var tab: FLTab = .shelf
    @State private var showPlayer = false

    var body: some View {
        ZStack(alignment: .bottom) {
            AppBackground(accent: settings.accentColor)

            Group {
                switch tab {
                case .shelf: ShelfView()
                case .discover: DiscoverView()
                case .search: SearchView()
                case .plugins: PluginsView()
                case .me: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                if player.book != nil && !showPlayer {
                    MiniPlayerBar(onTap: { showPlayer = true })
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FloatingTabBar(selection: $tab)
                    .padding(.horizontal, 16)
            }
            .padding(.bottom, 4)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.book?.id)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView()
                .environmentObject(settings)
                .environmentObject(player)
                .environmentObject(LibraryStore.shared)
                .environmentObject(PluginManager.shared)
        }
        .onReceive(NotificationCenter.default.publisher(for: .flSwitchTab)) { note in
            if let raw = note.object as? String, let target = FLTab(rawValue: raw) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    tab = target
                }
            }
        }
    }
}

// MARK: - 底部悬浮玻璃标签栏

struct FloatingTabBar: View {
    @Binding var selection: FLTab
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        CompatGlassGroup(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(FLTab.allCases) { item in
                    tabButton(item)
                }
            }
            .padding(5)
            .compatGlass(in: Capsule())
        }
    }

    @ViewBuilder
    private func tabButton(_ item: FLTab) -> some View {
        let selected = selection == item
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                selection = item
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: selected ? item.selectedIcon : item.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(height: 20)
                Text(item.title)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(selected ? settings.accentColor : Color.primary.opacity(0.68))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background {
                if selected {
                    Capsule().fill(Color.primary.opacity(0.075))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }
}

// MARK: - 迷你播放条

struct MiniPlayerBar: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: SettingsStore
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 10)
                        .frame(width: 42, height: 42)
                        .shadow(color: .black.opacity(0.15), radius: 4, x: 0, y: 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentEpisode?.title ?? player.book?.title ?? "")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(player.book?.title ?? "")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                player.toggle()
            } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(settings.accentColor)
                    }
                }
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .compatGlass(in: Capsule())
        .shadow(color: .black.opacity(0.10), radius: 16, x: 0, y: 6)
    }
}