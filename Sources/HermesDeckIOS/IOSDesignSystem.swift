import HermesDeckCore
import SwiftUI
import UIKit

// MARK: - Nova Reactive Design System (100% @EnvironmentObject driven)

/// Semantic live-status colors reserved strictly for tiny status dots and destructive warnings.
enum IOSTheme {
    static let statusOK = Color(red: 0.36, green: 0.68, blue: 0.96)   // Crisp sky-blue (no green!)
    static let statusWarn = Color(red: 0.95, green: 0.62, blue: 0.22) // Warm amber
    static let statusError = Color(red: 1.00, green: 0.34, blue: 0.32) // Signal vermillion
}

enum IOSHaptics {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

struct GlassCardModifier: ViewModifier {
    @EnvironmentObject private var theme: IOSThemeStore
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 20
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let style = theme.glassStyle
        if #available(iOS 26.0, *) {
            let effectiveTint = tint
            switch style {
            case .clear:
                content
                    .background {
                        shape.fill(theme.cardColor(for: scheme).opacity(scheme == .dark ? 0.32 : 0.45))
                    }
                    .glassEffect(
                        effectiveTint.map { .clear.tint($0.opacity(0.14)) } ?? .clear,
                        in: shape
                    )
                    .overlay {
                        shape.strokeBorder(effectiveTint?.opacity(0.28) ?? theme.borderColor(for: scheme), lineWidth: 0.7)
                    }
            case .subtle:
                content
                    .background {
                        shape.fill(theme.cardColor(for: scheme).opacity(scheme == .dark ? 0.88 : 0.92))
                    }
                    .glassEffect(
                        effectiveTint.map { .regular.tint($0.opacity(0.22)) } ?? .regular,
                        in: shape
                    )
                    .overlay {
                        shape.strokeBorder(effectiveTint?.opacity(0.32) ?? theme.borderColor(for: scheme), lineWidth: 0.9)
                    }
            case .system, .regular:
                content
                    .background {
                        shape.fill(theme.cardColor(for: scheme).opacity(scheme == .dark ? 0.62 : 0.78))
                    }
                    .glassEffect(
                        effectiveTint.map { .regular.tint($0.opacity(0.16)) } ?? .regular,
                        in: shape
                    )
                    .overlay {
                        shape.strokeBorder(effectiveTint?.opacity(0.28) ?? theme.borderColor(for: scheme), lineWidth: 0.75)
                    }
            }
        } else {
            let fillOpacity: Double = {
                switch style {
                case .clear: return scheme == .dark ? 0.45 : 0.58
                case .subtle: return scheme == .dark ? 0.94 : 0.96
                case .system, .regular: return scheme == .dark ? 0.76 : 0.88
                }
            }()
            content
                .background {
                    shape.fill(theme.cardColor(for: scheme).opacity(fillOpacity))
                        .background(.ultraThinMaterial, in: shape)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(scheme == .dark ? 0.11 : 0.08))
                            }
                        }
                }
                .overlay {
                    shape.strokeBorder(tint?.opacity(0.30) ?? theme.borderColor(for: scheme), lineWidth: 0.85)
                }
        }
    }
}

struct GlassPillModifier: ViewModifier {
    @EnvironmentObject private var theme: IOSThemeStore
    @Environment(\.colorScheme) private var scheme
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let style = theme.glassStyle
        if #available(iOS 26.0, *) {
            let base: Glass = (style == .clear) ? .clear : .regular
            content
                .glassEffect(
                    tint.map { base.tint($0.opacity(style == .subtle ? 0.28 : 0.20)) } ?? base,
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(tint?.opacity(0.30) ?? theme.borderColor(for: scheme), lineWidth: 0.65)
                }
        } else {
            content
                .background {
                    Capsule()
                        .fill(theme.softColor(for: scheme).opacity(style == .subtle ? 0.95 : 0.78))
                        .overlay {
                            if let tint { Capsule().fill(tint.opacity(scheme == .dark ? 0.18 : 0.12)) }
                        }
                }
                .overlay {
                    Capsule().strokeBorder(tint?.opacity(0.30) ?? theme.borderColor(for: scheme), lineWidth: 0.7)
                }
        }
    }
}

extension View {
    func iosGlassCard(cornerRadius: CGFloat = 20, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func iosGlassPill(tint: Color? = nil) -> some View {
        modifier(GlassPillModifier(tint: tint))
    }
}

// MARK: - Nova Reactive Ambient Backdrop

struct IOSAmbientBackdrop: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            theme.canvasColor(for: scheme)
            if theme.ambientBackdropEnabled {
                RadialGradient(
                    colors: [
                        theme.accent.opacity(scheme == .dark ? 0.22 : 0.12),
                        .clear
                    ],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 380
                )
                RadialGradient(
                    colors: [
                        theme.secondaryAccent.opacity(scheme == .dark ? 0.16 : 0.08),
                        .clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 430
                )
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.28), value: theme.accentPreset)
    }
}

// MARK: - Nova Floating Capsule Tab Bar (3 Primary Views)

struct NovaFloatingTabBar: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @Environment(\.colorScheme) private var scheme
    @Binding var selectedTab: Int
    var badgeCount: Int = 0

    private let items: [(tag: Int, title: String, icon: String)] = [
        (0, "Direct", "bubble.left.and.text.bubble.right.fill"),
        (1, "Suivi", "bolt.fill"),
        (2, "Outils", "square.grid.2x2.fill"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.tag) { item in
                let active = selectedTab == item.tag
                Button {
                    if selectedTab != item.tag {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            selectedTab = item.tag
                        }
                        IOSHaptics.light()
                    }
                } label: {
                    HStack(spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: 13, weight: .semibold))
                            if item.tag == 1 && badgeCount > 0 && !active {
                                Circle()
                                    .fill(theme.accent)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 4, y: -3)
                            }
                        }
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        if item.tag == 1 && badgeCount > 0 && active {
                            Text("\(min(badgeCount, 99))")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(theme.onAccent.opacity(0.22), in: Capsule())
                        }
                    }
                    .foregroundStyle(active ? theme.onAccent : .secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background {
                        if active {
                            Capsule()
                                .fill(theme.accent)
                                .shadow(color: theme.accent.opacity(0.38), radius: 10, y: 3)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .iosGlassPill(tint: scheme == .dark ? theme.accent : nil)
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.12), radius: 22, y: 8)
        .padding(.bottom, 6)
    }
}

// MARK: - Compact Sparkline

struct IOSSparkline: View {
    let values: [Double]
    let color: Color
    var maxValue: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let pts = normalizedPoints(width: w, height: h)
            if pts.count >= 2 {
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: pts[0].x, y: h))
                        for p in pts { path.addLine(to: p) }
                        path.addLine(to: CGPoint(x: pts.last!.x, y: h))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(
                        colors: [color.opacity(0.28), color.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))

                    Path { path in
                        path.move(to: pts[0])
                        for p in pts.dropFirst() { path.addLine(to: p) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            } else {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.7))
                    path.addLine(to: CGPoint(x: w, y: h * 0.7))
                }
                .stroke(color.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
        }
    }

    private func normalizedPoints(width: CGFloat, height: CGFloat) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let upper = max(maxValue ?? (values.max() ?? 1), 0.001)
        let lower = min(0, values.min() ?? 0)
        let span = max(upper - lower, 0.001)
        let stepX = width / CGFloat(values.count - 1)
        return values.enumerated().map { idx, val in
            let norm = (val - lower) / span
            let y = height - CGFloat(max(0, min(1, norm))) * (height - 4) - 2
            return CGPoint(x: CGFloat(idx) * stepX, y: y)
        }
    }
}
