import HermesDeckCore
import SwiftUI
import UIKit

// MARK: - MOX Calm Design System (100% @EnvironmentObject driven)

/// Semantic live-status colors reserved strictly for tiny status dots and destructive warnings.
enum IOSTheme {
    static let statusOK = Color(red: 0.22, green: 0.72, blue: 0.45)   // Quiet emerald
    static let statusWarn = Color(red: 0.92, green: 0.60, blue: 0.18) // Warm amber
    static let statusError = Color(red: 0.92, green: 0.30, blue: 0.29) // Signal red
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
    var cornerRadius: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let style = theme.glassStyle

        if style == .clear, #available(iOS 26.0, *) {
            content
                .background {
                    shape.fill(theme.cardColor(for: scheme).opacity(scheme == .dark ? 0.45 : 0.65))
                }
                .glassEffect(
                    tint.map { .clear.tint($0.opacity(0.10)) } ?? .clear,
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(tint?.opacity(0.24) ?? theme.borderColor(for: scheme), lineWidth: 0.6)
                }
        } else {
            content
                .background {
                    shape.fill(theme.cardColor(for: scheme))
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(scheme == .dark ? 0.08 : 0.05))
                            }
                        }
                }
                .overlay {
                    shape.strokeBorder(tint?.opacity(0.22) ?? theme.borderColor(for: scheme), lineWidth: 0.7)
                }
                .shadow(
                    color: scheme == .dark ? .clear : Color.black.opacity(0.035),
                    radius: 8,
                    y: 2
                )
        }
    }
}

struct GlassPillModifier: ViewModifier {
    @EnvironmentObject private var theme: IOSThemeStore
    @Environment(\.colorScheme) private var scheme
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let style = theme.glassStyle
        if #available(iOS 26.0, *), style == .clear {
            content
                .glassEffect(
                    tint.map { .clear.tint($0.opacity(0.14)) } ?? .clear,
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(tint?.opacity(0.24) ?? theme.borderColor(for: scheme), lineWidth: 0.6)
                }
        } else {
            content
                .background {
                    Capsule()
                        .fill(theme.softColor(for: scheme))
                        .overlay {
                            if let tint {
                                Capsule().fill(tint.opacity(scheme == .dark ? 0.16 : 0.10))
                            }
                        }
                }
                .overlay {
                    Capsule().strokeBorder(tint?.opacity(0.24) ?? theme.borderColor(for: scheme), lineWidth: 0.6)
                }
        }
    }
}

extension View {
    func iosGlassCard(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func iosGlassPill(tint: Color? = nil) -> some View {
        modifier(GlassPillModifier(tint: tint))
    }
}

// MARK: - MOX Calm Ambient Backdrop

struct IOSAmbientBackdrop: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            theme.canvasColor(for: scheme)
            if theme.ambientBackdropEnabled {
                RadialGradient(
                    colors: [
                        theme.accent.opacity(scheme == .dark ? 0.09 : 0.05),
                        .clear
                    ],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 380
                )
                RadialGradient(
                    colors: [
                        theme.secondaryAccent.opacity(scheme == .dark ? 0.06 : 0.03),
                        .clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 430
                )
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.25), value: theme.accentPreset)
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
