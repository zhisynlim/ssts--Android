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
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 20
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 160 * 1024 * 1024)
        return URLSession(configuration: cfg)
    }()

    private var currentKey = ""
    private var token = UUID()
    private var task: URLSessionDataTask?

    deinit { task?.cancel() }

    private static func sourceBaseURL(_ sourceId: String?) -> String {
        guard let sid = sourceId, !sid.isEmpty, let base = PluginManager.shared.source(id: sid)?.url else { return "" }
        return base
    }

    private static func normalize(_ raw: String, sourceId: String?) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&amp;", with: "&")
        if s.isEmpty { return "" }
        if s.hasPrefix("//") { s = "https:" + s }
        if s.hasPrefix("/") && !s.hasPrefix("//") {
            let base = sourceBaseURL(sourceId)
            if let comp = URLComponents(string: base), let scheme = comp.scheme, let host = comp.host {
                s = "\(scheme)://\(host)\(s)"
            }
        } else if !s.contains("://") {
            let base = sourceBaseURL(sourceId)
            if let resolved = URL(string: s, relativeTo: URL(string: base))?.absoluteURL.absoluteString {
                s = resolved
            }
        }
        if s.hasPrefix("http://") && s.contains("hdslb.com") {
            s = "https://" + s.dropFirst("http://".count)
        }
        if let u = URL(string: s) { return u.absoluteString }
        // 含未转义字符时做一次编码兜底
        if let enc = s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed), let u = URL(string: enc) {
            return u.absoluteString
        }
        return s
    }

    private static func candidateURLs(_ raw: String, sourceId: String?) -> [String] {
        let n = normalize(raw, sourceId: sourceId)
        guard !n.isEmpty else { return [] }
        var arr = [n]
        // B站带 @ 尺寸/webp 后缀时，补一个去后缀的原图兜底地址
        if n.contains("hdslb.com"), let r = n.range(of: "@") {
            let stripped = String(n[n.startIndex..<r.lowerBound])
            if stripped != n { arr.append(stripped) }
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") && !arr.contains(trimmed) { arr.append(trimmed) }
        return arr
    }

    private static func headers(for urlString: String, sourceId: String?, extra: [String: String] = [:]) -> [String: String] {
        var headers: [String: String] = [:]
        headers["User-Agent"] = PluginRuntime.mobileUA()
        if urlString.contains("hdslb.com") {
            headers["Referer"] = "https://www.bilibili.com/"
        } else {
            let base = sourceBaseURL(sourceId)
            if !base.isEmpty { headers["Referer"] = base }
        }
        if let url = URL(string: urlString), let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
            headers["Cookie"] = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        }
        for (k, v) in extra { headers[k] = v }
        return headers
    }

    func load(url urlString: String, sourceId: String? = nil) {
        let key = urlString + "|" + (sourceId ?? "")
        guard key != currentKey || image == nil else { return }
        currentKey = key
        task?.cancel()
        image = nil
        let myToken = UUID()
        token = myToken
        let candidates = Self.candidateURLs(urlString, sourceId: sourceId)
        guard !candidates.isEmpty else { return }

        if let cached = Self.cache.object(forKey: key as NSString) {
            image = cached
            return
        }
        fetchNext(candidates, index: 0, cacheKey: key, rawKey: urlString, sourceId: sourceId, extraHeaders: [:], usedPluginHeaders: false, token: myToken)
    }

    private func fetchNext(_ urls: [String], index: Int, cacheKey: String, rawKey: String, sourceId: String?,
                           extraHeaders: [String: String], usedPluginHeaders: Bool, token myToken: UUID) {
        guard token == myToken, index < urls.count, let url = URL(string: urls[index]) else { return }
        var req = URLRequest(url: url, timeoutInterval: 14)
        for (k, v) in Self.headers(for: urls[index], sourceId: sourceId, extra: extraHeaders) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        task = Self.session.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self = self else { return }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let data = data, (200..<300).contains(status), let img = UIImage(data: data), !img.size.width.isZero {
                Self.cache.setObject(img, forKey: cacheKey as NSString, cost: data.count)
                DispatchQueue.main.async {
                    guard self.token == myToken else { return }
                    self.image = img
                }
                return
            }
            // 1) 先试下一个候选地址（例如去掉 B站 @ 后缀）
            if index + 1 < urls.count {
                self.fetchNext(urls, index: index + 1, cacheKey: cacheKey, rawKey: rawKey, sourceId: sourceId,
                               extraHeaders: extraHeaders, usedPluginHeaders: usedPluginHeaders, token: myToken)
                return
            }
            // 2) 直接请求失败时，才异步向插件询问自定义防盗链头重试一次（不阻塞首次展示）
            if !usedPluginHeaders, let sid = sourceId, !sid.isEmpty {
                DispatchQueue.main.async {
                    guard self.token == myToken else { return }
                    PluginManager.shared.coverHeaders(sourceId: sid, coverUrl: urls[index]) { [weak self] extra in
                        guard let self = self, self.token == myToken, self.image == nil, !extra.isEmpty else { return }
                        self.fetchNext(urls, index: 0, cacheKey: cacheKey, rawKey: rawKey, sourceId: sourceId,
                                       extraHeaders: extra, usedPluginHeaders: true, token: myToken)
                    }
                }
            }
        }
        task?.resume()
    }
}

struct CoverImage: View {
    let url: String
    var cornerRadius: CGFloat = 16
    var sourceId: String? = nil
    var darkPlaceholder: Bool = false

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
            .clipped()
            .onAppear { loader.load(url: url, sourceId: sourceId) }
            .onChange(of: url) { newValue in loader.load(url: newValue, sourceId: sourceId) }
    }

    private var placeholder: some View {
        ZStack {
            if darkPlaceholder {
                LinearGradient(colors: [Color(red: 0.23, green: 0.22, blue: 0.21), Color(red: 0.12, green: 0.12, blue: 0.14)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [Color(red: 0.84, green: 0.87, blue: 0.94), Color(red: 0.70, green: 0.75, blue: 0.87)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Image(systemName: "headphones")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(darkPlaceholder ? Color.white.opacity(0.35) : Color.white.opacity(0.85))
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