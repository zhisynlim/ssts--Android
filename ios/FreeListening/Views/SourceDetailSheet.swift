import SwiftUI
import WebKit

struct SourceGroupAssignSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore
    let groupName: String
    @State private var keyword = ""

    private var filteredSources: [SourceDescriptor] {
        if keyword.trimmingCharacters(in: .whitespaces).isEmpty { return plugins.sources }
        let k = keyword.trimmingCharacters(in: .whitespaces)
        return plugins.sources.filter { $0.name.localizedCaseInsensitiveContains(k) || $0.desc.localizedCaseInsensitiveContains(k) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("勾选要放进「\(groupName)」分组的听书源（可多选，立即生效）") {
                    ForEach(filteredSources) { source in
                        let inGroup = plugins.sourceGroupName(source) == groupName
                        Button {
                            if inGroup {
                                plugins.setSourceGroup(sourceId: source.id, group: "")
                            } else {
                                plugins.setSourceGroup(sourceId: source.id, group: groupName)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: inGroup ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(inGroup ? settings.accentColor : Color.secondary.opacity(0.4))
                                    .font(.system(size: 20))
                                Text(source.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(source.group)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $keyword, prompt: "搜索源名称")
            .navigationTitle("管理分组「\(groupName)」")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct SourceDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore
    let source: SourceDescriptor

    @State private var showLoginWeb = false
    @State private var loginStatusText = ""
    @State private var checkingLogin = false

    private var liveSource: SourceDescriptor {
        plugins.source(id: source.id) ?? source
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(settings.accentColor.opacity(0.13))
                                .frame(width: 50, height: 50)
                            Text(String(liveSource.name.prefix(1)))
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(settings.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(liveSource.name)
                                .font(.system(size: 18, weight: .bold))
                            Text("所属插件：\(liveSource.pluginName) · \(plugins.sourceGroupName(liveSource))")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { plugins.enabledSourceIds.contains(liveSource.id) }, set: { v in
                            plugins.setSource(liveSource.id, enabled: v)
                        }))
                        .labelsHidden()
                        .tint(settings.accentColor)
                    }
                }

                if !liveSource.desc.isEmpty {
                    Section("源说明") {
                        Text(liveSource.desc)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }

                Section("分组与能力") {
                    HStack {
                        Text("所在分组")
                        Spacer()
                        Menu {
                            ForEach(plugins.customSourceGroups, id: \.self) { g in
                                Button(g) { plugins.setSourceGroup(sourceId: liveSource.id, group: g) }
                            }
                            Button("默认分组（\(liveSource.group)）") {
                                plugins.setSourceGroup(sourceId: liveSource.id, group: "")
                            }
                        } label: {
                            Text(plugins.sourceGroupName(liveSource))
                                .foregroundStyle(settings.accentColor)
                        }
                    }
                    HStack {
                        Text("支持能力")
                        Spacer()
                        Text(capabilities)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }

                if liveSource.hasLogin || !liveSource.loginUrl.isEmpty {
                    Section("账号登录") {
                        Text("部分听书源需要登录后才能正常播放音频或查看个人收藏。登录网页关闭后，Cookie 会自动同步给播放器。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button {
                            showLoginWeb = true
                        } label: {
                            Label("打开网页登录 \(liveSource.name)", systemImage: "person.badge.key.fill")
                                .foregroundStyle(settings.accentColor)
                        }
                        Button {
                            checkLoginState()
                        } label: {
                            HStack {
                                Label(checkingLogin ? "正在检查…" : "检查当前登录状态", systemImage: "checkmark.shield")
                                if checkingLogin {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(checkingLogin)
                        if !loginStatusText.isEmpty {
                            Text(loginStatusText)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(settings.accentColor)
                        }
                    }
                }
            }
            .navigationTitle(liveSource.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showLoginWeb, onDismiss: { checkLoginState() }) {
                WebLoginSheet(urlString: liveSource.loginUrl, desktop: liveSource.loginDesktop, sourceName: liveSource.name)
            }
        }
    }

    private var capabilities: String {
        var arr: [String] = []
        if liveSource.hasSearch { arr.append("搜索") }
        if liveSource.hasCategory { arr.append("发现") }
        if liveSource.hasAudio { arr.append("音频解析") }
        return arr.joined(separator: " · ")
    }

    private func checkLoginState() {
        guard liveSource.hasLogin || !liveSource.loginUrl.isEmpty else { return }
        checkingLogin = true
        plugins.checkLogin(sourceId: liveSource.id) { result in
            checkingLogin = false
            switch result {
            case .success(let name):
                loginStatusText = "已登录：\(name)"
            case .failure(let error):
                loginStatusText = "状态：\(error.localizedDescription)"
            }
        }
    }
}

struct WebLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    let urlString: String
    let desktop: Bool
    let sourceName: String

    @State private var webRef: WKWebView?

    var body: some View {
        NavigationStack {
            WebViewHolder(urlString: urlString, desktop: desktop, webRef: $webRef)
                .navigationTitle("登录 \(sourceName)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("完成") {
                            syncCookies()
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("重载") {
                            if let url = URL(string: urlString) {
                                webRef?.load(URLRequest(url: url))
                            }
                        }
                    }
                }
        }
    }

    private func syncCookies() {
        guard let dataStore = webRef?.configuration.websiteDataStore else { return }
        dataStore.httpCookieStore.getAllCookies { cookies in
            for c in cookies {
                HTTPCookieStorage.shared.setCookie(c)
            }
        }
    }
}

private struct WebViewHolder: UIViewRepresentable {
    let urlString: String
    let desktop: Bool
    @Binding var webRef: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        let web = WKWebView(frame: .zero, configuration: config)
        if desktop { web.customUserAgent = SettingsStore.shared.desktopUA }
        if let url = URL(string: urlString) {
            web.load(URLRequest(url: url))
        }
        DispatchQueue.main.async { webRef = web }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
