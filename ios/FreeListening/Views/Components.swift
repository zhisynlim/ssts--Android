import SwiftUI

// MARK: - 封面

final class CoverImageLoader: ObservableObject {
    @Published var image: UIImage?
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 400
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private var currentKey = ""
    private var task: URLSessionDataTask?

    deinit { task?.cancel() }

    func load(url urlString: String, sourceId: String? = nil) {
        guard urlString != currentKey || image == nil else { return }
        currentKey = urlString
        task?.cancel()
        image = nil
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return }

        if let cached = Self.cache.object(forKey: urlString as NSString) {
            self.image = cached
            return
        }

        let finishFetch: ([String: String]) -> Void = { [weak self] extraHeaders in
            guard let self = self, self.currentKey == urlString else { return }
            var req = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 12)
            req.setValue(PluginRuntime.mobileUA(), forHTTPHeaderField: "User-Agent")
            // 常见防盗链默认 Referer：B 站图床必须带 bilibili.com Referer，否则 403
            if urlString.contains("hdslb.com") {
                req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            } else if let sid = sourceId, let base = PluginManager.shared.source(id: sid)?.url, !base.isEmpty {
                req.setValue(base, forHTTPHeaderField: "Referer")
            }
            for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
            if req.value(forHTTPHeaderField: "Cookie") == nil,
               let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
                req.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            }
            self.task = URLSession.shared.dataTask(with: req) { data, _, _ in
                guard let data = data, let img = UIImage(data: data) else { return }
                Self.cache.setObject(img, forKey: urlString as NSString, cost: data.count)
                DispatchQueue.main.async {
                    guard self.currentKey == urlString else { return }
                    self.image = img
                }
            }
            self.task?.resume()
        }

        if let sid = sourceId, !sid.isEmpty {
            PluginManager.shared.coverHeaders(sourceId: sid, coverUrl: urlString, completion: finishFetch)
        } else {
            finishFetch([:])
        }
    }
}

struct CoverImage: View {
    let url: String
    var cornerRadius: CGFloat = 16
    var sourceId: String? = nil

    @StateObject private var loader = CoverImageLoader()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .overlay {
                ZStack {
                    placeholder
                    if let img = loader.image {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 0.5))
            .clipped()
            .onAppear { loader.load(url: url, sourceId: sourceId) }
            .onChange(of: url) { newValue in loader.load(url: newValue, sourceId: sourceId) }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.84, green: 0.87, blue: 0.94), Color(red: 0.70, green: 0.75, blue: 0.87)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "headphones")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}

// MARK: - 标题与空状态

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct PageHeader: View {
    let title: String
    var subtitle: String? = nil
    var onBack: (() -> Void)? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let onBack = onBack {
                GlassCircleButton(systemImage: "chevron.left", action: onBack)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                    .lineLimit(1)
                if let subtitle = subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let trailing = trailing {
                trailing
            }
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.7))
            Text(title)
                .font(.system(size: 17, weight: .semibold))
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
    }
}

// MARK: - 进度条

struct ProgressBarView: View {
    let fraction: Double
    var height: CGFloat = 3
    var tint: Color = .accentColor

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(tint)
                    .frame(width: max(0, min(1, fraction)) * proxy.size.width)
            }
        }
        .frame(height: height)
    }
}

// MARK: - 提示气泡

struct ToastBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .compatGlass(in: Capsule())
            .padding(.horizontal, 24)
    }
}

struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message = message {
                ToastBanner(message: message)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { self.message = nil }
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                            if self.message == message { self.message = nil }
                        }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        modifier(ToastModifier(message: message))
    }
}

// MARK: - 章节行

struct EpisodeRow: View {
    let index: Int
    let episode: Episode
    let progress: EpisodeProgress?
    let isCurrent: Bool
    var showProgress: Bool = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if isCurrent {
                    Circle().fill(Color.accentColor.opacity(0.16))
                }
                Text("\(index + 1)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 5) {
                Text(episode.title)
                    .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if showProgress, let progress = progress, progress.position > 1 {
                    HStack(spacing: 8) {
                        ProgressBarView(fraction: progress.fraction, height: 2.5, tint: isCurrent ? Color.accentColor : Color.secondary.opacity(0.7))
                            .frame(width: 120)
                        Text(progress.fraction >= 0.995 ? "已听完" : "听到 \(TimeFormat.clock(progress.position))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if episode.live {
                TagChip(text: "直播", color: .red)
            }
            if isCurrent {
                Image(systemName: "waveform")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}