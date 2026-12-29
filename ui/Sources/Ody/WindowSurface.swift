import ImageIO
import SwiftUI
import simd

/// A theme's background behind the sidebar and around the page, stacked as Arc's is: the window's material, an
/// underlay, the colours at the alpha their intensity gives, then the texture. The material shows the desktop only
/// while the window is active, so an inactive window is opaque, as Arc's.
struct WindowSurface: View {
    typealias Next = (background: WindowTheme.Background, progress: Double)

    /// Arc's `WindowBackgroundViewRendererType`: the window draws with its Metal renderer, the Library's cards with
    /// its SwiftUI one (`WindowBackgroundViewLegacy`), whose gradient runs from corner to corner.
    enum Renderer { case metal, swiftUI }

    let background: WindowTheme.Background
    /// Arc's `.transitioning` pair during a swipe between Spaces: the next Space's background and how far toward it.
    /// Its colours cross-fade with these, as measured on Arc, uniformly and in encoded values, and its material goes
    /// over this one's at the progress where the two differ, as Arc's foreground frame does.
    var next: Next?
    /// The window in this surface's space, for a part of the window's background drawn elsewhere: the floating
    /// sidebar's.
    var window: CGRect?
    var renderer = Renderer.metal
    /// The glass's corner radius in glass mode, nil outside it.
    var glass: CGFloat?
    @AppStorage(GlassMode.frostKey) private var frost = GlassMode.defaultFrost
    @AppStorage(GlassMode.transparencyKey) private var transparency = GlassMode.defaultTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if #available(macOS 26, *), let glass {
            // The theme stays as a tint, so each Space keeps its colour and the sidebar's text its contrast.
            ZStack {
                // AppKit has no blur amount to set, so a blur of the same backdrop fades in over the glass. The shade
                // keeps text readable where the glass is clear.
                let shape = RoundedRectangle(cornerRadius: glass)
                WindowGlass(cornerRadius: glass, content: content)
                WindowMaterial(
                    material: .fullScreenUI, blendingMode: window == nil ? .behindWindow : .withinWindow, state: .active
                )
                .environment(\.colorScheme, content.colorScheme)
                .clipShape(shape)
                .opacity(0.8 * frost)
                shape.fill(content == .dark ? .black : .white).opacity(shadeOpacity)
                placedColors.opacity(tintOpacity).clipShape(shape)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            material
        }
    }

    private var shadeOpacity: Double {
        (0.4 - 0.2 * frost) * min(1, 2 * (1 - transparency))
    }

    private var tintOpacity: Double {
        let middle = (content == .dark ? 0.45 : 0.3) + 0.15 * frost
        return transparency < 0.5
            ? 1 + (middle - 1) * 2 * transparency
            : middle + (0.1 - middle) * (2 * transparency - 1)
    }

    /// A theme can put light text on a light window, so glass goes by the text and not the window.
    private var content: WindowTheme.Appearance { background.contentOverBackgroundAppearance }

    private var material: some View {
        ZStack {
            // Once every behind-window material in a window has gone inactive, those that come back don't draw while
            // a screen share filters windows, and the page shows through the floating sidebar. One point held active
            // under them prevents it.
            WindowMaterial(material: background.material, blendingMode: .behindWindow, state: .active)
                .frame(width: 1, height: 1)
            WindowMaterial(material: background.material, blendingMode: .behindWindow)
            if let next, next.background.material != background.material {
                WindowMaterial(material: next.background.material, blendingMode: .behindWindow)
                    .opacity(next.progress)
            }
            placedColors
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var placedColors: some View {
        if let window {
            Color.clear
                .overlay(alignment: .topLeading) {
                    colors
                        .frame(width: window.width, height: window.height)
                        .offset(x: window.minX, y: window.minY)
                }
                .clipped()
        } else {
            colors
        }
    }

    private var colors: some View {
        ZStack {
            layer(background).opacity(1 - (next?.progress ?? 0))
            if let next {
                layer(next.background).opacity(next.progress).blendMode(.plusLighter)
            }
        }
        .compositingGroup()
    }

    private func layer(_ background: WindowTheme.Background) -> some View {
        ZStack {
            // Arc's underlay goes by its view's appearance, not the theme's: the window's, or a Library card's, which
            // Arc sets from that Space's theme.
            let alpha = background.alpha
            let underlay = min(alpha, 0.5)
            ThemeColors(
                style: background.style, alpha: alpha,
                underlay: (glass == nil ? colorScheme : content.colorScheme) == .dark
                    ? .black.opacity(0.35 * underlay) : .white.opacity(underlay),
                renderer: renderer)
            texture(background.modifiers)
        }
        .compositingGroup()
    }

    /// Arc's texture gains, a quarter as strong in an inactive window.
    @ViewBuilder private func texture(_ modifiers: WindowTheme.BlendedBackgroundModifiers?) -> some View {
        if let modifiers, modifiers.noiseFactor > 0 {
            let gain =
                switch modifiers.overlay {
                case .grain: 0.8
                case .sand: 0.15
                case .denim: 0.6
                case .tweed: 0.4
                }
            Image(decorative: WindowTexture.image(modifiers.overlay), scale: displayScale)
                .resizable(resizingMode: .tile)
                .blendMode(.multiply)
                .opacity(modifiers.noiseFactor * gain * (activeState == .inactive ? 0.25 : 1))
        }
    }
}

extension WindowTheme.Background {
    fileprivate var translucencyStyle: WindowTheme.TranslucencyStyle {
        switch style {
        case .color(.blendedGradient(let gradient)): gradient.translucencyStyle
        case .color(.blendedSingleColor(let single)): single.translucencyStyle
        case .color(.basicColor(let basic)): basic.translucencyStyle
        }
    }

    fileprivate var modifiers: WindowTheme.BlendedBackgroundModifiers? {
        switch style {
        case .color(.blendedGradient(let gradient)): gradient.modifiers
        case .color(.blendedSingleColor(let single)): single.modifiers
        case .color(.basicColor): nil
        }
    }

    /// Arc passes the raw values of the deprecated light and dark materials.
    fileprivate var material: NSVisualEffectView.Material {
        switch translucencyStyle {
        case .light: NSVisualEffectView.Material(rawValue: 1)!
        case .dark: NSVisualEffectView.Material(rawValue: 2)!
        case .auto: .windowBackground
        }
    }

    /// A basic colour has no intensity and covers by its own alpha, as Arc's background without a theme shows.
    fileprivate var alpha: Double {
        if case .color(.basicColor(let basic)) = style { return basic.color.alpha }
        return modifiers.map { 0.2 + 0.55 * $0.intensityFactor } ?? 1
    }
}

struct WindowMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var state = NSVisualEffectView.State.followsWindowActiveState

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// A theme's colours, computed as Arc's shader lays them: the base colours mixed in Oklab from the top left corner
/// to the bottom right at 45° whatever the window's shape, and done three quarters of the way; the overlay colours
/// top to bottom over them in linear light; and the whole over the underlay in sRGB's encoding. In a bitmap of Ody's
/// own, because a theme's colours may leave sRGB, where SwiftUI's layers would clamp them.
private struct ThemeColors: NSViewRepresentable, Equatable {
    let style: WindowTheme.Style
    let alpha: Double
    let underlay: ThemeColor
    let renderer: WindowSurface.Renderer

    func makeNSView(context: Context) -> Bitmap {
        let view = Bitmap()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: Bitmap, context: Context) {
        view.colors = self
        view.needsLayout = true
    }

    final class Bitmap: NSView {
        var colors: ThemeColors?
        private let gradient = CALayer()
        private var drawn: ThemeColors?

        override func layout() {
            super.layout()
            let size = bounds.size
            guard let colors, let layer, size.width > 0, size.height > 0 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if gradient.superlayer !== layer {
                layer.masksToBounds = true
                gradient.anchorPoint = .zero
                layer.addSublayer(gradient)
            }
            if drawn != colors {
                gradient.contents = Self.image(of: colors)
                drawn = colors
            }
            // The bitmap's x axis is distance along the base gradient, its y axis the vertical overlay.
            // Shear it into the window so a live resize only moves the layer; its colours stay the same.
            let skew = colors.renderer == .metal ? 1 : size.height / size.width
            let offset = size.height * skew
            gradient.bounds = CGRect(x: 0, y: 0, width: size.width + offset, height: size.height)
            gradient.position = CGPoint(x: layer.isGeometryFlipped ? 0 : -offset, y: 0)
            gradient.setAffineTransform(
                CGAffineTransform(a: 1, b: 0, c: layer.isGeometryFlipped ? -skew : skew, d: 1, tx: 0, ty: 0))
        }

        private static var recent: [(colors: ThemeColors, image: CGImage?)] = []

        private static func image(of colors: ThemeColors) -> CGImage? {
            if let cached = recent.first(where: { $0.colors == colors }) { return cached.image }
            let image = colors.image()
            recent = Array((recent + [(colors, image)]).suffix(8))
            return image
        }
    }

    private func image() -> CGImage? {
        let base: [ThemeColor]
        let overlay: [ThemeColor]
        switch style {
        case .color(.blendedGradient(let gradient)): (base, overlay) = (gradient.baseColors, gradient.overlayColors)
        case .color(.blendedSingleColor(let single)): (base, overlay) = ([single.color], [])
        case .color(.basicColor(let basic)): (base, overlay) = ([basic.color], [])
        }
        guard let first = base.first, let last = base.last else { return nil }
        let width = base.count > 1 ? 256 : 1
        let height = overlay.isEmpty ? 1 : 256
        let ends = (first.oklab, last.oklab)
        // As Arc: a clear overlay colour takes the other's hue, so the ramp fades in rather than through grey.
        let over = overlay.first.flatMap { top in overlay.last.map { (top.alpha == 0 ? $0 : top, top.alpha, $0) } }
        var pixels = [Float](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let v = (Double(row) + 0.5) / Double(height)
            let above = over.map { ThemeColor.linear(oklab: $0.0.oklab + ($0.2.oklab - $0.0.oklab) * v) } ?? .zero
            let cover = over.map { ($0.1 + ($0.2.alpha - $0.1) * v) * alpha } ?? 0
            let rest = alpha * (1 - cover)
            for column in 0..<width {
                let along = (Double(column) + 0.5) / Double(width)
                let below = ThemeColor.linear(oklab: ends.0 + (ends.1 - ends.0) * min(along * 4 / 3, 1))
                // A basic colour that is clear covers nothing.
                let layer = ThemeColor(linear: (above * cover + below * rest) / max(cover + rest, .ulpOfOne))
                    .opacity(cover + rest).over(underlay)
                // A layer's contents lose what lies outside their colour space, so the bitmap is in Display P3,
                // which Arc's theme colours are picked in.
                let color = ThemeColor.displayP3 * layer.linear
                for channel in 0..<3 {
                    pixels[(row * width + column) * 4 + channel] = Float(
                        ThemeColor.encoded(color[channel]) * layer.alpha)
                }
                pixels[(row * width + column) * 4 + 3] = Float(layer.alpha)
            }
        }
        return pixels.withUnsafeBytes { bytes in
            CGImage(
                width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16,
                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)
        }
    }
}

extension ThemeColor {
    fileprivate static func decoded(_ value: Double) -> Double {
        let size = abs(value)
        return (value < 0 ? -1 : 1) * (size > 0.04045 ? pow((size + 0.055) / 1.055, 2.4) : size / 12.92)
    }

    fileprivate static func encoded(_ value: Double) -> Double {
        let size = abs(value)
        return (value < 0 ? -1 : 1) * (size > 0.0031308 ? 1.055 * pow(size, 1 / 2.4) - 0.055 : size * 12.92)
    }

    fileprivate var linear: SIMD3<Double> {
        SIMD3(Self.decoded(red), Self.decoded(green), Self.decoded(blue))
    }

    fileprivate init(linear: SIMD3<Double>) {
        self.init(red: Self.encoded(linear.x), green: Self.encoded(linear.y), blue: Self.encoded(linear.z))
    }

    fileprivate var oklab: SIMD3<Double> {
        let cone = Self.cones * linear
        return Self.opponents * SIMD3(cbrt(cone.x), cbrt(cone.y), cbrt(cone.z))
    }

    fileprivate static func linear(oklab: SIMD3<Double>) -> SIMD3<Double> {
        let cone = opponents.inverse * oklab
        return cones.inverse * (cone * cone * cone)
    }

    /// Linear sRGB to linear Display P3.
    fileprivate static let displayP3 = simd_double3x3(rows: [
        SIMD3(0.8224621, 0.1775380, 0), SIMD3(0.0331941, 0.9668058, 0), SIMD3(0.0170827, 0.0723974, 0.9105199),
    ])
    /// Oklab's published matrices: linear sRGB to cone responses, and their cube roots to lightness and two opponents.
    private static let cones = simd_double3x3(rows: [
        SIMD3(0.4122214708, 0.5363325363, 0.0514459929), SIMD3(0.2119034982, 0.6806995451, 0.1073969566),
        SIMD3(0.0883024619, 0.2817188376, 0.6299787005),
    ])
    private static let opponents = simd_double3x3(rows: [
        SIMD3(0.2104542553, 0.7936177850, -0.0040720468), SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
        SIMD3(0.0259040371, 0.7827717662, -0.8086757660),
    ])
}

@MainActor
enum WindowTexture {
    private static var images: [WindowTheme.Overlay: CGImage] = [:]

    static func image(_ overlay: WindowTheme.Overlay) -> CGImage {
        if let image = images[overlay] { return image }
        let name =
            switch overlay {
            case .grain: "grain"
            case .sand: "sand"
            case .denim: "denim"
            case .tweed: "tweed"
            }
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "ThemeTextures"),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { preconditionFailure("Could not load window texture: \(name)") }
        images[overlay] = image
        return image
    }
}
