import SwiftUI

/// Arcy's own: the turning gradient that marks where an agent works, on a tab's card and around its page.
private let agentColors: [Color] = [
    Color(red: 1, green: 0.42, blue: 0.29), Color(red: 1, green: 0.69, blue: 0.36),
    Color(red: 1, green: 0.84, blue: 0.36), Color(red: 1, green: 0.36, blue: 0.66),
    Color(red: 1, green: 0.42, blue: 0.29),
]

private struct AgentGlow<S: InsettableShape>: View {
    let shape: S
    let lineWidth: CGFloat
    let blur: CGFloat
    var lineOpacity: Double = 1

    var body: some View {
        TimelineView(.animation) { timeline in
            let turn = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4
            let gradient = AngularGradient(colors: agentColors, center: .center, angle: .degrees(turn * 360))
            ZStack {
                shape.strokeBorder(gradient, lineWidth: lineWidth).blur(radius: blur)
                shape.strokeBorder(gradient, lineWidth: lineWidth / 2).opacity(lineOpacity)
            }
        }
        .allowsHitTesting(false)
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
        let lineWidth: CGFloat = 6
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
            Color.clear.agentGlow(active, in: AgentFrame(tab: label), lineWidth: lineWidth, blur: 24, lineOpacity: 0.1)
        }
        .animation(.easeInOut(duration: 0.35), value: active)
        .allowsHitTesting(false)
    }
}
