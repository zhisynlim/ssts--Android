import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var dragTime: Double?
    @State private var showChapters = false
    @State private var showSleep = false
    @State private var showSkipOptions = false
    @State private var showBookmarks = false
    @State private var toastMessage: String?

    private let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let horizontalPad: CGFloat = 24
            let contentWidth = w - horizontalPad * 2
            let isCompact = h < 660
            let coverSide = min(contentWidth - 24, max(180, h * (isCompact ? 0.31 : 0.35)))
            let toolSpacing: CGFloat = 8
            let toolWidth = max(48, floor((contentWidth - 4 * toolSpacing) / 5))

            ZStack(alignment: .bottom) {
                background(width: w, height: h)

                if h < 620 {
                    ScrollView(.vertical, showsIndicators: false) {
                        column(width: w, contentWidth: contentWidth, isCompact: true, coverSide: coverSide, toolWidth: toolWidth, toolSpacing: toolSpacing)
                            .frame(width: w)
                            .padding(.bottom, 16)
                    }
                    .frame(width: w, height: h)
                } else {
                    column(width: w, contentWidth: contentWidth, isCompact: h < 660, coverSide: coverSide, toolWidth: toolWidth, toolSpacing: toolSpacing)
                        .frame(width: w, height: h)
                }

                if let error = player.errorMessage {
                    errorBanner(error, width: w - 40)
                        .frame(width: w, alignment: .center)
                        .padding(.bottom, 110)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .animation(.easeInOut(duration: 0.25), value: player.errorMessage)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .toast($toastMessage)
        .sheet(isPresented: $showChapters) {
            ChaptersSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showSleep) {
            SleepTimerSheet()
                .environmentObject(player)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showSkipOptions) {
            SkipOptionsSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarksSheet()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(settings)
        }
    }

    @ViewBuilder
    private func column(width: CGFloat, contentWidth: CGFloat, isCompact: Bool, coverSide: CGFloat, toolWidth: CGFloat, toolSpacing: CGFloat) -> some View {
        VStack(spacing: 0) {
                    topBar(contentWidth: contentWidth)
                        .padding(.top, 4)

                    Spacer(minLength: 8)

                    coverArea(side: coverSide)
                        .frame(width: contentWidth, height: coverSide + 12)

                    infoArea(width: contentWidth)
                        .padding(.top, isCompact ? 12 : 20)

                    statusLine(width: contentWidth)
                        .padding(.top, 6)

                    sliderArea(width: contentWidth)
                        .padding(.top, isCompact ? 4 : 10)

                    controlsRow(width: contentWidth)
                        .padding(.top, isCompact ? 8 : 14)

                    bottomRow(contentWidth: contentWidth, itemWidth: toolWidth, spacing: toolSpacing)
                        .padding(.top, isCompact ? 12 : 18)

                    Spacer(minLength: 8)
                }

    }

    // MARK: - 背景

    private func background(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.14, green: 0.14, blue: 0.18), Color(red: 0.04, green: 0.04, blue: 0.07)],
                           startPoint: .top, endPoint: .bottom)
            if let urlString = player.book?.coverUrl, !urlString.isEmpty, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill().blur(radius: 70).opacity(0.55)
                    }
                }
            }
            LinearGradient(colors: [Color.black.opacity(0.18), Color.black.opacity(0.30), Color.black.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: width, height: height)
        .clipped()
        .ignoresSafeArea()
    }

    // MARK: - 顶栏

    private func topBar(contentWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            GlassCircleButton(systemImage: "chevron.down", size: 40, iconSize: 15, tint: .white) {
                dismiss()
            }
            .frame(width: 40, height: 40)

            VStack(spacing: 3) {
                Text(player.book?.sourceName ?? "正在播放")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(player.book?.title ?? "")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)

            GlassCircleButton(systemImage: "list.bullet", size: 40, iconSize: 15, tint: .white) {
                showChapters = true
            }
            .frame(width: 40, height: 40)
        }
        .frame(width: contentWidth, height: 44)
    }

    // MARK: - 封面

    private func coverArea(side: CGFloat) -> some View {
        CoverImage(url: player.book?.coverUrl ?? "", cornerRadius: 24)
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.42), radius: 24, x: 0, y: 14)
            .scaleEffect(player.isPlaying ? 1.0 : 0.96)
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: player.isPlaying)
            .frame(width: side, height: side, alignment: .center)
    }

    // MARK: - 标题信息

    private var metaLine: String {
        var parts: [String] = []
        if !player.episodes.isEmpty {
            parts.append("第 \(player.index + 1) / \(player.episodes.count) 集")
        }
        if let artist = player.book?.artist, !artist.isEmpty {
            parts.append("演播 \(artist)")
        } else if let author = player.book?.author, !author.isEmpty {
            parts.append(author)
        }
        return parts.joined(separator: " · ")
    }

    private func infoArea(width: CGFloat) -> some View {
        VStack(spacing: 7) {
            Text(player.currentEpisode?.title ?? "未选择章节")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: width, alignment: .center)

            Text(metaLine.isEmpty ? "随心听书" : metaLine)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: width, alignment: .center)
        }
        .frame(width: width, alignment: .center)
    }

    private func statusLine(width: CGFloat) -> some View {
        ZStack {
            if player.isLoading && !player.loadingStage.isEmpty {
                Text(player.loadingStage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: 18)
        .animation(.easeInOut(duration: 0.2), value: player.loadingStage)
    }

    // MARK: - 进度条

    private var displayedTime: Double {
        dragTime ?? player.currentTime
    }

    private func sliderArea(width: CGFloat) -> some View {
        VStack(spacing: 2) {
            GeometryReader { proxy in
                let barWidth = proxy.size.width
                let total = max(player.duration, 0.001)
                let value = min(max(0, displayedTime), total)
                let fraction = player.duration > 0 ? min(1, max(0, value / total)) : 0
                let thumbSize: CGFloat = dragTime != nil ? 18 : 12
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.20))
                        .frame(width: barWidth, height: 6)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(6, barWidth * fraction), height: 6)
                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 1)
                        .offset(x: max(0, min(barWidth - thumbSize, barWidth * fraction - thumbSize / 2)))
                }
                .frame(width: barWidth, height: 30, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard player.duration > 0, barWidth > 0 else { return }
                            let f = min(1, max(0, value.location.x / barWidth))
                            dragTime = f * player.duration
                        }
                        .onEnded { value in
                            guard player.duration > 0, barWidth > 0 else {
                                dragTime = nil
                                return
                            }
                            let f = min(1, max(0, value.location.x / barWidth))
                            dragTime = nil
                            player.seek(to: f * player.duration)
                        }
                )
            }
            .frame(width: width, height: 30)

            HStack(spacing: 0) {
                Text(TimeFormat.clock(displayedTime))
                    .frame(width: 110, alignment: .leading)
                Spacer(minLength: 0)
                Text(player.duration > 0 ? "-" + TimeFormat.clock(max(0, player.duration - displayedTime)) : TimeFormat.clock(player.duration))
                    .frame(width: 110, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.74))
            .frame(width: width, height: 18)
        }
        .frame(width: width)
    }

    // MARK: - 播放控制

    private func controlsRow(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button {
                player.cyclePlayMode()
                toastMessage = player.currentBookSettings.playMode.title
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: player.currentBookSettings.playMode.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(height: 22)
                    Text(player.currentBookSettings.playMode.title)
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.86))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                player.skip(by: -settings.seekBackward)
            } label: {
                skipLabel(prefix: "gobackward", seconds: settings.seekBackward)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                player.toggle()
            } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(1.15)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 74, height: 74)
                .compatGlass(in: Circle(), interactive: true)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                player.skip(by: settings.seekForward)
            } label: {
                skipLabel(prefix: "goforward", seconds: settings.seekForward)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                player.next()
                toastMessage = "下一集"
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .frame(width: width, height: 82)
    }

    private func skipLabel(prefix: String, seconds: Double) -> some View {
        let supported: [Int] = [10, 15, 30, 45, 60, 75, 90]
        let s = Int(seconds)
        let symbol = supported.contains(s) ? "\(prefix).\(s)" : prefix
        return VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 25, weight: .semibold))
            if !supported.contains(s) {
                Text("\(s) 秒")
                    .font(.system(size: 9, weight: .semibold))
            }
        }
        .foregroundStyle(.white.opacity(0.92))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: - 底部功能

    private func bottomRow(contentWidth: CGFloat, itemWidth: CGFloat, spacing: CGFloat) -> some View {
        CompatGlassGroup(spacing: spacing) {
            HStack(spacing: spacing) {
                Menu {
                    ForEach(speedOptions, id: \.self) { speed in
                        Button {
                            player.setRate(speed)
                            toastMessage = "倍速 \(speedText(speed))"
                        } label: {
                            if abs(player.rate - speed) < 0.001 {
                                Label(speedText(speed), systemImage: "checkmark")
                            } else {
                                Text(speedText(speed))
                            }
                        }
                    }
                } label: {
                    toolLabel(icon: "speedometer", text: speedText(player.rate), active: abs(player.rate - 1.0) > 0.001, width: itemWidth)
                }
                .buttonStyle(.plain)
                .frame(width: itemWidth, height: 56)

                Button {
                    showSleep = true
                } label: {
                    toolLabel(icon: "moon.zzz.fill", text: sleepTitle, active: player.sleepMode != .off, width: itemWidth)
                }
                .buttonStyle(.plain)
                .frame(width: itemWidth, height: 56)

                Button {
                    addBookmark()
                } label: {
                    toolLabel(icon: "bookmark.fill", text: "加书签", active: false, width: itemWidth)
                }
                .buttonStyle(.plain)
                .frame(width: itemWidth, height: 56)

                Button {
                    showBookmarks = true
                } label: {
                    toolLabel(icon: "bookmark", text: "书签", active: false, width: itemWidth)
                }
                .buttonStyle(.plain)
                .frame(width: itemWidth, height: 56)

                Button {
                    showSkipOptions = true
                } label: {
                    toolLabel(icon: "scissors", text: "片头尾", active: skipOptionsActive, width: itemWidth)
                }
                .buttonStyle(.plain)
                .frame(width: itemWidth, height: 56)
            }
        }
        .frame(width: contentWidth, height: 56)
    }

    private var skipOptionsActive: Bool {
        let s = player.currentBookSettings
        return s.skipIntroEnabled || s.skipOutroEnabled
    }

    private var sleepTitle: String {
        switch player.sleepMode {
        case .off: return "定时"
        case .minutes: return TimeFormat.clock(Double(player.sleepRemaining))
        case .endOfEpisode: return "本集完"
        case .episodes: return "剩\(player.sleepRemaining)集"
        }
    }

    private func speedText(_ speed: Double) -> String {
        if speed == speed.rounded() { return String(format: "%.0fx", speed) }
        return String(format: "%.2gx", speed)
    }

    private func toolLabel(icon: String, text: String, active: Bool, width: CGFloat) -> some View {
        let color: Color = active ? settings.accentColor : Color.white.opacity(0.9)
        return VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(height: 17)
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(color)
        .frame(width: width, height: 56)
        .compatGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func errorBanner(_ message: String, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .lineLimit(2)
                .layoutPriority(1)
            Spacer(minLength: 4)
            Button("重试") {
                player.retry()
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: width)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 加书签

    private func addBookmark() {
        guard let book = player.book, let episode = player.currentEpisode else { return }
        _ = library.addBookmark(book: book, episode: episode, position: player.currentTime, note: "")
        toastMessage = "已在 \(TimeFormat.clock(player.currentTime)) 添加书签"
    }
}

// MARK: - 章节列表弹窗

struct ChaptersSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全部章节")
                        .font(.system(size: 20, weight: .bold))
                    Text("\(player.book?.title ?? "") · 共 \(player.episodes.count) 集")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                GlassCircleButton(systemImage: "xmark", size: 36, iconSize: 14) { dismiss() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(player.episodes.enumerated()), id: \.element.id) { idx, episode in
                            Button {
                                player.selectEpisode(at: idx)
                                dismiss()
                            } label: {
                                EpisodeRow(index: idx,
                                           episode: episode,
                                           progress: library.progress(bookId: player.book?.id ?? "", episodeUrl: episode.url),
                                           isCurrent: idx == player.index)
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                            Rectangle()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 0.5)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    guard player.index > 0 else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        proxy.scrollTo(player.index, anchor: .center)
                    }
                }
            }
        }
        .presentationDetents([.large])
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