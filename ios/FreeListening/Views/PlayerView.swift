import SwiftUI
import AVFoundation
import AVKit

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
    @State private var showMoreMenu = false
    @State private var expandSpeed = false
    @State private var expandSleep = false
    @State private var draggingProgress = false
    @State private var dragTime: Double = 0
    @State private var draggingVolume = false
    @State private var dragVolume: Double = 1
    @State private var toastMessage: String?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let contentW = w - 52
            let coverSide = min(w - 72, min(280, max(170, h * 0.33)))

            ZStack {
                background(width: w, height: h)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if showMoreMenu { withAnimation(.easeInOut(duration: 0.2)) { showMoreMenu = false } }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 30).onEnded { value in
                            if !showQueue && value.translation.height > 110 && abs(value.translation.width) < 60 {
                                dismiss()
                            }
                        }
                    )

                // 主页主体（图 8）
                VStack(spacing: 0) {
                    handleBar
                        .padding(.top, 10)

                    Spacer(minLength: 8)

                    CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 18, sourceId: player.book?.sourceId)
                        .frame(width: coverSide, height: coverSide)
                        .shadow(color: .black.opacity(0.28), radius: 24, x: 0, y: 12)
                        .scaleEffect(player.isPlaying ? 1.0 : 0.965)
                        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: player.isPlaying)

                    Spacer(minLength: 14)

                    infoRow(width: contentW)
                        .padding(.bottom, 26)

                    progressSection(width: contentW)
                        .padding(.bottom, 26)

                    transportRow(width: w - 36)
                        .padding(.bottom, 24)

                    volumeRow(width: contentW)

                    Spacer(minLength: 14)

                    bottomRow(width: w - 52)

                    if let err = player.errorMessage {
                        errorBanner(err, width: min(w - 40, 360))
                            .padding(.top, 8)
                            .transition(.opacity)
                    }
                }
                .frame(width: w, height: h, alignment: .top)
                .padding(.bottom, 10)

                // 图 7：磨砂弹出窗口卡片
                if showMoreMenu, let book = player.book {
                    Color.black.opacity(0.16)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.2)) { showMoreMenu = false }
                        }

                    HStack {
                        Spacer(minLength: 0)
                        moreMenuCard(width: min(300, w - 96), maxH: h * 0.66, book: book)
                    }
                    .padding(.trailing, 10)
                    .padding(.top, 110)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topTrailing)))
                    .zIndex(5)
                }

                // 图 6：待播清单面板（覆盖在封面模糊背景上）
                if showQueue {
                    queueOverlay(width: w, height: h)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(4)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea(.container, edges: .bottom)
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
        }
        .sheet(isPresented: $showSkipSheet) {
            SkipOptionsSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showBookmarksSheet) {
            BookmarksSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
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

    // MARK: - 背景：封面色彩晕染模糊（图 8）

    private func background(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.28, green: 0.26, blue: 0.16), Color(red: 0.22, green: 0.30, blue: 0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 0, sourceId: player.book?.sourceId)
                .frame(width: width, height: height)
                .scaleEffect(1.6)
                .blur(radius: 65)
                .saturation(1.5)
            LinearGradient(colors: [Color.black.opacity(0.12), Color.black.opacity(0.28), Color.black.opacity(0.48)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: width, height: height)
        .clipped()
        .ignoresSafeArea()
    }

    private var handleBar: some View {
        Button {
            dismiss()
        } label: {
            Capsule()
                .fill(Color.white.opacity(0.5))
                .frame(width: 56, height: 5)
                .padding(.vertical, 10)
                .padding(.horizontal, 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 标题 / 副标题 + 星标 & 更多圆钮（图 8）

    private func infoRow(width: CGFloat) -> some View {
        let onShelf = player.book.map { library.isOnShelf($0) } ?? false
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(player.currentEpisode?.title ?? player.book?.title ?? "")
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitleText)
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                guard let book = player.book else { return }
                library.toggleShelf(book)
                toastMessage = library.isOnShelf(book) ? "已收藏到书架" : "已移出书架"
            } label: {
                Image(systemName: onShelf ? "star.fill" : "star")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Color.white.opacity(0.20), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    showMoreMenu.toggle()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Color.white.opacity(0.20), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
        }
        .frame(width: width)
    }

    private var subtitleText: String {
        guard let book = player.book else { return "" }
        let p = book.artist.isEmpty ? book.author : book.artist
        return p.isEmpty ? book.sourceName : p
    }

    // MARK: - 无大圆头粗进度条 + 左时间 / 中间倍速胶囊 / 右剩余时间

    private func progressSection(width: CGFloat) -> some View {
        let shownTime = draggingProgress ? dragTime : player.currentTime
        let fraction = (player.duration > 0) ? min(1, max(0, shownTime / player.duration)) : 0
        return VStack(spacing: 12) {
            GeometryReader { g in
                let barW = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.30))
                    Capsule().fill(Color.white).frame(width: barW * CGFloat(fraction))
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { value in
                        draggingProgress = true
                        let ratio = max(0, min(1, value.location.x / max(1, barW)))
                        dragTime = player.duration * Double(ratio)
                    }.onEnded { value in
                        let ratio = max(0, min(1, value.location.x / max(1, barW)))
                        player.seek(to: player.duration * Double(ratio))
                        draggingProgress = false
                    }
                )
            }
            .frame(width: width, height: 22)

            HStack {
                Text(musicClock(shownTime))
                    .frame(width: 80, alignment: .leading)
                Spacer(minLength: 0)
                Button {
                    cycleSpeed()
                } label: {
                    Text(formatSpeed(player.rate))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                Text(remainingText)
                    .frame(width: 80, alignment: .trailing)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: width)
        }
        .frame(width: width)
    }

    private func formatSpeed(_ v: Double) -> String {
        var str = String(format: "%.2f", v)
        while str.contains(".") && str.hasSuffix("0") { str.removeLast() }
        if str.hasSuffix(".") { str.append("0") }
        return str + "x"
    }

    private var remainingText: String {
        guard player.duration > 0 else { return "--:--" }
        let remain = max(0, player.duration - (draggingProgress ? dragTime : player.currentTime))
        return "-" + musicClock(remain)
    }

    private func musicClock(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let t = Int(seconds)
        let h = t / 3600
        let m = (t % 3600) / 60
        let s = t % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    private func cycleSpeed() {
        let speeds: [Double] = [1.0, 1.25, 1.5, 1.75, 2.0, 0.75, 0.9]
        let idx = speeds.firstIndex(where: { abs($0 - player.rate) < 0.01 }) ?? 0
        let next = speeds[(idx + 1) % speeds.count]
        player.setRate(next)
        toastMessage = "倍速 \(formatSpeed(next))"
    }

    // MARK: - 播放控制行（shuffle / backward.fill / 大白三角 / forward.fill / repeat）

    private func transportRow(width: CGFloat) -> some View {
        let mode = player.currentBookSettings.playMode
        let isShuffle = mode == .shuffle
        let isRepeatOne = mode == .repeatOne

        return HStack(spacing: 0) {
            // 左：随机播放开关
            Button {
                player.setPlayMode(isShuffle ? .sequential : .shuffle)
                toastMessage = isShuffle ? "顺序播放" : "随机播放"
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(isShuffle ? Color.white : Color.white.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 上一集
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 中间大号白色播放/暂停（无圆底）
            Button {
                player.toggle()
            } label: {
                ZStack {
                    if player.isLoading && !player.isPlaying {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.25)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(.white)
                            .offset(x: player.isPlaying ? 0 : 3)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 下一集
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 右：循环模式（列表循环 / 单曲循环）
            Button {
                let nextMode: PlayMode = isRepeatOne ? .repeatAll : .repeatOne
                player.setPlayMode(nextMode)
                toastMessage = nextMode.title
            } label: {
                Image(systemName: isRepeatOne ? "repeat.1" : "repeat")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Color.white.opacity(0.24), in: Circle())
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: width)
    }

    // MARK: - 音量滑条

    private func volumeRow(width: CGFloat) -> some View {
        let vol = draggingVolume ? dragVolume : player.volume
        return HStack(spacing: 14) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.78))
            GeometryReader { g in
                let barW = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.28))
                    Capsule().fill(Color.white.opacity(0.9)).frame(width: barW * CGFloat(max(0, min(1, vol))))
                }
                .frame(height: 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { value in
                        draggingVolume = true
                        dragVolume = Double(max(0, min(1, value.location.x / max(1, barW))))
                    }.onEnded { value in
                        let v = Double(max(0, min(1, value.location.x / max(1, barW))))
                        player.setVolume(v)
                        draggingVolume = false
                    }
                )
            }
            .frame(height: 30)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.78))
        }
        .frame(width: width)
    }

    // MARK: - 底部行：iPhone 输出 + 4 个功能圆钮

    private func bottomRow(width: CGFloat) -> some View {
        HStack {
            // 设备输出 / AirPlay 路由选择
            HStack(spacing: 8) {
                Image(systemName: "iphone")
                    .font(.system(size: 21, weight: .medium))
                Text("iPhone")
                    .font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.trailing, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
            .background(RoutePickerOverlay())

            Spacer(minLength: 0)

            HStack(spacing: 18) {
                Button {
                    showSleepSheet = true
                } label: {
                    Image(systemName: player.sleepMode == .off ? "moon.zzz" : "moon.zzz.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    showBookmarksSheet = true
                } label: {
                    Image(systemName: "bookmark")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                        showQueue = true
                        showMoreMenu = false
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(showQueue ? Color.black.opacity(0.75) : Color.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(showQueue ? Color.white.opacity(0.85) : Color.clear))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showMoreMenu.toggle() }
                } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: width)
    }

    private func errorBanner(_ message: String, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("重试") { player.retry() }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: width)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 图 7：更多弹出窗口（磨砂卡片 + 展开行 + 三格分隔行 + 功能列表）

    private func moreMenuCard(width: CGFloat, maxH: CGFloat, book: Book) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                // 1. 可展开行：播放倍速
                menuExpandHeader(title: "倍速选择", icon: "speedometer", expanded: expandSpeed) {
                    withAnimation(.easeInOut(duration: 0.2)) { expandSpeed.toggle() }
                }
                if expandSpeed {
                    speedGrid
                    menuDivider()
                }

                // 2. 三列分隔动作格（-15s / 还原 / +30s）
                HStack(spacing: 0) {
                    menuTripleCell(icon: "arrow.left", label: "-\(Int(settings.seekBackward))s") {
                        player.skip(by: -settings.seekBackward)
                    }
                    menuVerticalLine()
                    menuTripleCell(icon: "arrow.counterclockwise", label: "还原") {
                        player.setRate(1.0)
                        toastMessage = "已还原为 1.0 倍速"
                    }
                    menuVerticalLine()
                    menuTripleCell(icon: "arrow.right", label: "+\(Int(settings.seekForward))s") {
                        player.skip(by: settings.seekForward)
                    }
                }
                .frame(height: 76)
                .background(Color.white.opacity(0.06))

                menuDivider()

                // 3. 可展开行：睡眠定时
                menuExpandHeader(title: player.sleepMode == .off ? "睡眠定时" : "睡眠定时（已开启）",
                                 icon: "timer", expanded: expandSleep) {
                    withAnimation(.easeInOut(duration: 0.2)) { expandSleep.toggle() }
                }
                if expandSleep {
                    sleepGrid
                    menuDivider()
                }

                // 4. 下载本集
                menuActionRow(title: downloads.isDownloaded(book, player.currentEpisode ?? Episode(title: "", url: "")) ? "已下载本集" : "下载本集…",
                              icon: "arrow.down.circle") {
                    if let ep = player.currentEpisode {
                        downloads.download(book: book, episode: ep)
                    }
                    withAnimation { showMoreMenu = false }
                }

                menuDivider()

                // 5. 跳过片头片尾
                menuActionRow(title: "片头片尾跳过…", icon: "scissors") {
                    showMoreMenu = false
                    showSkipSheet = true
                }

                menuDivider()

                // 6. 收藏到书架
                menuActionRow(title: library.isOnShelf(book) ? "移出书架" : "加入书架",
                              icon: library.isOnShelf(book) ? "books.vertical.fill" : "books.vertical") {
                    library.toggleShelf(book)
                    toastMessage = library.isOnShelf(book) ? "已加入书架" : "已移出书架"
                }

                menuDivider()

                // 7. 查看书籍详情
                menuActionRow(title: "查看书籍详情", icon: "list.bullet.rectangle") {
                    showMoreMenu = false
                    showBookDetailSheet = true
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(width: width)
        .frame(maxHeight: maxH)
        .fixedSize(horizontal: true, vertical: false)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black.opacity(0.42))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.8))
        .environment(\.colorScheme, .dark)
    }

    private func menuExpandHeader(title: String, icon: String, expanded: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 12)
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                Spacer(minLength: 4)
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 18)
            .frame(height: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { menuDivider() }
    }

    private func menuActionRow(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                Spacer(minLength: 4)
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 24)
            .padding(.leading, 10)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var speedGrid: some View {
        let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
        let cols = Array(repeating: GridItem(.flexible(), spacing: 0), count: 3)
        return LazyVGrid(columns: cols, spacing: 8) {
            ForEach(speeds, id: \.self) { sp in
                let active = abs(player.rate - sp) < 0.01
                Button {
                    player.setRate(sp)
                } label: {
                    Text(formatSpeed(sp))
                        .font(.system(size: 14, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? Color.yellow : Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(active ? Color.white.opacity(0.14) : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.04))
    }

    private var sleepGrid: some View {
        let items: [(String, SleepTimerMode)] = [
            ("15分钟", .minutes(15)), ("30分钟", .minutes(30)), ("60分钟", .minutes(60)),
            ("播完本集", .endOfEpisode), ("再播2集", .episodes(2)), ("关闭定时", .off)
        ]
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
        return LazyVGrid(columns: cols, spacing: 8) {
            ForEach(0..<items.count, id: \.self) { i in
                let pair = items[i]
                Button {
                    if pair.1 == .off { player.clearSleepTimer() } else { player.setSleepTimer(pair.1) }
                } label: {
                    Text(pair.0)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.04))
    }

    private func menuTripleCell(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func menuDivider() -> some View {
        Rectangle().fill(Color.white.opacity(0.14)).frame(height: 0.5)
    }

    private func menuVerticalLine() -> some View {
        Rectangle().fill(Color.white.opacity(0.16)).frame(width: 0.5, height: 50)
    }

    // MARK: - 图 6：待播清单 / 播放列表面板

    private func queueOverlay(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            background(width: width, height: height)

            VStack(spacing: 0) {
                // 顶部把手
                Capsule()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 56, height: 5)
                    .padding(.vertical, 12)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { showQueue = false }
                    }

                // 当前播放置顶行 + 星标/更多圆钮
                HStack(spacing: 12) {
                    CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 10, sourceId: player.book?.sourceId)
                        .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(player.currentEpisode?.title ?? "")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(player.book?.title ?? "")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        if let book = player.book { library.toggleShelf(book) }
                    } label: {
                        Image(systemName: player.book.map { library.isOnShelf($0) } ?? false ? "star.fill" : "star")
                            .font(.system(size: 16))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showMoreMenu = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 28)
                .padding(.top, 10)
                .padding(.bottom, 22)

                // 待播清单标题 + 集数
                HStack {
                    Text("待播清单")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(player.episodes.count) 集")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 14)

                // 曲目列表（底部渐隐）
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(player.episodes.enumerated()), id: \.element.id) { idx, episode in
                                let isCurrent = idx == player.index
                                Button {
                                    if idx != player.index {
                                        player.selectEpisode(at: idx)
                                    }
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { showQueue = false }
                                } label: {
                                    HStack(spacing: 14) {
                                        CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 9, sourceId: player.book?.sourceId)
                                            .frame(width: 52, height: 52)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(episode.title)
                                                .font(.system(size: 16, weight: isCurrent ? .bold : .medium))
                                                .foregroundStyle(isCurrent ? settings.accentColor : Color.white)
                                                .lineLimit(1)
                                            Text(subtitleText)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.white.opacity(0.55))
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Image(systemName: isCurrent ? "speaker.wave.2.fill" : "line.3.horizontal")
                                            .font(.system(size: 17, weight: .medium))
                                            .foregroundStyle(isCurrent ? settings.accentColor : Color.white.opacity(0.38))
                                    }
                                    .padding(.horizontal, 28)
                                    .padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.bottom, 28)
                    }
                    .scrollIndicators(.hidden)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [Color.clear, Color.black.opacity(0.22)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 34)
                            .allowsHitTesting(false)
                    }
                    .onAppear {
                        guard player.index >= 0, player.index < player.episodes.count else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            proxy.scrollTo(player.index, anchor: .top)
                        }
                    }
                }

                // 底部：iPhone 输出 + 功能圆钮
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "iphone")
                            .font(.system(size: 22))
                        Text("iPhone")
                            .font(.system(size: 16, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .frame(height: 46)
                    .contentShape(Rectangle())
                    .background(RoutePickerOverlay())

                    Spacer()

                    HStack(spacing: 18) {
                        Button {
                            showSleepSheet = true
                        } label: {
                            Image(systemName: "bubble.left")
                                .font(.system(size: 21))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 44)
                        }
                        .buttonStyle(.plain)

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showQueue = false }
                        } label: {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color.black.opacity(0.7))
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.white.opacity(0.85)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            showBookmarksSheet = true
                        } label: {
                            Image(systemName: "bookmark")
                                .font(.system(size: 20))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 44)
                        }
                        .buttonStyle(.plain)

                        Button {
                            showMoreMenu = true
                        } label: {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 20))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 18)
            }
        }
        .frame(width: width, height: height)
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                if value.translation.height > 110 {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) { showQueue = false }
                }
            }
        )
    }
}

/// 原生 AirPlay / 蓝牙播放设备选择按钮（透明覆盖在 iPhone 文字按钮上方）
private struct RoutePickerOverlay: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .white
        picker.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            picker.topAnchor.constraint(equalTo: container.topAnchor),
            picker.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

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
        // Aloha 标准结构：外层 GeometryReader 读真实安全区，内层忽略安全区铺满整个窗口画布。
        GeometryReader { outer in
            let insets = outer.safeAreaInsets
            GeometryReader { canvas in
                let W = canvas.size.width
                let H = canvas.size.height
                ZStack {
                    playerBackground(width: W, height: H)

                    mainContent(width: W, safeHeight: H - insets.top - insets.bottom, insets: insets)

                    if showQueue {
                        queueOverlay(width: W, height: H, topInset: insets.top, bottomInset: insets.bottom)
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
                        if value.translation.height > 130 && abs(value.translation.width) < 60 {
                            dismiss()
                        }
                    }
                )
            }
            .ignoresSafeArea()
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

    // MARK: - 主页布局（AlohaMusic 标准页比例）

    private func mainContent(width W: CGFloat, safeHeight: CGFloat, insets: EdgeInsets) -> some View {
        // 窄屏左右留白 24pt（同 Aloha inset=24），大屏收窄边距至 32pt 上限
        let inset: CGFloat = W < 600 ? 24 : min(32, W * 0.04)
        let contentW = max(0, min(W - inset * 2, 960))
        // 顶部把手预留 44pt 安全距离，底部留 10pt
        let usableH = max(360, safeHeight - 44 - 10)
        // 其余固定块（标题行 62 + 进度区 78 + 控制行 84 + 底栏 54 + 弹性间距至少 52）≈ 330pt
        let coverSide = min(contentW, max(148, usableH - 340))
        let book = player.book

        return VStack(spacing: 0) {
            Spacer(minLength: 10)

            coverView(side: coverSide)

            Spacer(minLength: 22)

            headerRow(width: contentW, book: book)
                .frame(height: 62)

            Spacer(minLength: 14)

            progressBlock(width: contentW)
                .frame(height: 78, alignment: .top)

            Spacer(minLength: 8)

            transportRow()
                .frame(height: 84)

            Spacer(minLength: 8)

            bottomFunctionBar(width: contentW, book: book)
                .frame(height: 50)
        }
        .frame(width: contentW, height: usableH, alignment: .top)
        .padding(.top, insets.top + 44)
        .frame(width: W, height: insets.top + safeHeight + insets.bottom, alignment: .top)
    }

    private func coverView(side: CGFloat) -> some View {
        Color.clear
            .frame(width: side, height: side)
            .overlay {
                CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 14, sourceId: player.book?.sourceId)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.38), radius: 18, x: 0, y: 12)
            .scaleEffect(player.isPlaying ? 1.0 : 0.94)
            .animation(.spring(response: 0.5, dampingFraction: 0.74), value: player.isPlaying)
            .frame(width: side, height: side)
    }

    private var playbackTitle: String {
        if let ep = player.currentEpisode, !ep.title.isEmpty { return ep.title }
        return player.book?.title ?? "未在播放"
    }

    private var playbackSubtitle: String {
        if let book = player.book {
            if let artist = book.artist, !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return artist
            }
            return book.title
        }
        return "随心听书"
    }

    private func headerRow(width: CGFloat, book: Book?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(playbackTitle)
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(playbackSubtitle)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.56))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(1)

            // 红心位置改为「加入书架」：未入书架为线框书签，入书架后实心强调色
            if let book = book {
                Button {
                    let wasOn = library.isOnShelf(book)
                    library.toggleShelf(book)
                    toastMessage = wasOn ? "已移出书架" : "已加入书架"
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    let onShelf = library.isOnShelf(book)
                    Image(systemName: onShelf ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(onShelf ? settings.accentColor : Color.white.opacity(0.88))
                        .frame(width: 38, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(library.isOnShelf(book) ? "移出书架" : "加入书架")

                moreMenu()
            }
        }
        .frame(width: width)
    }

    private func moreMenu() -> some View {
        Menu {
            Button {
                showSleepSheet = true
            } label: {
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

    // MARK: - 进度条与状态行（同 Aloha 粗胶囊无大圆头 + 左时间/右剩余 + 下方状态文案）

    private var progressValue: Double {
        if draggingProgress { return dragTime }
        return player.currentTime
    }

    private func progressBlock(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                let dur = player.duration > 0 ? player.duration : 1
                let ratio = min(1, max(0, progressValue / dur))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 5)
                    Capsule().fill(Color.white.opacity(0.94))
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
            .frame(height: 28)
            .padding(.top, 0)

            HStack {
                Text(timeString(progressValue))
                Spacer()
                Text(player.duration > 0 ? "-" + timeString(max(0, player.duration - progressValue)) : "--:--")
            }
            .font(.system(size: 14))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(0.66))

            Text(statusText)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.48))
                .lineLimit(1)
                .padding(.top, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
    }

    private var statusText: String {
        if let err = player.errorMessage, !err.isEmpty {
            return "加载受阻，点中间重试：\(err)"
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

    // MARK: - 三键主控行（上一集 / 大号白色播放暂停或加载转圈 / 下一集）

    private func transportRow() -> some View {
        HStack {
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("上一集")

            Spacer()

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

            Spacer()

            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("下一集")

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - 底部五功能键（模式 / 倍速 / 片头尾 / 书签 / 节目列表）

    private func bottomFunctionBar(width: CGFloat, book: Book?) -> some View {
        let settingsNow = book.map { library.settings(for: $0.id) } ?? BookPlaybackSettings()
        let skipActive = settingsNow.skipIntroEnabled || settingsNow.skipOutroEnabled
        let mode = settingsNow.playMode

        return HStack {
            Spacer()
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
                Image(systemName: mode.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 32)
                    .background(Capsule().fill(mode != .sequential ? Color.white.opacity(0.20) : Color.clear))
                    .frame(width: 56, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("播放模式，当前\(mode.title)")

            Spacer()
            // 2. 倍数播放：0.5x / 1.0x / 1.5x / 2.0x / 2.5x / 3.0x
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
                Text(speedLabel(player.rate))
                    .font(.system(size: 14, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white.opacity(player.rate != 1.0 ? 0.24 : 0.13)))
                    .frame(minWidth: 56, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("倍速播放，当前\(speedLabel(player.rate))")

            Spacer()
            // 3. 跳过片头片尾（自定义跳过秒数）
            Button {
                showSkipSheet = true
            } label: {
                Image(systemName: "forward.frame")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 32)
                    .background(Capsule().fill(skipActive ? Color.white.opacity(0.22) : Color.clear))
                    .frame(width: 56, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跳过片头片尾")

            Spacer()
            // 4. 添加书签
            Button { addCurrentBookmark() } label: {
                Image(systemName: bookmarkFlash ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(bookmarkFlash ? settings.accentColor : Color.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { addCurrentBookmark() } label: { Label("添加当前位置书签", systemImage: "bookmark") }
                Button { showBookmarksSheet = true } label: { Label("查看书签列表", systemImage: "list.bullet.rectangle") }
            }
            .accessibilityLabel("添加书签")

            Spacer()
            // 5. 节目列表
            Button {
                withAnimation(.easeInOut(duration: 0.28)) { showQueue = true }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 32)
                    .background(Capsule().fill(showQueue ? Color.white.opacity(0.24) : Color.clear))
                    .frame(width: 56, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("节目列表")

            Spacer()
        }
        .frame(width: width, height: 50)
    }

    // MARK: - 节目列表（封面模糊全屏背景，无上下白条）

    private func queueOverlay(width: CGFloat, height: CGFloat, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(0.38)

            VStack(spacing: 0) {
                // 顶部把手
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
                .padding(.top, 2)

                // 当前播放摘要（对应 Aloha 面板紧凑头）
                if let book = player.book {
                    HStack(spacing: 12) {
                        CoverImage(url: book.coverUrl ?? "", cornerRadius: 10, sourceId: book.sourceId)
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
                    .padding(.top, 4)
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
                                            Text("\(ep.title.isEmpty ? "" : "第 \(idx + 1) 集 · ")\(player.book?.title ?? "")")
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

    // MARK: - 背景（封面模糊晕染 + 上下暗角渐变，全画布铺满）

    private func playerBackground(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.20, green: 0.16, blue: 0.14), Color(red: 0.07, green: 0.07, blue: 0.09)],
                           startPoint: .top, endPoint: .bottom)
            CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 0, sourceId: player.book?.sourceId)
                .frame(width: width * 1.3, height: height * 1.3)
                .scaleEffect(1.5)
                .blur(radius: 70)
                .saturation(1.45)
                .opacity(0.88)
            LinearGradient(stops: [
                .init(color: Color.black.opacity(0.18), location: 0),
                .init(color: Color.black.opacity(0.28), location: 0.45),
                .init(color: Color.black.opacity(0.62), location: 1)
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