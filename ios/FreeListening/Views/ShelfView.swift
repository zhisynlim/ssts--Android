import SwiftUI

struct ShelfView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var downloads = DownloadManager.shared

    @State private var topTab: Int = 0   // 0 书架, 1 最近播放, 2 书签, 3 已下载
    @State private var selectedCategoryId: String? = nil

    @State private var showCreateCategory = false
    @State private var newCategoryName = ""
    @State private var pendingAssignAfterCreate: Book? = nil
    @State private var renamingCategory: ShelfCategory? = nil
    @State private var renameText = ""
    @State private var deletingCategory: ShelfCategory? = nil
    @State private var categorySheetBook: Book? = nil

    @State private var toastMessage: String?

    private let topTabs = ["书架", "最近播放", "书签", "已下载"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                if topTab == 0 {
                    categoryBar
                        .padding(.bottom, 6)
                }

                contentList
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .toast($toastMessage)
            .alert("新建分类", isPresented: $showCreateCategory) {
                TextField("例如：玄幻、儿童、睡前听", text: $newCategoryName)
                Button("创建") {
                    let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        let cat = library.addShelfCategory(name: name)
                        if let book = pendingAssignAfterCreate {
                            library.setBookCategory(bookId: book.id, categoryId: cat.id)
                            pendingAssignAfterCreate = nil
                            toastMessage = "已将《\(book.title)》移入「\(cat.name)」"
                        } else {
                            selectedCategoryId = cat.id
                        }
                    }
                    newCategoryName = ""
                }
                Button("取消", role: .cancel) {
                    newCategoryName = ""
                    pendingAssignAfterCreate = nil
                }
            }
            .alert("重命名分类", isPresented: Binding(get: { renamingCategory != nil }, set: { if !$0 { renamingCategory = nil } })) {
                TextField("分类名称", text: $renameText)
                Button("保存") {
                    if let cat = renamingCategory {
                        library.renameShelfCategory(id: cat.id, name: renameText)
                    }
                    renamingCategory = nil
                }
                Button("取消", role: .cancel) { renamingCategory = nil }
            } message: {
                Text("修改分类名称不会影响里面的书籍。")
            }
            .confirmationDialog("删除这个分类？",
                                isPresented: Binding(get: { deletingCategory != nil }, set: { if !$0 { deletingCategory = nil } }),
                                titleVisibility: .visible) {
                Button("删除分类（保留书籍在书架上）", role: .destructive) {
                    if let cat = deletingCategory {
                        library.deleteShelfCategory(id: cat.id)
                        if selectedCategoryId == cat.id { selectedCategoryId = nil }
                    }
                    deletingCategory = nil
                }
                Button("取消", role: .cancel) { deletingCategory = nil }
            }
            .sheet(item: $categorySheetBook) { book in
                CategoryPickerSheet(book: book)
                    .environmentObject(library)
                    .environmentObject(settings)
            }
            .onChange(of: library.shelfCategories.count) { _ in
                if let sid = selectedCategoryId, !library.shelfCategories.contains(where: { $0.id == sid }) {
                    selectedCategoryId = nil
                }
            }
        }
    }

    // MARK: - 顶部栏（书架 / 最近播放 / 书签 / 已下载 + 刷新）

    private var headerBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 20) {
                    ForEach(Array(topTabs.enumerated()), id: \.offset) { idx, title in
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { topTab = idx }
                        } label: {
                            Text(title)
                                .font(.system(size: idx == topTab ? 23 : 18, weight: idx == topTab ? .heavy : .regular))
                                .foregroundStyle(idx == topTab ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)

            Spacer(minLength: 8)

            Button {
                refreshCurrent()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func refreshCurrent() {
        toastMessage = topTab == 3 ? "已刷新下载列表" : "已刷新"
    }

    // MARK: - 分类胶囊栏

    private var categoryBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { selectedCategoryId = nil }
                } label: {
                    Text("全部 \(library.shelf.count)")
                        .font(.system(size: 14, weight: selectedCategoryId == nil ? .semibold : .regular))
                        .foregroundStyle(selectedCategoryId == nil ? settings.accentColor : Color.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background {
                            if selectedCategoryId == nil {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(settings.accentColor.opacity(0.15))
                            }
                        }
                }
                .buttonStyle(.plain)

                ForEach(library.shelfCategories) { cat in
                    let selected = selectedCategoryId == cat.id
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { selectedCategoryId = cat.id }
                    } label: {
                        Text("\(cat.name) \(countForCategory(cat.id))")
                            .font(.system(size: 14, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? settings.accentColor : Color.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(settings.accentColor.opacity(0.15))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            renameText = cat.name
                            renamingCategory = cat
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            deletingCategory = cat
                        } label: {
                            Label("删除分类", systemImage: "trash")
                        }
                    }
                }

                Button {
                    pendingAssignAfterCreate = nil
                    showCreateCategory = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .medium))
                        Text("新建分类")
                            .font(.system(size: 14))
                    }
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func countForCategory(_ id: String) -> Int {
        library.shelf.filter { $0.categoryId == id }.count
    }

    private var filteredShelf: [ShelfEntry] {
        guard let sid = selectedCategoryId else { return library.shelf }
        return library.shelf.filter { $0.categoryId == sid }
    }

    // MARK: - 列表内容

    @ViewBuilder
    private var contentList: some View {
        if topTab == 0 {
            shelfList
        } else if topTab == 1 {
            recentList
        } else if topTab == 2 {
            bookmarksList
        } else {
            downloadsList
        }
    }

    private var shelfList: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if filteredShelf.isEmpty {
                    EmptyStateView(icon: "books.vertical",
                                   title: selectedCategoryId == nil ? "书架还空着" : "这个分类还没有书",
                                   message: selectedCategoryId == nil ? "去「发现」或「搜索」找一本喜欢的书吧。\n长按书籍可把它移入自定义分类。" : "长按书架里的书，可把它移进这个分类。")
                    .padding(.top, 20)
                    if selectedCategoryId == nil {
                        HStack(spacing: 12) {
                            GlassCapsuleButton(title: "去发现", systemImage: "safari", filled: true) {
                                NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.discover.rawValue)
                            }
                            GlassCapsuleButton(title: "去搜索", systemImage: "magnifyingglass") {
                                NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.search.rawValue)
                            }
                        }
                    }
                } else {
                    ForEach(filteredShelf) { entry in
                        shelfRow(entry.book)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 175)
        }
        .scrollIndicators(.hidden)
    }

    private func shelfRow(_ book: Book) -> some View {
        ZStack(alignment: .trailing) {
            NavigationLink(value: book) {
                shelfRowContent(book: book,
                                title: book.title,
                                subtitle: performerSource(book),
                                accentText: progressLine(for: book))
                    .padding(.trailing, 44)
            }
            .buttonStyle(.plain)

            CirclePlayButton(accent: settings.accentColor) {
                player.playQuick(book: book)
            }
        }
        .contextMenu {
            Button {
                categorySheetBook = book
            } label: {
                Label("移入分类…", systemImage: "folder")
            }
            Button {
                pendingAssignAfterCreate = book
                newCategoryName = ""
                showCreateCategory = true
            } label: {
                Label("新建分类并移入…", systemImage: "folder.badge.plus")
            }
            Menu {
                Button("未分类（默认）") {
                    library.setBookCategory(bookId: book.id, categoryId: nil)
                }
                ForEach(library.shelfCategories) { cat in
                    Button(cat.name) {
                        library.setBookCategory(bookId: book.id, categoryId: cat.id)
                    }
                }
            } label: {
                Label("快速归类", systemImage: "rectangle.stack")
            }
            Button(role: .destructive) {
                library.removeFromShelf(bookId: book.id)
            } label: {
                Label("移出书架", systemImage: "trash")
            }
        }
    }

    private var recentList: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if library.recentItems.isEmpty {
                    EmptyStateView(icon: "clock", title: "还没有收听记录", message: "开始播放任意一集后，这里会按最近收听时间排列。")
                        .padding(.top, 40)
                } else {
                    ForEach(library.recentItems, id: \.book.id) { item in
                        ZStack(alignment: .trailing) {
                            NavigationLink(value: item.book) {
                                shelfRowContent(book: item.book,
                                                title: item.progress.episodeTitle,
                                                subtitle: item.book.title + " · " + item.book.sourceName,
                                                accentText: progressLine(for: item.book))
                                    .padding(.trailing, 44)
                            }
                            .buttonStyle(.plain)
                            CirclePlayButton(accent: settings.accentColor) {
                                player.playQuick(book: item.book)
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                library.clearProgress(bookId: item.book.id)
                            } label: {
                                Label("清除这本书的播放记录", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 175)
        }
        .scrollIndicators(.hidden)
    }

    private var bookmarksList: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if library.bookmarks.isEmpty {
                    EmptyStateView(icon: "bookmark", title: "还没有书签", message: "在播放器里点击底部书签图标，即可收藏精彩片段。")
                        .padding(.top, 40)
                } else {
                    ForEach(library.bookmarks) { mark in
                        let cachedBook = library.cachedBook(mark.bookId)
                        ZStack(alignment: .trailing) {
                            Button {
                                openBookmark(mark)
                            } label: {
                                shelfRowContent(book: cachedBook,
                                                coverOverride: cachedBook?.coverUrl ?? "",
                                                title: mark.episodeTitle,
                                                subtitle: "\(mark.bookTitle) · \(cachedBook?.sourceName ?? "")",
                                                accentText: "\(TimeFormat.clock(mark.position)) · \(TimeFormat.relativeDate(mark.createdAt))")
                                    .padding(.trailing, 44)
                            }
                            .buttonStyle(.plain)
                            CirclePlayButton(accent: settings.accentColor) {
                                openBookmark(mark)
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                library.removeBookmark(id: mark.id)
                            } label: {
                                Label("删除书签", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 175)
        }
        .scrollIndicators(.hidden)
    }

    private var downloadsList: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if downloads.items.isEmpty && downloads.downloadingKeys.isEmpty {
                    EmptyStateView(icon: "arrow.down.circle",
                                   title: "还没有下载内容",
                                   message: "在播放器「更多」菜单里点「下载本集」，下载后的单集可以在没有网络时播放。")
                        .padding(.top, 40)
                } else {
                    ForEach(downloads.items) { item in
                        ZStack(alignment: .trailing) {
                            Button {
                                playDownloaded(item)
                            } label: {
                                shelfRowContent(book: item.book,
                                                title: item.episode.title,
                                                subtitle: "\(item.book.title) · \(ByteFormat.string(item.sizeBytes))",
                                                accentText: "已下载 · 点击离线收听")
                                    .padding(.trailing, 44)
                            }
                            .buttonStyle(.plain)
                            CirclePlayButton(accent: settings.accentColor) {
                                playDownloaded(item)
                            }
                        }
                        .contextMenu {
                            NavigationLink(value: item.book) {
                                Label("查看书籍详情", systemImage: "info.circle")
                            }
                            Button(role: .destructive) {
                                downloads.delete(item)
                            } label: {
                                Label("删除已下载音频", systemImage: "trash")
                            }
                        }
                    }

                    ForEach(Array(downloads.downloadingKeys).sorted(), id: \.self) { key in
                        VStack(spacing: 6) {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill")
                                    .foregroundStyle(settings.accentColor)
                                Text("正在下载单集（\(Int((downloads.progressMap[key] ?? 0) * 100))%）")
                                    .font(.system(size: 14, weight: .medium))
                                Spacer()
                            }
                            ProgressView(value: downloads.progressMap[key] ?? 0)
                                .tint(settings.accentColor)
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 175)
        }
        .scrollIndicators(.hidden)
    }

    private func playDownloaded(_ item: DownloadedAudio) {
        let sameBook = downloads.items.filter { $0.book.id == item.book.id }.map { $0.episode }
        let list = sameBook.isEmpty ? [item.episode] : sameBook
        let idx = list.firstIndex(where: { $0.url == item.episode.url }) ?? 0
        player.play(book: item.book, episodes: list, index: idx, resume: true)
        NotificationCenter.default.post(name: NSNotification.Name("flOpenPlayer"), object: nil)
    }

    private func openBookmark(_ mark: Bookmark) {
        guard let book = library.cachedBook(mark.bookId) else {
            toastMessage = "找不到书签所属书籍，请先搜索这本书"
            return
        }
        player.jumpToBookmark(book: book, mark: mark)
    }

    // MARK: - 行组件

    private func shelfRowContent(book: Book?, coverOverride: String? = nil, title: String, subtitle: String, accentText: String) -> some View {
        HStack(alignment: .center, spacing: 14) {
            CoverImage(url: coverOverride ?? book?.coverUrl ?? "", cornerRadius: 14, sourceId: book?.sourceId)
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.08), radius: 5, x: 0, y: 3)

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(accentText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(settings.accentColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func performerSource(_ book: Book) -> String {
        let p = book.artist.isEmpty ? book.author : book.artist
        return p.isEmpty ? book.sourceName : "\(p) · \(book.sourceName)"
    }

    private func progressLine(for book: Book) -> String {
        guard let p = library.lastProgress(bookId: book.id) else {
            return "未开始收听 · 点击播放"
        }
        let cached = library.episodes(for: book.id)
        let timeStr = TimeFormat.clock(p.position)
        if cached.isEmpty {
            return "听到 \(timeStr)"
        }
        let idx = (cached.firstIndex(where: { $0.url == p.episodeUrl }) ?? 0) + 1
        return "第 \(idx)/\(cached.count) 集 · \(timeStr)"
    }
}

struct CirclePlayButton: View {
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(accent)
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 1.5)
            }
            .frame(width: 40, height: 40)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

struct CategoryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: SettingsStore
    let book: Book
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("当前分类") {
                    Button {
                        library.setBookCategory(bookId: book.id, categoryId: nil)
                        dismiss()
                    } label: {
                        HStack {
                            Text("未分类").foregroundStyle(.primary)
                            Spacer()
                            if library.categoryIdFor(bookId: book.id) == nil {
                                Image(systemName: "checkmark").foregroundStyle(settings.accentColor)
                            }
                        }
                    }
                    ForEach(library.shelfCategories) { cat in
                        Button {
                            library.setBookCategory(bookId: book.id, categoryId: cat.id)
                            dismiss()
                        } label: {
                            HStack {
                                Text(cat.name).foregroundStyle(.primary)
                                Spacer()
                                if library.categoryIdFor(bookId: book.id) == cat.id {
                                    Image(systemName: "checkmark").foregroundStyle(settings.accentColor)
                                }
                            }
                        }
                    }
                }

                Section("新建分类") {
                    HStack {
                        TextField("分类名称", text: $newName)
                        Button("创建并移入") {
                            let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            let cat = library.addShelfCategory(name: name)
                            library.setBookCategory(bookId: book.id, categoryId: cat.id)
                            dismiss()
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationTitle("选择分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
        }
        return String(format: "%.0f KB", Double(bytes) / 1024)
    }
}
