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

    @State private var packagesCollapsed = false
    @State private var sourcesCollapsed = false
    @State private var collapsedGroups: Set<String> = []
    @State private var selectedGroupFilter: String? = nil

    @State private var showNewGroupAlert = false
    @State private var newGroupName = ""

    @State private var detailSource: SourceDescriptor? = nil
    @State private var createGroupForSource: SourceDescriptor? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        .padding(.bottom, 6)

                    if busy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在安装插件包…")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                    }

                    pluginPackagesCard
                        .padding(.horizontal, 16)

                    sourcesCard
                        .padding(.horizontal, 16)
                }
                .padding(.bottom, 175)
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
            .sheet(item: $assignGroupNameItem) { item in
                SourceGroupAssignSheet(groupName: item.name)
                    .environmentObject(plugins)
                    .environmentObject(settings)
            }
            .sheet(item: $detailSource) { source in
                SourceDetailSheet(source: source)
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
                Text("\(pendingUninstall?.name ?? "") 包含的听书源也会一并移除。")
            }
            .alert("新建分组", isPresented: $showNewGroupAlert) {
                TextField("分组名称，例如：常用听书、电台", text: $newGroupName)
                Button("创建") {
                    let name = plugins.addSourceGroup(name: newGroupName)
                    newGroupName = ""
                    if !name.isEmpty {
                        if let target = createGroupForSource {
                            plugins.setSourceGroup(sourceId: target.id, group: name)
                            createGroupForSource = nil
                            toastMessage = "已将「\(target.name)」移入分组「\(name)」"
                        } else {
                            // 创建分组后打开源勾选面板，方便立刻把想用的源放进来
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                assignGroupNameItem = NamedItem(name: name)
                            }
                        }
                    }
                }
                Button("取消", role: .cancel) {
                    newGroupName = ""
                    createGroupForSource = nil
                }
            }
        }
    }

    @State private var assignGroupNameItem: NamedItem? = nil

    private struct NamedItem: Identifiable {
        let name: String
        var id: String { name }
    }

    // MARK: - 顶部标题（左「插件」，右日志 + 加号）

    private var header: some View {
        HStack {
            Text("插件")
                .font(.system(size: 32, weight: .heavy))
                .foregroundStyle(.primary)
            Spacer()
            Button {
                showLogs = true
            } label: {
                Image(systemName: "doc.text")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    showImportSheet = true
                } label: {
                    Label("从网址安装插件包", systemImage: "link")
                }
                Button {
                    showFileImporter = true
                } label: {
                    Label("从文件导入 .zip", systemImage: "folder")
                }
                Button {
                    installBuiltin()
                } label: {
                    Label("安装内置示例源", systemImage: "shippingbox")
                }
                Menu {
                    ForEach(PluginManager.recommendedPlugins, id: \.url) { item in
                        Button(item.title) { installFromURL(item.url) }
                    }
                } label: {
                    Label("推荐插件包直链", systemImage: "star")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 23, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 38)
                    .contentShape(Rectangle())
            }
        }
    }

    // MARK: - 卡片 1：插件包

    private var pluginPackagesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("插件包")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(settings.accentColor)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { packagesCollapsed.toggle() }
                } label: {
                    Image(systemName: packagesCollapsed ? "chevron.down" : "chevron.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !packagesCollapsed {
                if plugins.plugins.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("还没有安装插件包，点击下方按钮一键安装内置示例或从网址导入。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            installBuiltin()
                        } label: {
                            Label("安装内置示例源", systemImage: "shippingbox.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(settings.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 14)
                } else {
                    VStack(spacing: 18) {
                        ForEach(plugins.plugins) { plugin in
                            pluginRow(plugin)
                        }
                    }
                    .padding(.top, 16)
                }
            }
        }
        .padding(18)
        .background(cardBackground)
    }

    private func pluginRow(_ plugin: InstalledPlugin) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "puzzlepiece.fill")
                .font(.system(size: 22))
                .foregroundStyle(settings.accentColor)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(plugin.name) v\(plugin.version)")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(pluginSubtitle(plugin))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Toggle("", isOn: Binding(get: { plugin.enabled }, set: { newValue in
                plugins.setPlugin(plugin, enabled: newValue)
            }))
            .labelsHidden()
            .tint(settings.accentColor)

            Button {
                pendingUninstall = plugin
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 19))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func pluginSubtitle(_ plugin: InstalledPlugin) -> String {
        let sourceCount = plugins.sources(forPlugin: plugin.id).count
        let author = plugin.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty {
            return "\(author) · \(sourceCount) 个源"
        }
        return "\(sourceCount) 个源"
    }

    // MARK: - 卡片 2：听书源

    private var enabledCountInScope: Int {
        plugins.sources.filter { plugins.enabledSourceIds.contains($0.id) }.count
    }

    private var sourcesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("听书源（\(enabledCountInScope) / \(plugins.sources.count) 已启用）")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(settings.accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Button {
                    createGroupForSource = nil
                    showNewGroupAlert = true
                } label: {
                    Text("新建分组")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(settings.accentColor)
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { sourcesCollapsed.toggle() }
                } label: {
                    Image(systemName: sourcesCollapsed ? "chevron.down" : "chevron.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 28, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !sourcesCollapsed {
                if plugins.sources.isEmpty {
                    Text("插件包启用后，听书源会显示在这里。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.top, 16)
                } else {
                    let groups = orderedGroups()
                    if groups.count > 1 {
                        groupFilterBar(groups: groups)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groups, id: \.self) { groupName in
                            if shouldShowGroup(groupName, totalGroupCount: groups.count) {
                                let groupSources = sourcesInGroup(groupName)
                                if groups.count > 1 {
                                    groupHeader(groupName: groupName, sources: groupSources)
                                }
                                if !collapsedGroups.contains(groupName) || groups.count <= 1 {
                                    ForEach(groupSources) { source in
                                        sourceRow(source)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 14)
                }
            }
        }
        .padding(18)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color(uiColor: .systemBackground))
            .shadow(color: .black.opacity(0.03), radius: 6, x: 0, y: 2)
    }

    private func orderedGroups() -> [String] {
        var names: [String] = []
        for g in plugins.customSourceGroups where !names.contains(g) { names.append(g) }
        for s in plugins.sources {
            let g = plugins.sourceGroupName(s)
            if !names.contains(g) { names.append(g) }
        }
        return names
    }

    private func sourcesInGroup(_ groupName: String) -> [SourceDescriptor] {
        plugins.sources.filter { plugins.sourceGroupName($0) == groupName }
    }

    private func shouldShowGroup(_ groupName: String, totalGroupCount: Int) -> Bool {
        if let filter = selectedGroupFilter { return filter == groupName }
        return true
    }

    private func groupFilterBar(groups: [String]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filterChip(title: "全部", selected: selectedGroupFilter == nil) {
                    selectedGroupFilter = nil
                }
                ForEach(groups, id: \.self) { g in
                    filterChip(title: g, selected: selectedGroupFilter == g) {
                        selectedGroupFilter = (selectedGroupFilter == g) ? nil : g
                    }
                }
            }
            .padding(.top, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func filterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.75))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Capsule().fill(selected ? settings.accentColor : Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }

    private func groupHeader(groupName: String, sources: [SourceDescriptor]) -> some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if collapsedGroups.contains(groupName) { collapsedGroups.remove(groupName) }
                    else { collapsedGroups.insert(groupName) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(groupName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(sources.filter { plugins.enabledSourceIds.contains($0.id) }.count)/\(sources.count)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Image(systemName: collapsedGroups.contains(groupName) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                assignGroupNameItem = NamedItem(name: groupName)
            } label: {
                Text("添加源")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(settings.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(settings.accentColor.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    private func sourceRow(_ source: SourceDescriptor) -> some View {
        HStack(spacing: 14) {
            Button {
                detailSource = source
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(settings.accentColor.opacity(0.13))
                            .frame(width: 44, height: 44)
                        Text(String(source.name.prefix(1)))
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(settings.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(capabilityLine(source))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(get: { plugins.enabledSourceIds.contains(source.id) }, set: { newValue in
                plugins.setSource(source.id, enabled: newValue)
            }))
            .labelsHidden()
            .tint(settings.accentColor)
        }
        .contextMenu {
            Menu {
                Button("默认分组（\(source.group)）") {
                    plugins.setSourceGroup(sourceId: source.id, group: "")
                }
                ForEach(orderedGroups(), id: \.self) { g in
                    Button(g) { plugins.setSourceGroup(sourceId: source.id, group: g) }
                }
            } label: {
                Label("移入分组", systemImage: "folder")
            }
            Button {
                createGroupForSource = source
                showNewGroupAlert = true
            } label: {
                Label("新建分组并移入…", systemImage: "folder.badge.plus")
            }
            Button {
                detailSource = source
            } label: {
                Label("源详情与登录", systemImage: "info.circle")
            }
            Button {
                plugins.setSource(source.id, enabled: !plugins.enabledSourceIds.contains(source.id))
            } label: {
                Label(plugins.enabledSourceIds.contains(source.id) ? "停用此源" : "启用此源",
                      systemImage: plugins.enabledSourceIds.contains(source.id) ? "eye.slash" : "eye")
            }
        }
    }

    private func capabilityLine(_ source: SourceDescriptor) -> String {
        var parts: [String] = [plugins.sourceGroupName(source)]
        if source.hasSearch { parts.append("搜索") }
        if source.hasCategory { parts.append("发现") }
        return parts.joined(separator: " · ")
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

    private func handleFilePick(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            toastMessage = "选择文件失败：\(error.localizedDescription)"
        case .success(let url):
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