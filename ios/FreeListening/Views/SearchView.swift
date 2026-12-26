import SwiftUI

struct SearchSection: Identifiable {
    let source: SourceDescriptor
    var books: [Book]
    var nextPage: Int?
    var error: String?
    var id: String { source.id }
}

struct SearchView: View {
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: SettingsStore

    @State private var queryText: String = ""
    @State private var submittedKeyword: String = ""
    @State private var sections: [SearchSection] = []
    @State private var selectedSourceId: String? = nil
    @State private var searching = false
    @State private var searched = false
    @State private var finishedCount = 0
    @State private var pendingCount = 0
    @State private var loadingMoreIds: Set<String> = []
    @State private var toastMessage: String?
    @State private var searchToken = UUID()
    @FocusState private var searchFocused: Bool

    private let suggestions = ["三体", "凡人修仙传", "诡秘之主", "盗墓笔记", "明朝那些事儿", "雪中悍刀行", "大奉打更人", "庆余年"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    searchBar

                    if searched {
                        resultsArea
                    } else {
                        suggestionArea
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 170)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .toast($toastMessage)
        }
    }

    // MARK: - 头部与搜索框

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("搜索")
                .font(.system(size: 34, weight: .heavy))
            Text("同时搜索 \(plugins.searchableSources.count) 个听书源")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("书名、作者或主播", text: $queryText)
                    .font(.system(size: 15))
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { startSearch() }
                if !queryText.isEmpty {
                    Button {
                        queryText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .frame(maxWidth: .infinity)
            .compatGlass(in: RoundedRectangle(cornerRadius: 23, style: .continuous), interactive: true)

            GlassCapsuleButton(title: "搜索", tint: settings.accentColor, filled: true, height: 46) {
                startSearch()
            }
        }
    }

    // MARK: - 未搜索时的引导

    private var suggestionArea: some View {
        VStack(alignment: .leading, spacing: 14) {
            if plugins.searchableSources.isEmpty {
                VStack(spacing: 14) {
                    EmptyStateView(icon: "magnifyingglass",
                                   title: "还没有可搜索的听书源",
                                   message: "在插件页安装或启用听书源后，\n就可以一次搜索全部书源了。")
                    GlassCapsuleButton(title: "去插件页看看", systemImage: "puzzlepiece.extension", filled: true) {
                        NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.plugins.rawValue)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("试试这些关键词")
                    .font(.system(size: 15, weight: .semibold))
                FlowLayout(spacing: 8, lineSpacing: 10) {
                    ForEach(suggestions, id: \.self) { word in
                        Button {
                            queryText = word
                            startSearch()
                        } label: {
                            Text(word)
                                .font(.system(size: 14))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .compatGlass(in: Capsule(), interactive: true)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 结果区域

    @ViewBuilder
    private var resultsArea: some View {
        if searching && sections.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text(pendingCount > 0 ? "正在搜索 \(finishedCount)/\(pendingCount) 个源…" : "正在搜索…")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 46)
        } else if !sections.isEmpty {
            if searching {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.75)
                    Text("还在搜索其余 \(max(0, pendingCount - finishedCount)) 个源…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            if sections.count > 1 {
                filterStrip
            }
            ForEach(displayedSections) { section in
                sectionView(section)
            }
        } else if !searching {
            VStack(spacing: 10) {
                EmptyStateView(icon: "text.magnifyingglass",
                               title: "没有找到「\(submittedKeyword)」",
                               message: "换个关键词试试，或到插件页启用更多听书源。")
                GlassCapsuleButton(title: "去插件页", systemImage: "puzzlepiece.extension") {
                    NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.plugins.rawValue)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var filterStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filterChip(title: "全部", count: sections.reduce(0) { $0 + $1.books.count }, selected: selectedSourceId == nil) {
                    selectedSourceId = nil
                }
                ForEach(sections) { section in
                    filterChip(title: section.source.name, count: section.books.count, selected: selectedSourceId == section.source.id) {
                        selectedSourceId = section.source.id
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func filterChip(title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(0.75)
            }
            .font(.system(size: 13, weight: selected ? .bold : .medium))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background {
                Capsule().fill(selected ? settings.accentColor : Color.primary.opacity(0.06))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var displayedSections: [SearchSection] {
        if let id = selectedSourceId {
            return sections.filter { $0.source.id == id }
        }
        return sections
    }

    private func sectionView(_ section: SearchSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(settings.accentColor)
                Text(section.source.name)
                    .font(.system(size: 15, weight: .bold))
                Text("\(section.books.count) 条结果")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if section.error != nil {
                    TagChip(text: "部分失败", color: .orange)
                }
                Spacer()
            }
            .padding(.top, 6)

            VStack(spacing: 0) {
                ForEach(Array(section.books.enumerated()), id: \.element.id) { idx, book in
                    HStack(spacing: 12) {
                        NavigationLink(value: book) {
                            HStack(spacing: 12) {
                                CoverImage(url: book.coverUrl, cornerRadius: 10)
                                    .frame(width: 58, height: 58)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(book.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(secondaryText(book))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            library.toggleShelf(book)
                            toastMessage = library.isOnShelf(book) ? "已加入书架" : "已移出书架"
                        } label: {
                            Image(systemName: library.isOnShelf(book) ? "heart.fill" : "heart")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(library.isOnShelf(book) ? settings.accentColor : Color.secondary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 8)
                    .onAppear {
                        // 只有筛选到单个源时才自动翻页，避免同时打爆所有源
                        if displayedSections.count == 1 && idx >= section.books.count - 3 {
                            loadMore(section)
                        }
                    }
                    if idx < section.books.count - 1 {
                        Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .compatGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            if section.nextPage != nil {
                if loadingMoreIds.contains(section.id) {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.75)
                        Text("正在加载更多…").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                } else {
                    Button {
                        loadMore(section)
                    } label: {
                        Text("加载「\(section.source.name)」更多结果")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(settings.accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func secondaryText(_ book: Book) -> String {
        var parts: [String] = []
        if !book.author.isEmpty { parts.append(book.author) }
        if !book.artist.isEmpty { parts.append("演播 " + book.artist) }
        if parts.isEmpty { parts.append(book.sourceName) }
        return parts.joined(separator: " · ")
    }

    // MARK: - 搜索逻辑

    private func startSearch() {
        plugins.invalidatePendingSearches()
        let keyword = queryText.trimmed
        guard !keyword.isEmpty else {
            toastMessage = "先输入书名、作者或主播"
            return
        }
        searchFocused = false
        submittedKeyword = keyword
        searched = true
        selectedSourceId = nil
        sections = []
        let sources = plugins.searchableSources
        guard !sources.isEmpty else {
            searching = false
            pendingCount = 0
            finishedCount = 0
            return
        }
        let newToken = UUID()
        searchToken = newToken
        searching = true
        finishedCount = 0
        pendingCount = sources.count

        let order = sources.map { $0.id }
        for source in sources {
            plugins.search(sourceId: source.id, keyword: keyword, page: 1) { result in
                guard self.searchToken == newToken else { return }
                self.finishedCount += 1
                switch result {
                case .failure(let error):
                    self.sections.append(SearchSection(source: source, books: [], nextPage: nil, error: error.localizedDescription))
                case .success(let res):
                    if !res.books.isEmpty {
                        self.sections.append(SearchSection(source: source, books: res.books, nextPage: res.nextPage, error: nil))
                    }
                }
                self.sections.sort { a, b in
                    let ia = order.firstIndex(of: a.source.id) ?? Int.max
                    let ib = order.firstIndex(of: b.source.id) ?? Int.max
                    return ia < ib
                }
                if self.finishedCount >= self.pendingCount {
                    self.searching = false
                }
            }
        }
    }

    private func loadMore(_ section: SearchSection) {
        guard let page = section.nextPage, !loadingMoreIds.contains(section.id) else { return }
        loadingMoreIds.insert(section.id)
        let keyword = submittedKeyword
        let currentToken = searchToken
        plugins.search(sourceId: section.source.id, keyword: keyword, page: page) { result in
            self.loadingMoreIds.remove(section.id)
            guard self.searchToken == currentToken else { return }
            switch result {
            case .failure(let error):
                self.toastMessage = "加载更多失败：\(error.localizedDescription)"
            case .success(let res):
                guard let idx = self.sections.firstIndex(where: { $0.id == section.id }) else { return }
                let existing = Set(self.sections[idx].books.map { $0.id })
                self.sections[idx].books.append(contentsOf: res.books.filter { !existing.contains($0.id) })
                self.sections[idx].nextPage = res.nextPage
            }
        }
    }
}