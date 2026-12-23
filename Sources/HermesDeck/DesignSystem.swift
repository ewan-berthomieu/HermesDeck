import Cocoa
import HermesDeckCore
import SwiftUI

// MARK: - Direction Artistique « Liquid Glass plat & moderne » (Linear / Raycast / macOS 26, 0 lag)

struct DeckPalette {
    let accentStyle: AccentStyle

    var accent: Color {
        switch accentStyle {
        case .system:
            return Color.accentColor
        case .sage:
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.42, green: 0.62, blue: 0.55, alpha: 1.0)
                    : NSColor(srgbRed: 0.24, green: 0.44, blue: 0.37, alpha: 1.0)
            })
        case .graphite:
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(white: 0.86, alpha: 1.0)
                    : NSColor(white: 0.22, alpha: 1.0)
            })
        }
    }

    var accentSoft: Color { accent.opacity(0.16) }
}

enum DeckTheme {
    static let cpuColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.46, green: 0.69, blue: 0.96, alpha: 1.0)
            : NSColor(srgbRed: 0.16, green: 0.44, blue: 0.78, alpha: 1.0)
    })

    static let gpuColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.66, green: 0.59, blue: 0.94, alpha: 1.0)
            : NSColor(srgbRed: 0.39, green: 0.31, blue: 0.76, alpha: 1.0)
    })

    static let ramColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.42, green: 0.74, blue: 0.80, alpha: 1.0)
            : NSColor(srgbRed: 0.15, green: 0.50, blue: 0.58, alpha: 1.0)
    })

    static let decodeColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.44, green: 0.73, blue: 0.62, alpha: 1.0)
            : NSColor(srgbRed: 0.19, green: 0.50, blue: 0.38, alpha: 1.0)
    })

    static let prefillColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.56, green: 0.72, blue: 0.95, alpha: 1.0)
            : NSColor(srgbRed: 0.22, green: 0.45, blue: 0.72, alpha: 1.0)
    })

    static let powerColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.87, green: 0.68, blue: 0.38, alpha: 1.0)
            : NSColor(srgbRed: 0.68, green: 0.46, blue: 0.12, alpha: 1.0)
    })

    static let statusOK = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.44, green: 0.72, blue: 0.58, alpha: 1.0)
            : NSColor(srgbRed: 0.19, green: 0.51, blue: 0.36, alpha: 1.0)
    })

    static let statusWarn = Color(nsColor: .systemOrange).opacity(0.92)
    static let statusCritical = Color(nsColor: .systemRed).opacity(0.92)

    static let cardBorderDark = Color.white.opacity(0.11)
    static let cardBorderLight = Color.black.opacity(0.08)

    static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.09)
            : NSColor(white: 0.0, alpha: 0.07)
    })

    static let subtleFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.05)
            : NSColor(white: 1.0, alpha: 0.55)
    })
}

// MARK: - Fond atmosphérique pré-rendu UNE SEULE FOIS (~250 Ko RAM, 0 ms CPU !)

enum AmbientBackdropCache {
    static let dark: NSImage = render(isDark: true)
    static let light: NSImage = render(isDark: false)

    private static func render(isDark: Bool) -> NSImage {
        let width = 320
        let height = 200
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: NSSize(width: width, height: height))
        }

        func cg(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
        }

        // Base linear gradient
        let baseColors: [CGColor] = isDark
            ? [cg(0.055, 0.075, 0.13), cg(0.075, 0.10, 0.165), cg(0.045, 0.08, 0.125)]
            : [cg(0.86, 0.90, 0.96), cg(0.93, 0.95, 0.985), cg(0.85, 0.92, 0.90)]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: baseColors as CFArray, locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: height),
                end: CGPoint(x: width, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // 3 soft radial atmospheric glows (computed once at startup!)
        let glows: [(CGPoint, CGFloat, CGColor)] = isDark
            ? [
                (CGPoint(x: CGFloat(width) * 0.18, y: CGFloat(height) * 0.78), 165, cg(0.18, 0.36, 0.62, 0.52)),
                (CGPoint(x: CGFloat(width) * 0.82, y: CGFloat(height) * 0.20), 170, cg(0.22, 0.44, 0.39, 0.40)),
                (CGPoint(x: CGFloat(width) * 0.66, y: CGFloat(height) * 0.84), 140, cg(0.36, 0.25, 0.56, 0.34)),
            ]
            : [
                (CGPoint(x: CGFloat(width) * 0.18, y: CGFloat(height) * 0.80), 165, cg(0.52, 0.72, 0.96, 0.50)),
                (CGPoint(x: CGFloat(width) * 0.84, y: CGFloat(height) * 0.20), 165, cg(0.58, 0.83, 0.75, 0.42)),
                (CGPoint(x: CGFloat(width) * 0.62, y: CGFloat(height) * 0.84), 140, cg(0.77, 0.70, 0.94, 0.34)),
            ]

        for (center, radius, color) in glows {
            let transparent = color.copy(alpha: 0)!
            if let rad = CGGradient(colorsSpace: colorSpace, colors: [color, transparent] as CFArray, locations: [0, 1]) {
                ctx.drawRadialGradient(
                    rad,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: radius,
                    options: [.drawsBeforeStartLocation]
                )
            }
        }

        guard let cgImg = ctx.makeImage() else {
            return NSImage(size: NSSize(width: width, height: height))
        }
        return NSImage(cgImage: cgImg, size: NSSize(width: width, height: height))
    }
}

struct AmbientBackdrop: View {
    var opacity: Double = 0.88
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(nsImage: scheme == .dark ? AmbientBackdropCache.dark : AmbientBackdropCache.light)
            .resizable()
            .interpolation(.high)
            .opacity(opacity)
            .allowsHitTesting(false)
    }
}

// MARK: - Logo & Icône HermesDeck (bundle .app + fallback dev)

struct HermesLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.50, y: h * 0.08))
        p.addQuadCurve(to: CGPoint(x: w * 0.90, y: h * 0.46), control: CGPoint(x: w * 0.62, y: h * 0.36))
        p.addQuadCurve(to: CGPoint(x: w * 0.50, y: h * 0.92), control: CGPoint(x: w * 0.66, y: h * 0.60))
        p.addQuadCurve(to: CGPoint(x: w * 0.10, y: h * 0.46), control: CGPoint(x: w * 0.34, y: h * 0.60))
        p.addQuadCurve(to: CGPoint(x: w * 0.50, y: h * 0.08), control: CGPoint(x: w * 0.38, y: h * 0.36))
        p.closeSubpath()
        return p
    }
}

enum AppIconLoader {
    private static let cachedImage: NSImage? = {
        let fm = FileManager.default
        let exeURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let exeDir = exeURL.deletingLastPathComponent()
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("AppIcon.png"),
            exeDir.appendingPathComponent("../Resources/AppIcon.png").standardizedFileURL,
            exeDir.appendingPathComponent("AppIcon.png"),
            exeDir.appendingPathComponent("HermesDeck_HermesDeck.bundle/AppIcon.png"),
            exeDir.appendingPathComponent("HermesDeck_HermesDeck.bundle/Contents/Resources/AppIcon.png"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Sources/HermesDeck/Resources/AppIcon.png"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".hermes/bin/HermesDeckIcon.png"),
        ].compactMap { $0 }

        for url in candidates where fm.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) { return img }
        }
        return nil
    }()

    static var image: NSImage? { cachedImage }

    static func makeMenuBarTemplateImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 1.5, dy: 1.5)
            let path = NSBezierPath()
            let w = inset.width
            let h = inset.height
            let ox = inset.minX
            let oy = inset.minY
            path.move(to: CGPoint(x: ox + w * 0.50, y: oy + h * 0.96))
            path.curve(to: CGPoint(x: ox + w * 0.96, y: oy + h * 0.52),
                       controlPoint1: CGPoint(x: ox + w * 0.62, y: oy + h * 0.64),
                       controlPoint2: CGPoint(x: ox + w * 0.78, y: oy + h * 0.56))
            path.curve(to: CGPoint(x: ox + w * 0.50, y: oy + h * 0.04),
                       controlPoint1: CGPoint(x: ox + w * 0.72, y: oy + h * 0.42),
                       controlPoint2: CGPoint(x: ox + w * 0.60, y: oy + h * 0.24))
            path.curve(to: CGPoint(x: ox + w * 0.04, y: oy + h * 0.52),
                       controlPoint1: CGPoint(x: ox + w * 0.40, y: oy + h * 0.24),
                       controlPoint2: CGPoint(x: ox + w * 0.28, y: oy + h * 0.42))
            path.curve(to: CGPoint(x: ox + w * 0.50, y: oy + h * 0.96),
                       controlPoint1: CGPoint(x: ox + w * 0.22, y: oy + h * 0.56),
                       controlPoint2: CGPoint(x: ox + w * 0.38, y: oy + h * 0.64))
            path.close()
            NSColor.labelColor.setFill()
            path.fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

struct AppLogoView: View {
    var size: CGFloat = 34
    @Environment(\.deckPalette) private var palette

    var body: some View {
        if let nsImg = AppIconLoader.image {
            Image(nsImage: nsImg)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(Color(red: 0.12, green: 0.15, blue: 0.20))
                HermesLogoShape()
                    .fill(Color.white.opacity(0.92))
                    .padding(size * 0.24)
            }
            .frame(width: size, height: size)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(palette.accent.opacity(0.30), lineWidth: 0.7)
            )
        }
    }
}

// MARK: - Environment Keys

private struct DeckGlassStyleKey: EnvironmentKey { static let defaultValue: GlassStyle = .system }
private struct DeckAccentStyleKey: EnvironmentKey { static let defaultValue: AccentStyle = .system }
private struct DeckReduceTransparencyKey: EnvironmentKey { static let defaultValue: Bool = false }

extension EnvironmentValues {
    var deckGlassStyle: GlassStyle {
        get { self[DeckGlassStyleKey.self] }
        set { self[DeckGlassStyleKey.self] = newValue }
    }
    var deckAccentStyle: AccentStyle {
        get { self[DeckAccentStyleKey.self] }
        set { self[DeckAccentStyleKey.self] = newValue }
    }
    var deckReduceTransparency: Bool {
        get { self[DeckReduceTransparencyKey.self] }
        set { self[DeckReduceTransparencyKey.self] = newValue }
    }
    var deckPalette: DeckPalette { DeckPalette(accentStyle: deckAccentStyle) }
}

// MARK: - Boutons modernes plats-verre (ZÉRO dégradé glossy / Aqua 2012 !)

struct DeckGlassButtonStyle: ButtonStyle {
    enum Variant {
        case primary
        case secondary
        case subtle
        case icon
        case destructive
    }

    enum Size {
        case compact
        case regular
        case large
    }

    var variant: Variant = .secondary
    var size: Size = .regular
    var fullWidth: Bool = false
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        DeckGlassButtonBody(
            configuration: configuration,
            variant: variant,
            size: size,
            fullWidth: fullWidth,
            customTint: tint
        )
    }
}

private struct DeckGlassButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let variant: DeckGlassButtonStyle.Variant
    let size: DeckGlassButtonStyle.Size
    let fullWidth: Bool
    let customTint: Color?

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.deckPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    private var accent: Color { customTint ?? palette.accent }

    private var height: CGFloat {
        switch size {
        case .compact: return 26
        case .regular: return 31
        case .large: return 36
        }
    }

    private var horizontalPadding: CGFloat {
        if variant == .icon { return 0 }
        switch size {
        case .compact: return 10
        case .regular: return 13
        case .large: return 16
        }
    }

    private var cornerRadius: CGFloat {
        switch size {
        case .compact: return 7.5
        case .regular: return 9
        case .large: return 10
        }
    }

    private var fontSize: CGFloat {
        switch size {
        case .compact: return 11.5
        case .regular: return 12
        case .large: return 13
        }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return colorScheme == .dark && palette.accentStyle == .graphite ? Color.black : Color.white
        case .destructive:
            return DeckTheme.statusCritical
        case .secondary, .icon:
            return .primary
        case .subtle:
            return isHovering ? .primary : .secondary
        }
    }

    private var fillColor: Color {
        let dark = colorScheme == .dark
        let pressed = configuration.isPressed
        switch variant {
        case .primary:
            return accent.opacity(pressed ? 0.80 : (isHovering ? 1.0 : 0.90))
        case .secondary, .icon:
            if dark {
                return Color.white.opacity(pressed ? 0.18 : (isHovering ? 0.135 : 0.075))
            }
            return Color.white.opacity(pressed ? 1.0 : (isHovering ? 0.92 : 0.72))
        case .subtle:
            if !isHovering && !pressed { return .clear }
            return dark ? Color.white.opacity(pressed ? 0.13 : 0.09) : Color.black.opacity(pressed ? 0.09 : 0.055)
        case .destructive:
            return DeckTheme.statusCritical.opacity(pressed ? 0.28 : (isHovering ? 0.22 : 0.14))
        }
    }

    private var borderColor: Color {
        let dark = colorScheme == .dark
        switch variant {
        case .primary:
            return Color.white.opacity(dark ? 0.16 : 0.22)
        case .secondary, .icon:
            return dark ? Color.white.opacity(0.13) : Color.black.opacity(0.09)
        case .subtle:
            return isHovering ? DeckTheme.hairline : .clear
        case .destructive:
            return DeckTheme.statusCritical.opacity(0.30)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        configuration.label
            .font(.system(size: fontSize, weight: variant == .primary ? .semibold : .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: (variant == .icon || variant == .subtle) ? height : nil, maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: variant == .primary ? 0.5 : 0.75))
            .shadow(
                color: variant == .primary ? Color.black.opacity(colorScheme == .dark ? 0.22 : 0.10) : .clear,
                radius: variant == .primary ? 4 : 0,
                y: variant == .primary ? 1 : 0
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Contrôle segmenté plat moderne (ZÉRO reflet plastique)

struct DeckSegmentedOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    var id: Value { value }

    init(_ value: Value, _ label: String) {
        self.value = value
        self.label = label
    }
}

struct DeckSegmentedControl<Value: Hashable>: View {
    let options: [DeckSegmentedOption<Value>]
    @Binding var selection: Value
    var compact: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredValue: Value?

    var body: some View {
        let dark = colorScheme == .dark
        let trackShape = RoundedRectangle(cornerRadius: compact ? 8.5 : 10, style: .continuous)
        let trackFill = dark ? Color.black.opacity(0.22) : Color.black.opacity(0.055)
        let trackBorder = dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)

        HStack(spacing: 2) {
            ForEach(options) { opt in
                segmentButton(for: opt)
            }
        }
        .padding(3)
        .background(trackShape.fill(trackFill))
        .overlay(trackShape.strokeBorder(trackBorder, lineWidth: 0.5))
    }

    @ViewBuilder
    private func segmentButton(for opt: DeckSegmentedOption<Value>) -> some View {
        let selected = selection == opt.value
        let hovered = hoveredValue == opt.value
        let thumbShape = RoundedRectangle(cornerRadius: compact ? 6.5 : 7.5, style: .continuous)
        let textColor: Color = selected ? .primary : (hovered ? Color.primary.opacity(0.88) : .secondary)

        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                selection = opt.value
            }
        } label: {
            Text(opt.label)
                .font(.system(size: compact ? 11 : 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: compact ? 22 : 26)
                .background(segmentBackground(selected: selected, hovered: hovered, shape: thumbShape))
                .contentShape(thumbShape)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(thumbShape)
        .onHover { inside in
            hoveredValue = inside ? opt.value : (hoveredValue == opt.value ? nil : hoveredValue)
        }
    }

    @ViewBuilder
    private func segmentBackground(selected: Bool, hovered: Bool, shape: RoundedRectangle) -> some View {
        let dark = colorScheme == .dark
        if selected {
            shape.fill(dark ? Color.white.opacity(0.15) : Color.white.opacity(0.94))
                .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.16) : Color.black.opacity(0.07), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(dark ? 0.18 : 0.06), radius: 2, y: 0.5)
        } else if hovered {
            shape.fill(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
        } else {
            Color.clear
        }
    }
}

// MARK: - Fond Liquid Glass ultra-fluide (1 seul pass WindowServer)

struct WindowGlassCanvas: NSViewRepresentable {
    var style: GlassStyle = .system
    var reduceTransparency: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        apply(to: v)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to v: NSVisualEffectView) {
        if reduceTransparency || style == .subtle {
            v.material = .windowBackground
        } else if style == .clear {
            v.material = .hudWindow
        } else {
            v.material = .underWindowBackground
        }
    }
}

/// Carte translucide plate moderne (1 fill uniforme + 1 bordure hairline = 0 shading CPU !).
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 12
    var radius: CGFloat = 14
    var tintColor: Color? = nil

    @Environment(\.deckGlassStyle) private var glassStyle
    @Environment(\.deckReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    private var fillOpacity: Double {
        if reduceTransparency || glassStyle == .subtle { return colorScheme == .dark ? 0.11 : 0.80 }
        if glassStyle == .clear { return colorScheme == .dark ? 0.045 : 0.36 }
        return colorScheme == .dark ? 0.065 : 0.52
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let baseFill = tintColor.map { $0.opacity(colorScheme == .dark ? 0.11 : 0.08) } ?? Color.clear
        let border = colorScheme == .dark ? DeckTheme.cardBorderDark : DeckTheme.cardBorderLight
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(Color.white.opacity(fillOpacity))
                    .overlay(shape.fill(baseFill))
            )
            .overlay(shape.strokeBorder(border, lineWidth: 0.75))
    }
}

/// Sidebar Liquid Glass native (1 seul pass WindowServer!).
struct SidebarGlassSurface<Content: View>: View {
    var radius: CGFloat = 20
    @Environment(\.deckGlassStyle) private var glassStyle
    @Environment(\.deckReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let border = colorScheme == .dark ? DeckTheme.cardBorderDark : DeckTheme.cardBorderLight
        let inner = content()
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        if reduceTransparency || glassStyle == .subtle {
            inner
                .background(shape.fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.72)))
                .overlay(shape.strokeBorder(border, lineWidth: 0.75))
        } else if #available(macOS 26.0, *) {
            inner
                .glassEffect(glassStyle == .clear ? .clear : .regular, in: shape)
                .overlay(shape.strokeBorder(border, lineWidth: 0.65))
        } else {
            inner
                .background(shape.fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.48)))
                .overlay(shape.strokeBorder(border, lineWidth: 0.75))
        }
    }
}

struct GlassPillModifier: ViewModifier {
    var tint: Color? = nil
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = Capsule()
        let bgColor: Color = tint.map { $0.opacity(colorScheme == .dark ? 0.16 : 0.13) }
            ?? (colorScheme == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.62))
        let borderColor: Color = tint.map { $0.opacity(0.28) }
            ?? (colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
        content
            .background(shape.fill(bgColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.5))
            .contentShape(shape)
    }
}

extension View {
    func deckGlassPill(tint: Color? = nil) -> some View {
        modifier(GlassPillModifier(tint: tint))
    }
}

// MARK: - Graphiques Sparkline ultra-légers (SANS .drawingGroup() -> 0 RGBA64 alloc !)

struct DeckSparkline: View {
    let values: [Double]
    var color: Color
    var maxValue: Double? = nil
    var height: CGFloat = 34
    var showGrid: Bool = true

    var body: some View {
        Canvas { ctx, size in
            let data = values.isEmpty ? [0, 0] : (values.count == 1 ? [values[0], values[0]] : values)
            let peak = maxValue ?? max(data.max() ?? 1, 1)
            let stepX = size.width / CGFloat(max(data.count - 1, 1))
            let pts: [CGPoint] = data.enumerated().map { i, v in
                let x = CGFloat(i) * stepX
                let norm = min(1, max(0, v / peak))
                let y = size.height * (1 - CGFloat(norm)) * 0.88 + size.height * 0.06
                return CGPoint(x: x, y: y)
            }

            if showGrid {
                var grid = Path()
                let midY = size.height * 0.5
                grid.move(to: CGPoint(x: 0, y: midY))
                grid.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(grid, with: .color(color.opacity(0.14)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
            }

            var line = Path()
            if let first = pts.first {
                line.move(to: first)
                if pts.count == 2 {
                    line.addLine(to: pts[1])
                } else {
                    for i in 1..<pts.count {
                        let prev = pts[i - 1]
                        let cur = pts[i]
                        let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                        line.addQuadCurve(to: mid, control: prev)
                    }
                    if let last = pts.last { line.addLine(to: last) }
                }
            }

            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()

            ctx.fill(fill, with: .linearGradient(
                Gradient(colors: [color.opacity(0.24), color.opacity(0.01)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            ))
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))

            if let last = pts.last {
                let dotRect = CGRect(x: last.x - 2.2, y: last.y - 2.2, width: 4.4, height: 4.4)
                ctx.fill(Path(ellipseIn: dotRect), with: .color(color))
            }
        }
        .frame(height: height)
    }
}

struct CompactGraphTile: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let history: [Double]
    let color: Color
    var maxValue: Double? = 100

    var body: some View {
        GlassCard(padding: 9, radius: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(color)
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                }
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                DeckSparkline(values: history, color: color, maxValue: maxValue, height: 24, showGrid: false)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

struct HeroMetricCard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let history: [Double]
    var color: Color = DeckTheme.cpuColor
    var maxValue: Double? = 100

    var body: some View {
        GlassCard(padding: 14, radius: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(color)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Text(value)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                DeckSparkline(values: history, color: color, maxValue: maxValue, height: 36)
            }
        }
    }
}

struct MiniMetricCell: View {
    let label: String
    let value: String
    var valueColor: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor ?? .primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(DeckTheme.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(DeckTheme.hairline, lineWidth: 0.55)
        )
    }
}

struct StatusDotPill: View {
    let label: String
    let ok: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ok ? DeckTheme.statusOK : DeckTheme.statusWarn)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .deckGlassPill()
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
