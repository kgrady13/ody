import CoreImage
import SwiftUI

/// Arcy's own: the turning gradient that marks where an agent works, on a tab's card and around its page.
private let agentColors: [CGColor] = [
    CGColor(red: 1, green: 0.42, blue: 0.29, alpha: 1), CGColor(red: 1, green: 0.69, blue: 0.36, alpha: 1),
    CGColor(red: 1, green: 0.84, blue: 0.36, alpha: 1), CGColor(red: 1, green: 0.36, blue: 0.66, alpha: 1),
    CGColor(red: 1, green: 0.42, blue: 0.29, alpha: 1),
]

/// Drawn and turned by Core Animation, so the glow costs the main thread nothing per frame; redrawing a blurred
/// SwiftUI stroke at display rate stuttered Space switches, worse over glass.
private struct AgentGlow<S: InsettableShape>: NSViewRepresentable {
    let shape: S
    let lineWidth: CGFloat
    let blur: CGFloat
    var lineOpacity: Double = 1

    func makeNSView(context: Context) -> AgentGlowView { AgentGlowView() }

    func updateNSView(_ view: AgentGlowView, context: Context) {
        let shape = shape
        view.outline = { rect, inset in shape.inset(by: inset).path(in: rect).cgPath }
        view.lineWidth = lineWidth
        view.blur = blur
        view.line.opacity = Float(lineOpacity)
        view.needsLayout = true
    }
}

private final class AgentGlowView: NSView {
    var outline: ((CGRect, CGFloat) -> CGPath)?
    var lineWidth: CGFloat = 2
    var blur: CGFloat = 3
    private let halo = CALayer()
    private let glow = AgentGlowView.gradient()
    let line = AgentGlowView.gradient()

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        halo.addSublayer(glow)
        layer?.addSublayer(halo)
        layer?.addSublayer(line)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private static func gradient() -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.type = .conic
        layer.colors = agentColors
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        let turn = CAKeyframeAnimation(keyPath: "endPoint")
        turn.values = (0...72).map { step in
            let angle = Double(step) / 72 * 2 * .pi
            return NSValue(point: CGPoint(x: 0.5 + 0.5 * cos(angle), y: 0.5 + 0.5 * sin(angle)))
        }
        turn.duration = 4
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        // Every glow turns in step, whenever it appeared.
        turn.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: 4)
        layer.add(turn, forKey: "turn")
        let mask = CAShapeLayer()
        mask.fillColor = nil
        mask.strokeColor = .black
        layer.mask = mask
        return layer
    }

    override func layout() {
        super.layout()
        guard let outline else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The halo reaches past the view so its blur isn't cut at the edge.
        let spill = blur * 2
        halo.frame = bounds.insetBy(dx: -spill, dy: -spill)
        halo.filters = blur > 0 ? [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blur])!] : nil
        glow.frame = halo.bounds
        line.frame = bounds
        for (layer, width, origin) in [(glow, lineWidth, CGPoint(x: spill, y: spill)), (line, lineWidth / 2, .zero)] {
            let mask = layer.mask as! CAShapeLayer
            mask.frame = layer.bounds
            mask.lineWidth = width
            mask.path = outline(CGRect(origin: origin, size: bounds.size), width / 2)
        }
        CATransaction.commit()
    }
}

extension View {
    func agentGlow<S: InsettableShape>(
        _ active: Bool, in shape: S, lineWidth: CGFloat = 2, blur: CGFloat = 3, lineOpacity: Double = 1
    ) -> some View {
        overlay {
            if active {
                AgentGlow(shape: shape, lineWidth: lineWidth, blur: blur, lineOpacity: lineOpacity)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: active)
    }
}

/// Arcy's own: the page's edge with a tab rising from the middle of its bottom, as one outline, so the glow runs
/// unbroken from the frame around the label.
private struct AgentFrame: InsettableShape {
    var tab: CGSize
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let frame = rect.insetBy(dx: inset, dy: inset)
        guard tab.width > 0 else { return Path(frame) }
        var path = Path()
        path.move(to: CGPoint(x: frame.minX, y: frame.minY))
        path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY))
        path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
        Self.addTabEdge(to: &path, width: tab.width + 2 * inset, height: tab.height, base: frame.maxY, midX: frame.midX)
        path.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> AgentFrame { AgentFrame(tab: tab, inset: inset + amount) }

    static let flare: CGFloat = 8
    static let corner: CGFloat = 10

    /// From the right of the tab to its left along `base`, flaring into the base as a tab in a tab strip does.
    static func addTabEdge(to path: inout Path, width: CGFloat, height: CGFloat, base: CGFloat, midX: CGFloat) {
        let left = midX - width / 2, right = midX + width / 2, top = base - height
        let corner = min(Self.corner, height / 2), flare = min(Self.flare, height / 2)
        path.addLine(to: CGPoint(x: right + flare, y: base))
        path.addQuadCurve(to: CGPoint(x: right, y: base - flare), control: CGPoint(x: right, y: base))
        path.addLine(to: CGPoint(x: right, y: top + corner))
        path.addQuadCurve(to: CGPoint(x: right - corner, y: top), control: CGPoint(x: right, y: top))
        path.addLine(to: CGPoint(x: left + corner, y: top))
        path.addQuadCurve(to: CGPoint(x: left, y: top + corner), control: CGPoint(x: left, y: top))
        path.addLine(to: CGPoint(x: left, y: base - flare))
        path.addQuadCurve(to: CGPoint(x: left - flare, y: base), control: CGPoint(x: left, y: base))
    }
}

/// The tab's own area, flare included, in the overlay's coordinates, for the material behind the label.
private struct AgentTab: Shape {
    var tab: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        AgentFrame.addTabEdge(to: &path, width: tab.width, height: tab.height, base: rect.maxY, midX: rect.midX)
        path.closeSubpath()
        return path
    }
}

/// Over a page an agent is driving: the glow at its edges, rising into a tab that names the agent.
struct AgentPageOverlay: View {
    let pageID: UUID
    @State private var label = CGSize.zero

    var body: some View {
        let activity = AgentActivity.shared
        let active = activity.pageIDs.contains(pageID)
        let lineWidth: CGFloat = 8
        ZStack(alignment: .bottom) {
            if active {
                Text("\(activity.clientName) is working here")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 14)
                    .padding(.top, 13)
                    .padding(.bottom, 7)
                    .onGeometryChange(for: CGSize.self, of: \.size) { label = $0 }
                    .padding(.bottom, lineWidth / 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .background(.regularMaterial, in: AgentTab(tab: label))
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            Color.clear.agentGlow(active, in: AgentFrame(tab: label), lineWidth: lineWidth, blur: 12, lineOpacity: 0.6)
        }
        .animation(.easeInOut(duration: 0.35), value: active)
        .allowsHitTesting(false)
    }
}
