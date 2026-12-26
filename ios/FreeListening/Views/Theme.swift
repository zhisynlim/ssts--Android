import SwiftUI

// MARK: - 背景

struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme
    var accent: Color

    var body: some View {
        ZStack {
            if scheme == .dark {
                Color(red: 0.05, green: 0.05, blue: 0.07).ignoresSafeArea()
            } else {
                Color(red: 0.965, green: 0.965, blue: 0.975).ignoresSafeArea()
            }
            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                Circle()
                    .fill(accent.opacity(scheme == .dark ? 0.34 : 0.24))
                    .frame(width: w * 1.1, height: w * 1.1)
                    .blur(radius: 90)
                    .offset(x: -w * 0.38, y: -h * 0.22)
                Circle()
                    .fill(Color(red: 0.25, green: 0.45, blue: 0.98).opacity(scheme == .dark ? 0.20 : 0.13))
                    .frame(width: w * 0.9, height: w * 0.9)
                    .blur(radius: 100)
                    .offset(x: w * 0.42, y: h * 0.08)
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - 液态玻璃

struct CompatibleGlass<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            } else {
                legacy(content)
            }
            #else
            legacy(content)
            #endif
        }
    }

    @ViewBuilder
    private func legacy(_ content: Content) -> some View {
        content.background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill((scheme == .dark ? Color.black : Color.white).opacity(scheme == .dark ? 0.14 : 0.10))
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(scheme == .dark ? 0.07 : 0.18), .white.opacity(0.01),
                                 .black.opacity(scheme == .dark ? 0.06 : 0.02)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                shape.stroke(
                    LinearGradient(
                        colors: [.white.opacity(scheme == .dark ? 0.28 : 0.58), .white.opacity(scheme == .dark ? 0.04 : 0.10),
                                 .white.opacity(scheme == .dark ? 0.14 : 0.30)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
        }
    }
}

extension View {
    func compatGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(CompatibleGlass(shape: shape, interactive: interactive))
    }
}

/// iOS 26+ 将相邻玻璃控件放进同一个 GlassEffectContainer，让它们共享折射与形变。
struct CompatGlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

// MARK: - 玻璃控件

struct GlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 17
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(tint ?? Color.primary)
                .frame(width: size, height: size)
                .compatGlass(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// 胶囊形玻璃按钮（带文字）
struct GlassCapsuleButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color? = nil
    var filled: Bool = false
    var height: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage = systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(filled ? Color.white : (tint ?? Color.primary))
            .padding(.horizontal, 18)
            .frame(height: height)
            .background {
                if filled {
                    Capsule().fill(tint ?? Color.accentColor)
                }
            }
            .compatGlass(in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 小标签

struct TagChip: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }
}

// MARK: - 流式布局（筛选标签等）

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 时间格式

enum TimeFormat {
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func relativeDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            formatter.dateFormat = "今天 HH:mm"
        } else if cal.isDateInYesterday(date) {
            formatter.dateFormat = "昨天 HH:mm"
        } else {
            formatter.dateFormat = "M月d日"
        }
        return formatter.string(from: date)
    }
}