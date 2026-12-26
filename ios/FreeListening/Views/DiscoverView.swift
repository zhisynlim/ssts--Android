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
    @State private var gridLayout = true

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var selectedSource: SourceDescriptor? {
        plugins.categorySources.first(where: { $0.id == selectedSourceId })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 12)

                if plugins.categorySources.isEmpty {
                    Spacer()
                    emptyState
                    Spacer()
                } else {
                    if loadingMenus && menus.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.8)
                            Text("正在读取分类…")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }

                    if !menus.isEmpty {
                        topMenuTabs
                        categoryChips
                            .padding(.top, 10)
                    }

                    ScrollView {
                        VStack(spacing: 14) {
                            if let errorMessage = errorMessage, !loadingPage {
                                errorBanner(errorMessage)
                            }
                            contentSection
                            if !books.isEmpty { footer }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 175)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .toast($toastMessage)
            .onAppear { syncSourceSelection() }
            .onReceive(plugins.$sources) { _ in syncSourceSelection() }
        }
    }

    // MARK: - 顶部源选择（源名 ∨ + 搜索/列表/刷新）

    private var headerBar: some View {
        HStack(spacing: 16) {
            Menu {
                ForEach(plugins.categorySources) { source in
                    Button {
                        selectSource(source)
                    } label: {
                        HStack {
                            Text(source.name)
                            if source.id == selectedSourceId {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(selectedSource?.name ?? "发现")
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .offset(y: 2)
                }
            }

            Spacer(minLength: 4)

            Button {
                NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.search.rawValue)
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                gridLayout.toggle()
                toastMessage = gridLayout ? "已切换为网格视图" : "已切换为列表视图"
            } label: {
                Image(systemName: gridLayout ? "list.bullet" : "square.grid.2x2")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                if let tab = selectedTab {
                    selectTab(tab)
                } else if !selectedSourceId.isEmpty {
                    selectSourceById(selectedSourceId, force: true)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            EmptyStateView(icon: "safari",
                           title: "还没有可用的分类源",
                           message: "到「插件」页启用带「发现」能力的听书源后，\n这里会展示各站点的分类书单。")
            GlassCapsuleButton(title: "去插件页开启听书源", systemImage: "puzzlepiece.extension", filled: true) {
                NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.plugins.rawValue)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
    }

    // MARK: - 第一行：推荐 / 我的 文字 Tab（带橙色下划线）

    private var topMenuTabs: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 30) {
                ForEach(Array(menus.enumerated()), id: \.element.id) { idx, menu in
                    let selected = idx == selectedMenuIndex
                    Button {
                        switchMenu(to: idx)
                    } label: {
                        VStack(spacing: 7) {
                            Text(menu.title)
                                .font(.system(size: 16, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? settings.accentColor : Color.primary.opacity(0.65))
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(selected ? settings.accentColor : Color.clear)
                                .frame(width: 24, height: 3.5)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - 第二行：分类胶囊（有声小说 / 广播剧 / 评书 …）

    private var categoryChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    if let tabs = currentTabs {
                        ForEach(tabs) { tab in
                            let selected = tab.id == selectedTab?.id
                            Button {
                                selectTab(tab)
                            } label: {
                                Text(tab.title)
                                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? settings.accentColor : Color.primary.opacity(0.78))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(selected ? settings.accentColor.opacity(0.14) : Color(uiColor: .systemBackground))
                                    }
                                    .overlay {
                                        if !selected {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(Color.primary.opacity(0.18), lineWidth: 1)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .id(tab.id)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedTab?.id) { newId in
                guard let id = newId else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    private var currentTabs: [SourceTab]? {
        guard selectedMenuIndex >= 0, selectedMenuIndex < menus.count else { return nil }
        return menus[selectedMenuIndex].tabs
    }

    // MARK: - 书籍网格 / 列表

    @ViewBuilder
    private var contentSection: some View {
        if loadingPage && books.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在加载书单…")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 50)
        } else if books.isEmpty {
            if errorMessage == nil {
                EmptyStateView(icon: "tray", title: "这个分类暂时没有书", message: "换一个分类胶囊或顶部的听书源试试")
                    .padding(.top, 20)
            }
        } else if gridLayout {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                ForEach(Array(books.enumerated()), id: \.element.id) { idx, book in
                    NavigationLink(value: book) {
                        DiscoverBookCell(book: book)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { bookContextMenu(book) }
                    .onAppear {
                        if idx >= books.count - 3 { loadMoreIfNeeded() }
                    }
                }
            }
        } else {
            LazyVStack(spacing: 14) {
                ForEach(Array(books.enumerated()), id: \.element.id) { idx, book in
                    NavigationLink(value: book) {
                        HStack(spacing: 14) {
                            CoverImage(url: book.coverUrl, cornerRadius: 10, sourceId: book.sourceId)
                                .aspectRatio(0.75, contentMode: .fit)
                                .frame(width: 74, height: 98)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(book.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text(book.artist.isEmpty ? (book.author.isEmpty ? book.sourceName : book.author) : book.artist)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { bookContextMenu(book) }
                    .onAppear {
                        if idx >= books.count - 3 { loadMoreIfNeeded() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func bookContextMenu(_ book: Book) -> some View {
        Button {
            library.toggleShelf(book)
            toastMessage = library.isOnShelf(book) ? "已加入书架" : "已移出书架"
        } label: {
            Label(library.isOnShelf(book) ? "移出书架" : "加入书架", systemImage: "books.vertical")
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
                if let tab = selectedTab { selectTab(tab) }
                else if !selectedSourceId.isEmpty { selectSourceById(selectedSourceId, force: true) }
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
        guard index >= 0, index < menus.count, index != selectedMenuIndex else { return }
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
        VStack(alignment: .leading, spacing: 7) {
            CoverImage(url: book.coverUrl, cornerRadius: 12, sourceId: book.sourceId)
                .aspectRatio(0.75, contentMode: .fit)
                .shadow(color: .black.opacity(0.10), radius: 5, x: 0, y: 3)
            Text(book.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
            Text(book.artist.isEmpty ? (book.author.isEmpty ? book.sourceName : book.author) : book.artist)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
