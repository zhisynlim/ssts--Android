import SwiftUI
import UniformTypeIdentifiers

struct PluginsView: View {
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore

    @State private var showImportSheet = false
    @State private var showFileImporter = false
    @State private var showLogs = false
    @State private var busy = false
    @State private var toastMessage: String?
    @State private var pendingUninstall: InstalledPlugin?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    actionRow
                    if busy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在安装插件…")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    if plugins.plugins.isEmpty {
                        emptyState
                    } else {
                        ForEach(plugins.plugins) { plugin in
                            pluginCard(plugin)
                        }
                    }
                    recommendedCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 170)
            }
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
            .toast($toastMessage)
            .sheet(isPresented: $showImportSheet) {
                ImportPluginSheet { url in
                    installFromURL(url)
                }
                .environmentObject(settings)
            }
            .sheet(isPresented: $showLogs) {
                PluginLogsSheet()
                    .environmentObject(plugins)
                    .environmentObject(settings)
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.zip]) { result in
                handleFilePick(result)
            }
            .confirmationDialog("确定卸载这个插件吗？",
                                isPresented: Binding(get: { pendingUninstall != nil },
                                                     set: { if !$0 { pendingUninstall = nil } }),
                                titleVisibility: .visible) {
                Button("卸载", role: .destructive) {
                    if let plugin = pendingUninstall {
                        plugins.uninstall(plugin)
                        toastMessage = "已卸载「\(plugin.name)」"
                    }
                    pendingUninstall = nil
                }
                Button("取消", role: .cancel) { pendingUninstall = nil }
            } message: {
                Text(pendingUninstall?.name ?? "")
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("插件")
                .font(.system(size: 34, weight: .heavy))
            Text(plugins.plugins.isEmpty ? "安装听书源插件后即可搜索、发现和播放" : "已安装 \(plugins.plugins.count) 个插件 · \(plugins.sources.count) 个听书源 · \(plugins.enabledSourceIds.count) 个已启用")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                GlassCapsuleButton(title: "从网址安装", systemImage: "link", tint: settings.accentColor, filled: true) {
                    showImportSheet = true
                }
                GlassCapsuleButton(title: "从文件安装", systemImage: "folder") {
                    showFileImporter = true
                }
                GlassCapsuleButton(title: "安装内置示例", systemImage: "shippingbox") {
                    installBuiltin()
                }
                GlassCapsuleButton(title: "安装自写 JS", systemImage: "chevron.left.forwardslash.chevron.right") {
                    showImportSheet = true
                }
                GlassCapsuleButton(title: "运行日志", systemImage: "doc.text.magnifyingglass") {
                    showLogs = true
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            EmptyStateView(icon: "puzzlepiece.extension",
                           title: "还没有安装插件",
                           message: "随心听书本身不内置任何内容源。\n你可以点「安装内置示例」一键装入 38 个听书源，\n或从网址 / 文件导入社区制作的插件包。")
            GlassCapsuleButton(title: "一键安装内置示例", systemImage: "shippingbox", tint: settings.accentColor, filled: true) {
                installBuiltin()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    // MARK: - 插件卡片

    private func pluginCard(_ plugin: InstalledPlugin) -> some View {
        let pluginSources = plugins.sources(forPlugin: plugin.id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(plugin.name)
                            .font(.system(size: 17, weight: .bold))
                        Text("v\(plugin.version)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    Text(metaLine(plugin))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    if !plugin.desc.isEmpty {
                        Text(plugin.desc)
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(get: { plugin.enabled }, set: { newValue in
                    plugins.setPlugin(plugin, enabled: newValue)
                }))
                .labelsHidden()
                .tint(settings.accentColor)
            }

            HStack(spacing: 8) {
                TagChip(text: "\(pluginSources.count) 个源", color: settings.accentColor)
                if plugin.enabled {
                    TagChip(text: "\(pluginSources.filter { plugins.enabledSourceIds.contains($0.id) }.count) 个启用", color: .secondary)
                } else {
                    TagChip(text: "已停用", color: .orange)
                }
                Spacer()
                Button {
                    pendingUninstall = plugin
                } label: {
                    Label("卸载", systemImage: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if plugin.enabled && !pluginSources.isEmpty {
                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5)
                VStack(spacing: 0) {
                    ForEach(pluginSources) { source in
                        sourceRow(source)
                        if source.id != pluginSources.last?.id {
                            Rectangle().fill(Color.primary.opacity(0.05)).frame(height: 0.5)
                        }
                    }
                }
            }
        }
        .padding(16)
        .compatGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func metaLine(_ plugin: InstalledPlugin) -> String {
        var parts: [String] = ["来源：\(plugin.origin)"]
        if !plugin.author.isEmpty { parts.append("作者：\(plugin.author)") }
        parts.append("安装于 " + TimeFormat.relativeDate(plugin.installedAt))
        return parts.joined(separator: " · ")
    }

    private func sourceRow(_ source: SourceDescriptor) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 14, weight: .semibold))
                    if source.hasSearch {
                        TagChip(text: "搜索", color: settings.accentColor)
                    }
                    if source.hasCategory {
                        TagChip(text: "发现", color: .blue)
                    }
                    if source.hasLogin {
                        TagChip(text: "需登录", color: .orange)
                    }
                }
                if !source.desc.isEmpty {
                    Text(source.desc)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Toggle("", isOn: Binding(get: { plugins.enabledSourceIds.contains(source.id) }, set: { newValue in
                plugins.setSource(source.id, enabled: newValue)
            }))
            .labelsHidden()
            .tint(settings.accentColor)
            .scaleEffect(0.85)
        }
        .padding(.vertical, 9)
    }

    // MARK: - 推荐

    private var recommendedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "推荐插件包", subtitle: "来自上游作者的直链")
            ForEach(PluginManager.recommendedPlugins, id: \.url) { item in
                Button {
                    installFromURL(item.url)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "shippingbox.fill")
                            .foregroundStyle(settings.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(item.url)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(settings.accentColor)
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            Text("提示：安装后若某个源无法使用，可能是站点改版或需要登录，可在上方单独关闭该源。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .compatGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - 安装逻辑

    private func installBuiltin() {
        guard !busy else { return }
        busy = true
        plugins.installBuiltinSample { result in
            busy = false
            handleInstallResult(result)
        }
    }

    private func installFromURL(_ url: String) {
        guard !busy else { return }
        busy = true
        plugins.installFromURL(url) { result in
            busy = false
            handleInstallResult(result)
        }
    }

    private func handleFilePick(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            toastMessage = "选择文件失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard !busy else { return }
                busy = true
                plugins.install(zipData: data, origin: "文件") { result in
                    busy = false
                    handleInstallResult(result)
                }
            } catch {
                toastMessage = "读取文件失败：\(error.localizedDescription)"
            }
        }
    }

    private func handleInstallResult(_ result: Result<InstalledPlugin, Error>) {
        switch result {
        case .success(let plugin):
            toastMessage = "已安装「\(plugin.name)」，共 \(plugins.sources(forPlugin: plugin.id).count) 个源"
        case .failure(let error):
            toastMessage = "安装失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 导入弹窗

struct ImportPluginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: SettingsStore
    @State private var urlText: String = ""
    let onInstall: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("从网址安装插件")
                        .font(.system(size: 22, weight: .bold))
                    Spacer()
                    GlassCircleButton(systemImage: "xmark", size: 36, iconSize: 14) { dismiss() }
                }
                Text("粘贴插件 ZIP 包的直链（.zip）。插件会用 JS 在本机解析站点页面，请只安装你信任的来源。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Image(systemName: "link")
                        .foregroundStyle(.secondary)
                    TextField("https://example.com/plugin.zip", text: $urlText)
                        .font(.system(size: 14))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .compatGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)

                GlassCapsuleButton(title: "下载并安装", systemImage: "arrow.down.circle", tint: settings.accentColor, filled: true, height: 50) {
                    let target = urlText.trimmed
                    guard !target.isEmpty else { return }
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        onInstall(target)
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 8) {
                    Text("推荐直链")
                        .font(.system(size: 14, weight: .semibold))
                    ForEach(PluginManager.recommendedPlugins, id: \.url) { item in
                        Button {
                            urlText = item.url
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(item.url)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 6)
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 日志弹窗

struct PluginLogsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var plugins: PluginManager
    @EnvironmentObject private var settings: SettingsStore

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("运行日志")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
                Button("清空") { plugins.clearLogs() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red.opacity(0.85))
                GlassCircleButton(systemImage: "xmark", size: 36, iconSize: 14) { dismiss() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)

            if plugins.logs.isEmpty {
                Spacer()
                Text("暂无日志")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(plugins.logs) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(Self.formatter.string(from: entry.date))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text(entry.plugin)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(settings.accentColor)
                                }
                                Text(entry.message)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
        .presentationDetents([.large])
    }
}