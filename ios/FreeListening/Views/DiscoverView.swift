import SwiftUI
import Combine

struct DiscoverView: View {
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var library: LibraryStore

    @State private var selectedSourceId: String = ""
    @State private var menus: [CategoryMenu] = []
    @State private var selectedMenuIndex: Int = 0
    @State private var selectedTab: SourceTab?
    @State private var books: [Book] = []
    @State private var nextUrl: String?
    @State private var loadingMenus = false
    @State private var loadingPage = false
    @State private var loadingMore = false
    @State private var errorMessage: String?
    @State private var toastMessage: String?
    @State private var token = UUID()

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header

                    if plugins.categorySources.isEmpty {
                        emptyState
                    } else {
                        sourceStrip
                        if loadingMenus && menus.isEmpty {
                            loadingRow("正在读取分类…")
                        }
                        if !menus.isEmpty {
                            menuSection
                        }
                        if let errorMessage = errorMessage, !loadingPage {
                            errorBanner(errorMessage)
                        }
                        contentSection
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 170)
            }
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .toast($toastMessage)
            .onAppear { syncSourceSelection() }
            .onReceive(plugins.$sources) { _ in syncSourceSelection() }
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("发现")
                .font(.system(size: 34, weight: .heavy))
            Text("从 \(plugins.categorySources.count) 个分类源里找书")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            EmptyStateView(icon: "safari",
                           title: "还没有可用的分类源",
                           message: "启用带「分类」能力的听书源后，\n这里会展示各站点的分类书单。")
            GlassCapsuleButton(title: "去插件页看看", systemImage: "puzzlepiece.extension", filled: true) {
                NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.plugins.rawValue)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - 源与分类选择

    private var sourceStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(plugins.categorySources) { source in
                    let selected = source.id == selectedSourceId
                    Button {
                        selectSource(source)
                    } label: {
                        Text(source.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background {
                                if selected {
                                    Capsule().fill(settings.accentColor)
                                } else {
                                    Capsule().fill(Color.primary.opacity(0.06))
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var menuSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if menus.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(menus.enumerated()), id: \.element.id) { idx, menu in
                            let selected = idx == selectedMenuIndex
                            Button {
                                switchMenu(to: idx)
                            } label: {
                                Text(menu.title)
                                    .font(.system(size: 13, weight: selected ? .bold : .medium))
                                    .foregroundStyle(selected ? settings.accentColor : Color.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(selected ? settings.accentColor.opacity(0.14) : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            if let tabs = currentTabs, !tabs.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(tabs) { tab in
                            let selected = tab.id == selectedTab?.id
                            Button {
                                selectTab(tab)
                            } label: {
                                Text(tab.title)
                                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? settings.accentColor : Color.primary.opacity(0.8))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background {
                                        Capsule()
                                            .fill(Color.primary.opacity(selected ? 0 : 0.05))
                                    }
                                    .overlay {
                                        if selected {
                                            Capsule().stroke(settings.accentColor.opacity(0.6), lineWidth: 1)
                                        }
                                    }
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var currentTabs: [SourceTab]? {
        guard selectedMenuIndex >= 0, selectedMenuIndex < menus.count else { return nil }
        return menus[selectedMenuIndex].tabs
    }

    // MARK: - 书籍网格

    @ViewBuilder
    private var contentSection: some View {
        if loadingPage && books.isEmpty {
            loadingRow("正在加载书籍…")
        } else if books.isEmpty {
            if errorMessage == nil && !loadingMenus {
                EmptyStateView(icon: "tray", title: "这个分类暂时没有书", message: "换一个分类或听书源试试")
            }
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                ForEach(Array(books.enumerated()), id: \.element.id) { idx, book in
                    NavigationLink(value: book) {
                        DiscoverBookCell(book: book)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if idx >= books.count - 3 {
                            loadMoreIfNeeded()
                        }
                    }
                }
            }
            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if loadingMore {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.8)
                Text("正在加载更多…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        } else if nextUrl != nil {
            Button {
                loadMoreIfNeeded(force: true)
            } label: {
                Text("加载更多")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(settings.accentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
        } else {
            Text("— 没有更多了 —")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
    }

    private func loadingRow(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("重试") {
                if let tab = selectedTab {
                    selectTab(tab)
                } else if let id = plugins.categorySources.first(where: { $0.id == selectedSourceId })?.id {
                    selectSourceById(id, force: true)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(settings.accentColor)
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 逻辑

    private func syncSourceSelection() {
        let list = plugins.categorySources
        if list.contains(where: { $0.id == selectedSourceId }) { return }
        if let first = list.first {
            selectSource(first)
        } else {
            token = UUID()
            selectedSourceId = ""
            menus = []
            books = []
            nextUrl = nil
            errorMessage = nil
            loadingMenus = false
            loadingPage = false
        }
    }

    private func selectSource(_ source: SourceDescriptor) {
        selectSourceById(source.id, force: true)
    }

    private func selectSourceById(_ id: String, force: Bool) {
        if !force && id == selectedSourceId && !menus.isEmpty { return }
        selectedSourceId = id
        menus = []
        selectedMenuIndex = 0
        selectedTab = nil
        books = []
        nextUrl = nil
        errorMessage = nil
        let newToken = UUID()
        token = newToken
        loadingMenus = true
        loadingPage = false
        loadingMore = false

        plugins.categoryMenus(sourceId: id) { result in
            guard self.token == newToken else { return }
            self.loadingMenus = false
            switch result {
            case .failure(let error):
                self.errorMessage = error.localizedDescription
            case .success(let menus):
                self.menus = menus
                self.selectedMenuIndex = 0
                if let firstTab = menus.first?.tabs.first {
                    self.selectTab(firstTab)
                } else {
                    self.errorMessage = "这个源没有可用的分类"
                }
            }
        }
    }

    private func switchMenu(to index: Int) {
        guard index >= 0, index < menus.count else { return }
        selectedMenuIndex = index
        if let firstTab = menus[index].tabs.first {
            selectTab(firstTab)
        }
    }

    private func selectTab(_ tab: SourceTab) {
        selectedTab = tab
        books = []
        nextUrl = nil
        errorMessage = nil
        loadingPage = true
        loadingMore = false
        let newToken = UUID()
        token = newToken
        let sourceId = selectedSourceId

        plugins.categoryPage(sourceId: sourceId, url: tab.url) { result in
            guard self.token == newToken else { return }
            self.loadingPage = false
            switch result {
            case .failure(let error):
                self.errorMessage = error.localizedDescription
            case .success(let page):
                self.books = page.books
                self.nextUrl = page.nextUrl
            }
        }
    }

    private func loadMoreIfNeeded(force: Bool = false) {
        guard let next = nextUrl, !loadingMore, !loadingPage else { return }
        let currentToken = token
        loadingMore = true
        let sourceId = selectedSourceId
        plugins.categoryPage(sourceId: sourceId, url: next) { result in
            guard self.token == currentToken else { return }
            self.loadingMore = false
            switch result {
            case .failure(let error):
                self.toastMessage = "加载更多失败：\(error.localizedDescription)"
            case .success(let page):
                let existing = Set(self.books.map { $0.id })
                let fresh = page.books.filter { !existing.contains($0.id) }
                if fresh.isEmpty && page.nextUrl == next {
                    self.nextUrl = nil
                    self.toastMessage = "没有更多内容了"
                } else {
                    self.books.append(contentsOf: fresh)
                    self.nextUrl = page.nextUrl
                }
            }
        }
    }
}

struct DiscoverBookCell: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: book.coverUrl, cornerRadius: 14)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)
            Text(book.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(book.author.isEmpty ? book.sourceName : book.author)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}