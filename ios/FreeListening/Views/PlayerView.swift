import SwiftUI
import AVFoundation
import AVKit

/// AlohaMusic 风格播放器：全屏封面晕染模糊背景（覆盖顶部状态栏与底部 Home 指示条区域，无白条）、
/// 大方封面 + 加入书架/更多按钮 + 粗进度条 + 三键播放控制 + 底部五功能键（模式/倍速/片头尾/书签/节目列表）。
struct PlayerView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var downloads = DownloadManager.shared

    @State private var showSleepSheet = false
    @State private var showSkipSheet = false
    @State private var showBookmarksSheet = false
    @State private var showBookDetailSheet = false
    @State private var showQueue = false
    @State private var draggingProgress = false
    @State private var dragTime: Double = 0
    @State private var bookmarkFlash = false
    @State private var toastMessage: String?

    private let speedOptions: [Double] = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
    private let modeOptions: [PlayMode] = [.sequential, .shuffle, .repeatOne, .repeatAll]

    var body: some View {
        GeometryReader { geo in
            // geo 为忽略安全区后的全窗口尺寸；安全区数值直接从 UIWindow 读取，避免被 ignoresSafeArea 清零
            let W = max(geo.size.width, UIScreen.main.bounds.width)
            let H = max(geo.size.height, UIScreen.main.bounds.height)
            ZStack {
                playerBackground(width: W, height: H)

                mainCanvas(W: W, H: H)

                if showQueue {
                    let ins = windowSafeInsets()
                    queueOverlay(width: W, height: H, topInset: ins.top, bottomInset: ins.bottom)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .zIndex(4)
                }
            }
            .frame(width: W, height: H)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 30).onEnded { value in
                    guard !showQueue else { return }
                    if value.translation.height > 135 && abs(value.translation.width) < 60 {
                        dismiss()
                    }
                }
            )
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .tint(.white)
        .toast($toastMessage)
        .onChange(of: downloads.toastMessage) { msg in
            if let msg = msg {
                toastMessage = msg
                downloads.toastMessage = nil
            }
        }
        .sheet(isPresented: $showSleepSheet) {
            SleepTimerSheet()
                .environmentObject(player)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showSkipSheet) {
            SkipOptionsSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showBookmarksSheet) {
            BookmarksSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showBookDetailSheet) {
            if let book = player.book {
                NavigationStack {
                    BookDetailView(book: book)
                }
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(plugins)
                .environmentObject(settings)
            }
        }
    }

    // MARK: - 精确画布定位（按 AlohaMusic 参考机 393×852pt 实测坐标建模）

    private func windowSafeInsets() -> EdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for ws in scenes where ws.activationState == .foregroundActive {
            if let win = ws.windows.first(where: { $0.isKeyWindow }) ?? ws.windows.first {
                let i = win.safeAreaInsets
                if i.top > 0 { return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right) }
            }
        }
        // 兜底：常见刘海/灵动岛机型安全区
        let fullH = UIScreen.main.bounds.height
        let top: CGFloat = fullH >= 800 ? 59 : 47
        return EdgeInsets(top: top, leading: 0, bottom: 34, trailing: 0)
    }

    private func mainCanvas(W: CGFloat, H: CGFloat) -> some View {
        let ins = windowSafeInsets()
        // 参考机实测（393×852，safeTop=59，safeBottom=34）：
        // 把手中心 66，封面顶 136.3（345×345），标题/副标题块中心 ~546，进度条 603，时间 643，状态 666，三键 698.5，底栏 785.8
        let contentW = max(0, min(W - 48, 960))
        let bottomCenterY = H - ins.bottom - 32.2
        let transportCenterY = bottomCenterY - 87.3
        let statusCenterY = transportCenterY - 32.2
        let timeCenterY = statusCenterY - 23
        let barCenterY = timeCenterY - 40

        // 小屏按比例压缩封面以下间距，大屏不放大
        let refSafeH: CGFloat = 759
        let curSafeH = max(420, H - ins.top - ins.bottom)
        let gapScale = min(1, max(0.72, curSafeH / refSafeH))

        // bar 距 coverBottom 122*gapScale，header 距 coverBottom 64.5*gapScale
        let coverTopTarget = ins.top + 77.3
        let coverBottomFromBar = barCenterY - 122 * gapScale
        let headerCenterYFixed = coverBottomFromBar + 64.5 * gapScale

        let idealCoverSide = (coverBottomFromBar - coverTopTarget)
        let coverSide = max(112, min(contentW, idealCoverSide))
        let coverCenterY = coverTopTarget + coverSide / 2

        return ZStack {
            // 顶部把手（点击收起播放页）
            Button { dismiss() } label: {
                Capsule()
                    .fill(Color.white.opacity(0.35))
                    .frame(width: 36, height: 5)
                    .frame(width: 120, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(x: W / 2, y: ins.top + 8)

            coverView(side: coverSide)
                .position(x: W / 2, y: coverCenterY)

            headerRow(width: contentW)
                .position(x: W / 2, y: headerCenterYFixed)

            scrubberBar(width: contentW)
                .position(x: W / 2, y: barCenterY)

            timeRow(width: contentW)
                .position(x: W / 2, y: timeCenterY)

            statusRow(width: contentW)
                .position(x: W / 2, y: statusCenterY)

            transportRow()
                .position(x: W / 2, y: transportCenterY)

            bottomFunctionBar()
                .position(x: W / 2, y: bottomCenterY)
        }
        .frame(width: W, height: H)
    }

    private func coverView(side: CGFloat) -> some View {
        Color.clear
            .frame(width: side, height: side)
            .overlay {
                CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 14, sourceId: player.book?.sourceId, darkPlaceholder: true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.38), radius: 18, x: 0, y: 12)
            .scaleEffect(player.isPlaying ? 1.0 : 0.94)
            .animation(.spring(response: 0.5, dampingFraction: 0.74), value: player.isPlaying)
            .fixedSize()
    }

    private var playbackTitle: String {
        if let ep = player.currentEpisode, !ep.title.isEmpty { return ep.title }
        return player.book?.title ?? "未在播放"
    }

    private var playbackSubtitle: String {
        if let book = player.book {
            if !book.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return book.artist
            }
            return book.title
        }
        return "随心听书"
    }

    private func headerRow(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(playbackTitle)
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(playbackSubtitle)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.56))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(1)

            // 加入书架：用书架图标 books.vertical，与底部「添加书签」的 bookmark 图标明确区分
            if let book = player.book {
                let onShelf = library.isOnShelf(book)
                Button {
                    library.toggleShelf(book)
                    toastMessage = onShelf ? "已移出书架" : "已加入书架"
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: onShelf ? "books.vertical.fill" : "books.vertical")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(onShelf ? settings.accentColor : Color.white.opacity(0.88))
                        .frame(width: 38, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(onShelf ? "移出书架" : "加入书架")

                moreMenu()
            }
        }
        .frame(width: width, height: 56)
    }

    private func moreMenu() -> some View {
        Menu {
            Button { showSleepSheet = true } label: {
                Label(player.sleepRemaining > 0 || player.sleepMode != .off ? "睡眠定时（已开启）" : "睡眠定时", systemImage: "moon.zzz")
            }
            Button { addCurrentBookmark() } label: {
                Label("添加当前位置书签", systemImage: "bookmark")
            }
            Button { showBookmarksSheet = true } label: {
                Label("查看书签列表", systemImage: "list.bullet.rectangle")
            }
            Button { showSkipSheet = true } label: {
                Label("跳过片头片尾…", systemImage: "forward.frame")
            }
            if let book = player.book, let ep = player.currentEpisode {
                Button {
                    downloads.download(book: book, episode: ep)
                    toastMessage = "开始下载本集，可在书架「已下载」查看"
                } label: {
                    Label("下载本集", systemImage: "arrow.down.circle")
                }
            }
            Divider()
            if let book = player.book {
                Button { showBookDetailSheet = true } label: {
                    Label("查看书籍详情", systemImage: "text.book.closed")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.18), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("更多选项")
    }

    // MARK: - 进度条 / 时间行 / 状态行（各自独立定宽，精确落位）

    private var progressValue: Double {
        if draggingProgress { return dragTime }
        return player.currentTime
    }

    private func scrubberBar(width: CGFloat) -> some View {
        GeometryReader { geo in
            let dur = player.duration > 0 ? player.duration : 1
            let ratio = min(1, max(0, progressValue / dur))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.24)).frame(height: 5)
                Capsule().fill(Color.white.opacity(0.95))
                    .frame(width: max(6, geo.size.width * (player.duration > 0 ? ratio : 0)), height: 5)
            }
            .frame(height: 5, alignment: .center)
            .contentShape(Rectangle().inset(by: -14))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !draggingProgress {
                            dragTime = player.currentTime
                            draggingProgress = true
                        }
                        let r = min(1, max(0, value.location.x / max(1, geo.size.width)))
                        dragTime = r * player.duration
                    }
                    .onEnded { value in
                        let r = min(1, max(0, value.location.x / max(1, geo.size.width)))
                        let target = r * player.duration
                        draggingProgress = false
                        player.seek(to: target)
                    }
            )
        }
        .frame(width: width, height: 28)
    }

    private func timeRow(width: CGFloat) -> some View {
        HStack {
            Text(timeString(progressValue))
            Spacer()
            Text(player.duration > 0 ? "-" + timeString(max(0, player.duration - progressValue)) : "--:--")
        }
        .font(.system(size: 14))
        .monospacedDigit()
        .foregroundStyle(Color.white.opacity(0.66))
        .frame(width: width, height: 18)
    }

    private func statusRow(width: CGFloat) -> some View {
        Text(statusText)
            .font(.system(size: 13))
            .foregroundStyle(player.errorMessage != nil ? Color(red: 1.0, green: 0.62, blue: 0.52) : Color.white.opacity(0.50))
            .lineLimit(1)
            .frame(width: width, height: 16, alignment: .leading)
    }

    private var statusText: String {
        if let err = player.errorMessage, !err.isEmpty {
            return "加载受阻，点中间按钮重试"
        }
        if player.isLoading || player.isResolving {
            return player.loadingStage.isEmpty ? "正在寻找最佳渠道…" : player.loadingStage
        }
        if player.sleepMode == .endOfEpisode {
            return "定时关闭：播完本集后停止"
        }
        if player.sleepRemaining > 0 {
            return "定时关闭剩余 \(timeString(Double(player.sleepRemaining)))"
        }
        let mode = player.currentBookSettings.playMode
        if player.episodes.count > 0 {
            return "\(mode.title) · 第 \(max(1, player.index + 1))/\(player.episodes.count) 集"
        }
        return mode.title
    }

    // MARK: - 三键主控行（固定槽宽 72 + 间距 34 => 中心间距 106，中心点精确对称）

    private func transportRow() -> some View {
        HStack(spacing: 34) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("上一集")

            Group {
                if player.errorMessage != nil {
                    Button { player.retry() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if (player.isLoading || player.isResolving) && !player.isPlaying {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .frame(width: 72, height: 72)
                } else {
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 46, weight: .regular))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                }
            }
            .frame(width: 72, height: 72)

            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("下一集")
        }
        .fixedSize()
    }

    // MARK: - 底部五功能键（固定 44 槽宽 + 21 间距 => 步长精确 65pt，居中不偏移）

    private func bottomFunctionBar() -> some View {
        let s = player.book.map { library.settings(for: $0.id) } ?? BookPlaybackSettings()
        let mode = s.playMode
        let skipActive = s.skipIntroEnabled || s.skipOutroEnabled

        return HStack(spacing: 21) {
            // 1. 播放模式：顺序播放 / 随机播放 / 单曲循环 / 列表循环
            Menu {
                ForEach(modeOptions, id: \.self) { m in
                    Button {
                        player.setPlayMode(m)
                        toastMessage = m.title
                    } label: {
                        Label {
                            Text(m.title)
                        } icon: {
                            Image(systemName: mode == m ? "checkmark" : m.icon)
                        }
                    }
                }
            } label: {
                bottomSlot(active: mode != .sequential) {
                    Image(systemName: mode.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityLabel("播放模式，当前\(mode.title)")

            // 2. 倍速播放：0.5 / 1.0 / 1.5 / 2.0 / 2.5 / 3.0x
            Menu {
                ForEach(speedOptions, id: \.self) { sp in
                    Button {
                        player.setRate(sp)
                        toastMessage = "倍速 \(speedLabel(sp))"
                    } label: {
                        Label {
                            Text(speedLabel(sp))
                        } icon: {
                            Image(systemName: abs(player.rate - sp) < 0.001 ? "checkmark" : "speedometer")
                        }
                    }
                }
            } label: {
                bottomSlot(active: player.rate != 1.0) {
                    Text(speedLabel(player.rate))
                        .font(.system(size: 13.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
            .accessibilityLabel("倍速播放，当前\(speedLabel(player.rate))")

            // 3. 跳过片头片尾
            Button { showSkipSheet = true } label: {
                bottomSlot(active: skipActive) {
                    Image(systemName: "forward.frame")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跳过片头片尾")

            // 4. 添加书签（bookmark 图标，与加入书架 books.vertical 区分）
            Button { addCurrentBookmark() } label: {
                bottomSlot(active: bookmarkFlash, capsuleBg: bookmarkFlash) {
                    Image(systemName: bookmarkFlash ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(bookmarkFlash ? settings.accentColor : Color.white)
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { addCurrentBookmark() } label: { Label("添加当前位置书签", systemImage: "bookmark") }
                Button { showBookmarksSheet = true } label: { Label("查看书签列表", systemImage: "list.bullet.rectangle") }
            }
            .accessibilityLabel("添加书签")

            // 5. 节目列表
            Button {
                withAnimation(.easeInOut(duration: 0.28)) { showQueue = true }
            } label: {
                bottomSlot(active: showQueue) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("节目列表")
        }
        .fixedSize()
    }

    private func bottomSlot<Content: View>(active: Bool, capsuleBg: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: 44, height: 30)
            .background(Capsule().fill((active || capsuleBg) ? Color.white.opacity(0.14) : Color.clear))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    // MARK: - 节目列表

    private func queueOverlay(width: CGFloat, height: CGFloat, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(0.34)

            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.28)) { showQueue = false }
                } label: {
                    Capsule()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 36, height: 5)
                        .frame(width: 140, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let book = player.book {
                    HStack(spacing: 12) {
                        CoverImage(url: book.coverUrl, cornerRadius: 10, sourceId: book.sourceId, darkPlaceholder: true)
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(playbackTitle)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(book.title)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Button { addCurrentBookmark() } label: {
                            Image(systemName: "bookmark")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(Color.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        Button { showSleepSheet = true } label: {
                            Image(systemName: "moon.zzz")
                                .font(.system(size: 18))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(Color.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text("节目列表")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(player.episodes.count) 集")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.5))
                    Spacer()
                    Button { player.next() } label: {
                        Label("下一集", systemImage: "forward.end")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 10)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(player.episodes.enumerated()), id: \.element.id) { idx, ep in
                                let current = idx == player.index
                                Button {
                                    player.selectEpisode(at: idx, resume: true)
                                    withAnimation(.easeInOut(duration: 0.25)) { showQueue = false }
                                } label: {
                                    HStack(spacing: 12) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(current ? settings.accentColor.opacity(0.85) : Color.white.opacity(0.10))
                                                .frame(width: 44, height: 44)
                                            if current && player.isPlaying {
                                                Image(systemName: "speaker.wave.2.fill")
                                                    .font(.system(size: 15, weight: .semibold))
                                                    .foregroundStyle(.white)
                                            } else {
                                                Text("\(idx + 1)")
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(current ? Color.white : Color.white.opacity(0.65))
                                            }
                                        }
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(ep.title.isEmpty ? "第 \(idx + 1) 集" : ep.title)
                                                .font(.system(size: 16, weight: current ? .semibold : .medium))
                                                .foregroundStyle(current ? settings.accentColor : Color.white)
                                                .lineLimit(1)
                                            Text("第 \(idx + 1) 集 · \(player.book?.title ?? "")")
                                                .font(.system(size: 12))
                                                .foregroundStyle(Color.white.opacity(0.48))
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 8)
                                        Image(systemName: "line.3.horizontal")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.32))
                                    }
                                    .padding(.vertical, 9)
                                    .padding(.horizontal, 10)
                                    .background(current ? Color.white.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, bottomInset + 24)
                    }
                    .onAppear {
                        let target = player.index
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            withAnimation { proxy.scrollTo(target, anchor: .center) }
                        }
                    }
                }
            }
            .padding(.top, topInset)
            .padding(.bottom, 6)
        }
        .frame(width: width, height: height)
        .background(playerBackground(width: width, height: height))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                if value.translation.height > 130 && abs(value.translation.width) < 60 {
                    withAnimation(.easeInOut(duration: 0.28)) { showQueue = false }
                }
            }
        )
    }

    // MARK: - 全屏封面模糊背景（深色底 + 暗角渐变，绝无灰白底或白条）

    private func playerBackground(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.13, blue: 0.12), Color(red: 0.06, green: 0.06, blue: 0.08)],
                           startPoint: .top, endPoint: .bottom)
            CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 0, sourceId: player.book?.sourceId, darkPlaceholder: true)
                .frame(width: width, height: height)
                .scaleEffect(2.0)
                .blur(radius: 70)
                .saturation(1.4)
            LinearGradient(stops: [
                .init(color: Color.black.opacity(0.20), location: 0),
                .init(color: Color.black.opacity(0.34), location: 0.45),
                .init(color: Color.black.opacity(0.68), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: width, height: height)
        .clipped()
        .allowsHitTesting(false)
    }

    // MARK: - 工具方法

    private func addCurrentBookmark() {
        guard let book = player.book, let ep = player.currentEpisode else {
            toastMessage = "当前没有可添加书签的节目"
            return
        }
        _ = library.addBookmark(book: book, episode: ep, position: player.currentTime, note: "")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        bookmarkFlash = true
        toastMessage = "已添加书签 · \(timeString(player.currentTime))"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            bookmarkFlash = false
        }
    }

    private func timeString(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func speedLabel(_ v: Double) -> String {
        var str = String(format: "%.2f", v)
        while str.contains(".") && str.hasSuffix("0") { str.removeLast() }
        if str.hasSuffix(".") { str.append("0") }
        return str + "x"
    }
}

// MARK: - 定时关闭弹窗

struct SleepTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: SettingsStore

    private let minuteOptions = [15, 30, 45, 60, 90]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("定时关闭")
                        .font(.system(size: 20, weight: .bold))
                    Spacer()
                    GlassCircleButton(systemImage: "xmark", size: 36, iconSize: 14) { dismiss() }
                }

                if player.sleepMode != .off {
                    HStack(spacing: 8) {
                        Image(systemName: "moon.zzz.fill")
                            .foregroundStyle(settings.accentColor)
                        Text("当前：\(currentDescription)")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(settings.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                VStack(spacing: 0) {
                    ForEach(minuteOptions, id: \.self) { minutes in
                        optionRow(title: "\(minutes) 分钟后关闭", selected: player.sleepMode == .minutes(minutes)) {
                            player.setSleepTimer(.minutes(minutes))
                            dismiss()
                        }
                    }
                    optionRow(title: "播完本集后关闭", selected: player.sleepMode == .endOfEpisode) {
                        player.setSleepTimer(.endOfEpisode)
                        dismiss()
                    }
                    optionRow(title: "再播 2 集后关闭", selected: player.sleepMode == .episodes(2)) {
                        player.setSleepTimer(.episodes(2))
                        dismiss()
                    }
                    optionRow(title: "再播 3 集后关闭", selected: player.sleepMode == .episodes(3)) {
                        player.setSleepTimer(.episodes(3))
                        dismiss()
                    }
                }
                .padding(.horizontal, 14)
                .compatGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                if player.sleepMode != .off {
                    Button {
                        player.clearSleepTimer()
                        dismiss()
                    } label: {
                        Text("关闭定时")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red.opacity(0.9))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Text("时间到了会先在 3 秒内把音量渐弱到 0，再暂停播放，避免突然安静吵醒你。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.height(560), .large])
    }

    private var currentDescription: String {
        switch player.sleepMode {
        case .off: return "未开启"
        case .minutes: return "还剩 \(TimeFormat.clock(Double(player.sleepRemaining)))"
        case .endOfEpisode: return "本集播完后关闭"
        case .episodes: return "还剩 \(player.sleepRemaining) 集"
        }
    }

    private func optionRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? settings.accentColor : Color.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(settings.accentColor)
                }
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
        }
    }
}

// MARK: - 片头片尾弹窗

struct SkipOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: SettingsStore

    private var bookId: String { player.book?.id ?? "" }
    private let presets: [Double] = [0, 15, 30, 45, 60, 90, 120, 180]

    var body: some View {
        let s = library.settings(for: bookId)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("对《\(player.book?.title ?? "")》生效，每本书单独保存。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    skipCard(title: "跳过片头", subtitle: "每集开始后自动跳过设定时长",
                             enabledKey: \BookPlaybackSettings.skipIntroEnabled,
                             secondsKey: \BookPlaybackSettings.introSeconds,
                             enabled: s.skipIntroEnabled, seconds: s.introSeconds)

                    skipCard(title: "跳过片尾", subtitle: "播到距结束还剩设定秒数时进入下一集",
                             enabledKey: \BookPlaybackSettings.skipOutroEnabled,
                             secondsKey: \BookPlaybackSettings.outroSeconds,
                             enabled: s.skipOutroEnabled, seconds: s.outroSeconds)

                    Text("提示：片头/片尾秒数可点击数字直接键盘输入（0–1800 秒）。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("跳过片头片尾")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
    }

    private func skipCard(title: String, subtitle: String,
                          enabledKey: WritableKeyPath<BookPlaybackSettings, Bool>,
                          secondsKey: WritableKeyPath<BookPlaybackSettings, Double>,
                          enabled: Bool, seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { library.settings(for: bookId)[keyPath: enabledKey] },
                                        set: { v in library.updateSettings(bookId: bookId) { $0[keyPath: enabledKey] = v } }))
                .labelsHidden()
                .tint(settings.accentColor)
            }

            HStack {
                Text("\(Int(seconds)) 秒")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(enabled ? settings.accentColor : Color.secondary)
                Spacer()
                TextField("秒数", value: Binding(get: { Int(seconds) }, set: { v in
                    library.updateSettings(bookId: bookId) { $0[keyPath: secondsKey] = Double(max(0, min(1800, v))) }
                }), format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 80, height: 40)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.18)))
            }

            Stepper(value: Binding(get: { seconds }, set: { v in
                library.updateSettings(bookId: bookId) { $0[keyPath: secondsKey] = v }
            }), in: 0...1800, step: 5) {
                Text("微调（每次 5 秒）").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .disabled(!enabled)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { p in
                        Button {
                            library.updateSettings(bookId: bookId) {
                                $0[keyPath: secondsKey] = p
                                if p > 0 { $0[keyPath: enabledKey] = true }
                            }
                        } label: {
                            Text(p == 0 ? "关闭" : "\(Int(p))s")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(Capsule().fill(abs(seconds - p) < 0.1 ? settings.accentColor : Color.white.opacity(0.10)))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.10)))
    }

}

// MARK: - 书签弹窗

struct BookmarksSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: SettingsStore
    @State private var toastMessage: String?

    private var bookmarks: [Bookmark] {
        guard let book = player.book else { return [] }
        return library.bookmarks(bookId: book.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("书签")
                        .font(.system(size: 20, weight: .bold))
                    Text("\(player.book?.title ?? "") · \(bookmarks.count) 个")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                GlassCircleButton(systemImage: "xmark", size: 36, iconSize: 14) { dismiss() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 10)

            HStack(spacing: 12) {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(settings.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("在 \(TimeFormat.clock(player.currentTime)) 添加书签")
                        .font(.system(size: 14, weight: .semibold))
                    Text(player.currentEpisode?.title ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                GlassCapsuleButton(title: "添加", systemImage: "plus", tint: settings.accentColor, filled: true, height: 36) {
                    addCurrent()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .compatGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 18)

            if bookmarks.isEmpty {
                Spacer()
                EmptyStateView(icon: "bookmark", title: "还没有书签", message: "听到有意思的地方，点一下「添加」，\n之后可以随时从书签跳回来。")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(bookmarks) { mark in
                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    player.jumpToBookmark(mark)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "bookmark.fill")
                                                .font(.system(size: 12))
                                                .foregroundStyle(settings.accentColor)
                                            Text(TimeFormat.clock(mark.position))
                                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                                .foregroundStyle(settings.accentColor)
                                            Text(TimeFormat.relativeDate(mark.createdAt))
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(mark.episodeTitle)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        if !mark.note.isEmpty {
                                            Text(mark.note)
                                                .font(.system(size: 12))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    library.removeBookmark(id: mark.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.red.opacity(0.8))
                                        .frame(width: 32, height: 32)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .compatGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            }
        }
        .toast($toastMessage)
        .presentationDetents([.large])
    }

    private func addCurrent() {
        guard let book = player.book, let episode = player.currentEpisode else { return }
        _ = library.addBookmark(book: book, episode: episode, position: player.currentTime, note: "")
        toastMessage = "已添加书签"
    }
}