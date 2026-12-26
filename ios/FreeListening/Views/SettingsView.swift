import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plugins: PluginManager

    @State private var showClearConfirm = false
    @State private var toastMessage: String?

    private let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    private let seekOptions: [Double] = [10, 15, 30, 45, 60]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    appearanceCard
                    playbackCard
                    networkCard
                    dataCard
                    aboutCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 170)
            }
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
            .toast($toastMessage)
            .confirmationDialog("清空全部播放记录？",
                                isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button("清空播放记录", role: .destructive) {
                    library.clearAllProgress()
                    toastMessage = "已清空全部播放记录"
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只会删除收听进度，书架、书签和播放设置会保留。")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("我的")
                .font(.system(size: 34, weight: .heavy))
            Text("外观、播放与网络设置")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 外观

    private var appearanceCard: some View {
        SettingsCard(title: "外观") {
            VStack(alignment: .leading, spacing: 10) {
                Text("主题")
                    .font(.system(size: 14, weight: .semibold))
                HStack(spacing: 8) {
                    ForEach(AppearanceMode.allCases) { mode in
                        let selected = settings.appearance == mode
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { settings.appearance = mode }
                        } label: {
                            Text(mode.title)
                                .font(.system(size: 13, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(
                                    Capsule().fill(selected ? settings.accentColor : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("强调色")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(AppPalette.accentNames[min(max(settings.accentIndex, 0), AppPalette.accentNames.count - 1)])
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    ForEach(Array(AppPalette.accents.enumerated()), id: \.offset) { idx, color in
                        Button {
                            settings.accentIndex = idx
                        } label: {
                            ZStack {
                                Circle().fill(color).frame(width: 30, height: 30)
                                if settings.accentIndex == idx {
                                    Circle().stroke(Color.white, lineWidth: 2.5).frame(width: 24, height: 24)
                                    Circle().stroke(color, lineWidth: 1.5).frame(width: 34, height: 34)
                                }
                            }
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 播放

    private var playbackCard: some View {
        SettingsCard(title: "播放") {
            settingRow(title: "默认倍速", subtitle: "新书首次收听时的倍速") {
                Menu {
                    ForEach(speedOptions, id: \.self) { speed in
                        Button {
                            settings.defaultSpeed = speed
                        } label: {
                            if settings.defaultSpeed == speed {
                                Label(speedText(speed), systemImage: "checkmark")
                            } else {
                                Text(speedText(speed))
                            }
                        }
                    }
                } label: {
                    menuLabel(speedText(settings.defaultSpeed))
                }
            }

            Divider().opacity(0.4)

            settingRow(title: "自动续播下一集", subtitle: "顺序播放到结尾后自动接着播下一集") {
                Toggle("", isOn: $settings.autoPlayNext)
                    .labelsHidden()
                    .tint(settings.accentColor)
            }

            Divider().opacity(0.4)

            settingRow(title: "快退步长", subtitle: "播放页和锁屏界面每次后退的秒数") {
                Menu {
                    ForEach(seekOptions, id: \.self) { value in
                        Button {
                            settings.seekBackward = value
                        } label: {
                            if settings.seekBackward == value {
                                Label("\(Int(value)) 秒", systemImage: "checkmark")
                            } else {
                                Text("\(Int(value)) 秒")
                            }
                        }
                    }
                } label: {
                    menuLabel("\(Int(settings.seekBackward)) 秒")
                }
            }

            Divider().opacity(0.4)

            settingRow(title: "快进步长", subtitle: "播放页和锁屏界面每次前进的秒数") {
                Menu {
                    ForEach(seekOptions, id: \.self) { value in
                        Button {
                            settings.seekForward = value
                        } label: {
                            if settings.seekForward == value {
                                Label("\(Int(value)) 秒", systemImage: "checkmark")
                            } else {
                                Text("\(Int(value)) 秒")
                            }
                        }
                    }
                } label: {
                    menuLabel("\(Int(settings.seekForward)) 秒")
                }
            }
        }
    }

    private func speedText(_ speed: Double) -> String {
        if speed == speed.rounded() {
            return String(format: "%.0fx", speed)
        }
        return String(format: "%.2gx", speed)
    }

    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(settings.accentColor)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    // MARK: - 网络

    private var networkCard: some View {
        SettingsCard(title: "网络与浏览器标识") {
            VStack(alignment: .leading, spacing: 6) {
                Text("手机 UA")
                    .font(.system(size: 14, weight: .semibold))
                Text("部分书源会按 User-Agent 返回移动端页面或音频地址。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Mobile User-Agent", text: $settings.mobileUA, axis: .vertical)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(2...4)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: 6) {
                Text("桌面 UA")
                    .font(.system(size: 14, weight: .semibold))
                Text("网页嗅探（WebView）时使用的请求头。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Desktop User-Agent", text: $settings.desktopUA, axis: .vertical)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(2...4)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button {
                settings.mobileUA = SettingsStore.defaultMobileUA
                settings.desktopUA = SettingsStore.defaultDesktopUA
                toastMessage = "已恢复默认 UA"
            } label: {
                Text("恢复默认 UA")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(settings.accentColor)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 数据

    private var dataCard: some View {
        SettingsCard(title: "数据") {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("听书数据")
                        .font(.system(size: 14, weight: .semibold))
                    Text("书架 \(library.shelf.count) 本 · 进度 \(library.progress.count) 条 · 书签 \(library.bookmarks.count) 个")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            Divider().opacity(0.4)
            Button {
                showClearConfirm = true
            } label: {
                HStack {
                    Text("清空全部播放记录")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.9))
                    Spacer()
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.9))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        SettingsCard(title: "关于") {
            HStack(spacing: 14) {
                AppIconView()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("随心听书")
                        .font(.system(size: 18, weight: .bold))
                    Text("版本 \(appVersion)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("原生 SwiftUI 听书客户端 · 液态玻璃界面")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Text("随心听书本身不提供任何有声内容，所有书籍与音频均来自你自行安装的听书源插件。请支持正版，尊重版权。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider().opacity(0.4)
            aboutLink(title: "本应用源码（GitHub）", url: "https://github.com/zhisynlim/ssts--Android")
            aboutLink(title: "上游项目 ssts--Android", url: "https://github.com/whykan/ssts--Android")
            aboutLink(title: "界面参考 Coda", url: "https://github.com/Wow-CaiCai/Coda")
        }
    }

    private func aboutLink(title: String, url: String) -> some View {
        Group {
            if let link = URL(string: url) {
                Link(destination: link) {
                    HStack {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    // MARK: - 行组件

    private func settingRow<Trailing: View>(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .compatGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

/// 关于页展示的应用图标：优先读取 AppIcon 资源，读不到时用渐变占位。
struct AppIconView: View {
    var body: some View {
        if let image = AppIconLoader.image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color(red: 0.98, green: 0.32, blue: 0.26), Color(red: 0.96, green: 0.52, blue: 0.22)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "headphones")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
    }
}

enum AppIconLoader {
    static let image: UIImage? = {
        let names = ["AppIconPreview", "AppIcon"]
        for name in names {
            if let img = UIImage(named: name) { return img }
        }
        return nil
    }()
}