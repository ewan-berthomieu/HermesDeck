import HermesDeckCore
import SwiftUI
import UIKit

// MARK: - HermesDeck iOS Liquid Glass Design System (iOS 17+ with iOS 26+ Liquid Glass)

@MainActor
enum IOSTheme {
    static var currentAccent: Color = IOSAccentPreset.sage.color
    static var currentGlassStyle: GlassStyle = .system
    static var currentAmbientEnabled: Bool = true

    static var accent: Color { currentAccent }

    static let secondaryAccent = Color(uiColor: UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0.44, green: 0.72, blue: 0.88, alpha: 1.0)
            : UIColor(red: 0.14, green: 0.44, blue: 0.68, alpha: 1.0)
    })

    static let gpuColor = Color(uiColor: UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0.64, green: 0.56, blue: 0.94, alpha: 1.0)
            : UIColor(red: 0.39, green: 0.30, blue: 0.76, alpha: 1.0)
    })

    static let powerColor = Color(uiColor: UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0.89, green: 0.69, blue: 0.38, alpha: 1.0)
            : UIColor(red: 0.68, green: 0.46, blue: 0.12, alpha: 1.0)
    })

    static let statusOK = Color(red: 0.30, green: 0.72, blue: 0.54)
    static let statusWarn = Color.orange
    static let statusError = Color.red

    static let surfaceBorder = Color(uiColor: UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.12)
            : UIColor(white: 0.0, alpha: 0.08)
    })
}

enum IOSHaptics {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    var tint: Color? = nil

    private var style: GlassStyle { IOSTheme.currentGlassStyle }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            switch style {
            case .clear:
                content
                    .glassEffect(
                        tint.map { .clear.tint($0.opacity(0.16)) } ?? .clear,
                        in: shape
                    )
            case .subtle:
                content
                    .glassEffect(
                        tint.map { .regular.tint($0.opacity(0.26)) } ?? .regular.tint(Color.primary.opacity(0.06)),
                        in: shape
                    )
            case .system, .regular:
                content
                    .glassEffect(
                        tint.map { .regular.tint($0.opacity(0.18)) } ?? .regular,
                        in: shape
                    )
            }
        } else {
            let material: Material = {
                switch style {
                case .clear: return .ultraThinMaterial
                case .subtle: return .regularMaterial
                case .system, .regular: return .thinMaterial
                }
            }()
            content
                .background {
                    shape.fill(material)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(style == .clear ? 0.05 : 0.09))
                            }
                        }
                }
                .overlay {
                    shape.strokeBorder(IOSTheme.surfaceBorder, lineWidth: style == .subtle ? 1.0 : 0.8)
                }
        }
    }
}

struct GlassPillModifier: ViewModifier {
    var tint: Color? = nil
    private var style: GlassStyle { IOSTheme.currentGlassStyle }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            let base: Glass = (style == .clear) ? .clear : .regular
            content
                .glassEffect(
                    tint.map { base.tint($0.opacity(style == .subtle ? 0.30 : 0.22)) } ?? base,
                    in: Capsule()
                )
        } else {
            content
                .background {
                    Capsule().fill(style == .subtle ? .regularMaterial : .ultraThinMaterial)
                        .overlay {
                            if let tint { Capsule().fill(tint.opacity(0.14)) }
                        }
                }
                .overlay {
                    Capsule().strokeBorder(IOSTheme.surfaceBorder, lineWidth: 0.7)
                }
        }
    }
}

extension View {
    func iosGlassCard(cornerRadius: CGFloat = 18, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func iosGlassPill(tint: Color? = nil) -> some View {
        modifier(GlassPillModifier(tint: tint))
    }
}

// MARK: - Ambient Backdrop

struct IOSAmbientBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            if IOSTheme.currentAmbientEnabled {
                RadialGradient(
                    colors: [
                        IOSTheme.currentAccent.opacity(scheme == .dark ? 0.16 : 0.09),
                        .clear
                    ],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 360
                )
                RadialGradient(
                    colors: [
                        IOSTheme.secondaryAccent.opacity(scheme == .dark ? 0.13 : 0.07),
                        .clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 420
                )
            }
        }
        .ignoresSafeArea()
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
