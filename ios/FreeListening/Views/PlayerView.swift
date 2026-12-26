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

    var body: some View {
        let s = library.settings(for: bookId)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("跳过片头片尾")
                        .font(.system(size: 20, weight: .bold))
                    Spacer()
                    GlassCircleButton(systemImage: "xmark", size: 36, iconSize: 14) { dismiss() }
                }
                Text("对《\(player.book?.title ?? "")》生效，每本书单独保存。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("跳过片头")
                                .font(.system(size: 15, weight: .semibold))
                            Text("从每集开头直接跳到设定时间之后")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { library.settings(for: bookId).skipIntroEnabled }, set: { v in
                            library.updateSettings(bookId: bookId) { $0.skipIntroEnabled = v }
                        }))
                        .labelsHidden()
                        .tint(settings.accentColor)
                    }
                    Stepper(value: Binding(get: { library.settings(for: bookId).introSeconds }, set: { v in
                        library.updateSettings(bookId: bookId) { $0.introSeconds = v }
                    }), in: 0...900, step: 5) {
                        Text("片头时长：\(Int(s.introSeconds)) 秒")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .opacity(s.skipIntroEnabled ? 1 : 0.5)
                }
                .padding(14)
                .compatGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("跳过片尾")
                                .font(.system(size: 15, weight: .semibold))
                            Text("播到还剩设定时间时直接进入下一集")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { library.settings(for: bookId).skipOutroEnabled }, set: { v in
                            library.updateSettings(bookId: bookId) { $0.skipOutroEnabled = v }
                        }))
                        .labelsHidden()
                        .tint(settings.accentColor)
                    }
                    Stepper(value: Binding(get: { library.settings(for: bookId).outroSeconds }, set: { v in
                        library.updateSettings(bookId: bookId) { $0.outroSeconds = v }
                    }), in: 0...900, step: 5) {
                        Text("片尾时长：\(Int(s.outroSeconds)) 秒")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .opacity(s.skipOutroEnabled ? 1 : 0.5)
                }
                .padding(14)
                .compatGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.height(470), .large])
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