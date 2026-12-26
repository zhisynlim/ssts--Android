import SwiftUI

struct ShelfView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plugins: PluginManager

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header

                    if library.recentItems.isEmpty && library.shelf.isEmpty {
                        emptyState
                    } else {
                        if !library.recentItems.isEmpty {
                            recentSection
                        }
                        if !library.shelf.isEmpty {
                            shelfSection
                        }
                    }

                    if plugins.sources.isEmpty {
                        pluginHint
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
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("书架")
                .font(.system(size: 34, weight: .heavy))
            Text(greetingText)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let greet: String
        switch hour {
        case 5..<11: greet = "早上好"
        case 11..<14: greet = "中午好"
        case 14..<18: greet = "下午好"
        default: greet = "晚上好"
        }
        if library.shelf.isEmpty {
            return "\(greet)，去发现一本想听的书吧"
        }
        return "\(greet)，书架上有 \(library.shelf.count) 本书在等你"
    }

    // MARK: - 继续收听

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "继续收听")
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(library.recentItems.prefix(12), id: \.book.id) { item in
                        NavigationLink(value: item.book) {
                            recentCard(book: item.book, progress: item.progress)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func recentCard(book: Book, progress: EpisodeProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverImage(url: book.coverUrl, cornerRadius: 18)
                .frame(width: 142, height: 142)
                .shadow(color: .black.opacity(0.16), radius: 10, x: 0, y: 5)

            VStack(alignment: .leading, spacing: 3) {
                Text(book.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(progress.episodeTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            ProgressBarView(fraction: progress.fraction, height: 3)
                .frame(width: 142)

            HStack {
                Text(progress.fraction >= 0.995 ? "已听完本集" : "听到 \(TimeFormat.clock(progress.position))")
                Spacer(minLength: 4)
                Text(TimeFormat.relativeDate(progress.updatedAt))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .frame(width: 142, alignment: .leading)
    }

    // MARK: - 我的书架

    private var shelfSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "我的书架", subtitle: "\(library.shelf.count) 本")
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                ForEach(library.shelf) { entry in
                    NavigationLink(value: entry.book) {
                        shelfCell(entry.book)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            library.toggleShelf(entry.book)
                        } label: {
                            Label("移到书城", systemImage: "minus.circle")
                        }
                        Button(role: .destructive) {
                            library.removeFromShelf(bookId: entry.book.id)
                        } label: {
                            Label("移出书架", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private func shelfCell(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: book.coverUrl, cornerRadius: 14)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)
            Text(book.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(subtitle(book))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func subtitle(_ book: Book) -> String {
        if !book.artist.isEmpty { return book.artist }
        if !book.author.isEmpty { return book.author }
        return book.sourceName
    }

    // MARK: - 空状态与提示

    private var emptyState: some View {
        VStack(spacing: 16) {
            EmptyStateView(icon: "books.vertical",
                           title: "书架还空着",
                           message: "去「发现」逛逛，或直接搜索书名、作者，\n找到喜欢的书就能开始收听。")
            HStack(spacing: 12) {
                GlassCapsuleButton(title: "去发现", systemImage: "safari", filled: true) {
                    NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.discover.rawValue)
                }
                GlassCapsuleButton(title: "去搜索", systemImage: "magnifyingglass") {
                    NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.search.rawValue)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private var pluginHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("还没有安装听书源插件")
                    .font(.system(size: 15, weight: .semibold))
                Text("安装插件包后才能搜索、发现和播放。内置了 38 个示例源，也可以从网址或文件导入。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                NotificationCenter.default.post(name: .flSwitchTab, object: FLTab.plugins.rawValue)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .compatGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}