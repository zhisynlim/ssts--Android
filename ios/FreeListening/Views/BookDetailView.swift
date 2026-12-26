import SwiftUI

struct BookDetailView: View {
    let book: Book

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: SettingsStore

    @State private var fullBook: Book
    @State private var episodes: [Episode]
    @State private var loadingEpisodes = false
    @State private var loadingDetail = false
    @State private var loadError: String?
    @State private var hasLoaded = false
    @State private var showPlayer = false
    @State private var introExpanded = false
    @State private var toastMessage: String?

    init(book: Book) {
        self.book = book
        _fullBook = State(initialValue: book)
        _episodes = State(initialValue: LibraryStore.shared.episodes(for: book.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topBar
                hero
                actionRow
                if !fullBook.intro.isEmpty {
                    introSection
                }
                episodesSection
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 140)
        }
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toast($toastMessage)
        .onAppear {
            // 已有缓存章节时直接展示缓存，不在每次进入详情页都重新抓取几十页目录（避免触发网站限流）。
            if !hasLoaded {
                hasLoaded = true
                if episodes.isEmpty { loadDetail() }
            }
        }
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView()
                .environmentObject(settings)
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(plugins)
        }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack {
            GlassCircleButton(systemImage: "chevron.left") {
                dismiss()
            }
            Spacer()
            GlassCircleButton(systemImage: "arrow.clockwise") {
                loadDetail()
            }
        }
    }

    // MARK: - 书籍信息

    private var hero: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(url: fullBook.coverUrl, cornerRadius: 20, sourceId: fullBook.sourceId)
                .frame(width: 132, height: 132)
                .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 10)

            VStack(alignment: .leading, spacing: 7) {
                Text(fullBook.title)
                    .font(.system(size: 23, weight: .bold))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !fullBook.artist.isEmpty {
                    Text("演播：\(fullBook.artist)")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary.opacity(0.8))
                        .lineLimit(1)
                }
                if !fullBook.author.isEmpty {
                    Text("作者：\(fullBook.author)")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary.opacity(0.8))
                        .lineLimit(1)
                }

                FlowLayout(spacing: 6, lineSpacing: 6) {
                    TagChip(text: fullBook.sourceName, color: settings.accentColor)
                    if !fullBook.group.isEmpty {
                        TagChip(text: fullBook.group, color: .secondary)
                    }
                    if !fullBook.status.isEmpty {
                        TagChip(text: fullBook.status, color: .secondary)
                    }
                    if !episodes.isEmpty {
                        TagChip(text: "\(episodes.count) 集", color: .secondary)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            GlassCapsuleButton(title: primaryActionTitle, systemImage: "play.fill", tint: settings.accentColor, filled: true, height: 52) {
                playFromLast()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GlassCircleButton(systemImage: isOnShelf ? "heart.fill" : "heart",
                              size: 52,
                              iconSize: 20,
                              tint: isOnShelf ? settings.accentColor : nil) {
                toggleShelf()
            }
        }
    }

    private var isOnShelf: Bool {
        library.isOnShelf(fullBook)
    }

    private var primaryActionTitle: String {
        if let p = library.lastProgress(bookId: fullBook.id) {
            if p.fraction >= 0.995 {
                return "收听下一集"
            }
            return "继续收听 · \(TimeFormat.clock(p.position))"
        }
        return "开始收听"
    }

    private var introSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "简介")
            VStack(alignment: .leading, spacing: 6) {
                Text(fullBook.intro)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                    .lineLimit(introExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                if fullBook.intro.count > 80 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { introExpanded.toggle() }
                    } label: {
                        Text(introExpanded ? "收起" : "展开全部")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(settings.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .compatGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // MARK: - 章节列表

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SectionHeader(title: "章节", subtitle: episodes.isEmpty ? nil : "共 \(episodes.count) 集")
                if !episodes.isEmpty {
                    Button {
                        loadDetail()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .disabled(loadingDetail || loadingEpisodes)
                }
                if loadingDetail || loadingEpisodes {
                    ProgressView().scaleEffect(0.75)
                }
            }

            if episodes.isEmpty && (loadingEpisodes || loadingDetail) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载章节…")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else if episodes.isEmpty, let error = loadError {
                VStack(spacing: 12) {
                    EmptyStateView(icon: "exclamationmark.triangle", title: "章节加载失败", message: error)
                    GlassCapsuleButton(title: "重试", systemImage: "arrow.clockwise", filled: true) {
                        loadDetail()
                    }
                }
                .frame(maxWidth: .infinity)
            } else if episodes.isEmpty {
                EmptyStateView(icon: "list.bullet", title: "暂无章节", message: "这个源暂时没有返回可播放的章节")
            } else {
                if let error = loadError {
                    Text("刷新失败：\(error)")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .padding(.bottom, 4)
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { idx, episode in
                        Button {
                            tapEpisode(at: idx)
                        } label: {
                            EpisodeRow(index: idx,
                                       episode: episode,
                                       progress: library.progress(bookId: fullBook.id, episodeUrl: episode.url),
                                       isCurrent: player.book?.id == fullBook.id && player.currentEpisode?.url == episode.url)
                        }
                        .buttonStyle(.plain)
                        Rectangle()
                            .fill(Color.primary.opacity(0.06))
                            .frame(height: 0.5)
                    }
                }
            }
        }
    }

    // MARK: - 数据加载

    private func loadDetail() {
        loadError = nil
        if episodes.isEmpty {
            // 1. 先只取第一页，快速显示节目信息与首批章节；播放解析在独立音频队列执行，不再被翻页卡住
            loadingEpisodes = true
            loadingDetail = true
            plugins.bookDetail(sourceId: book.sourceId, bookUrl: book.bookUrl, fullPages: false) { result in
                self.loadingDetail = false
                self.loadingEpisodes = false
                switch result {
                case .failure(let error):
                    self.loadError = error.localizedDescription
                case .success(let detail):
                    self.applyDetail(detail)
                    self.mergeFullEpisodes(known: detail.episodes)
                }
            }
        } else {
            // 已有目录缓存时走增量更新（只拉最新与变动页，大幅减少对限流站点请求次数）
            loadingDetail = true
            plugins.updateEpisodes(sourceId: book.sourceId, bookUrl: book.bookUrl, known: episodes) { result in
                self.loadingDetail = false
                switch result {
                case .failure(let error):
                    self.loadError = error.localizedDescription
                case .success(let detail):
                    self.applyDetail(detail)
                }
            }
        }
    }

    private func mergeFullEpisodes(known: [Episode]) {
        guard !known.isEmpty else { return }
        loadingDetail = true
        plugins.updateEpisodes(sourceId: book.sourceId, bookUrl: book.bookUrl, known: known) { result in
            self.loadingDetail = false
            if case .success(let detail) = result {
                self.applyDetail(detail)
            }
        }
    }

    private func applyDetail(_ detail: BookDetailResult) {
        var updated = self.fullBook
        if let title = detail.title, !title.isEmpty { updated.title = title }
        if let intro = detail.intro, !intro.isEmpty { updated.intro = intro }
        if let author = detail.author, !author.isEmpty { updated.author = author }
        if let artist = detail.artist, !artist.isEmpty { updated.artist = artist }
        if let cover = detail.coverUrl, !cover.isEmpty { updated.coverUrl = cover }
        if let status = detail.status, !status.isEmpty { updated.status = status }
        if !detail.episodes.isEmpty {
            self.episodes = detail.episodes
            self.library.cacheEpisodes(bookId: updated.id, episodes: detail.episodes)
        }
        self.fullBook = updated
        self.library.refreshBook(updated)
    }

    // MARK: - 操作

    private func toggleShelf() {
        if isOnShelf {
            library.removeFromShelf(bookId: fullBook.id)
            toastMessage = "已移出书架"
        } else {
            library.addToShelf(fullBook)
            toastMessage = "已加入书架"
        }
    }

    private func playFromLast() {
        guard !episodes.isEmpty else {
            if loadingDetail || loadingEpisodes {
                toastMessage = "章节还在加载，请稍候"
            } else {
                loadDetail()
                toastMessage = "正在重新加载章节…"
            }
            return
        }
        var targetIndex = 0
        var resume = true
        if let p = library.lastProgress(bookId: fullBook.id),
           let idx = episodes.firstIndex(where: { $0.url == p.episodeUrl }) {
            if p.duration > 0 && p.position >= p.duration - 1 && idx + 1 < episodes.count {
                targetIndex = idx + 1
                resume = false
            } else {
                targetIndex = idx
                resume = true
            }
        }
        player.play(book: fullBook, episodes: episodes, index: targetIndex, resume: resume)
        showPlayer = true
    }

    private func tapEpisode(at index: Int) {
        player.play(book: fullBook, episodes: episodes, index: index, resume: true)
        showPlayer = true
    }
}