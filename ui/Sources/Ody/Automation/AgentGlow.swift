import SwiftUI

/// Arcy's own: the turning gradient that marks where an agent works, on a tab's card and around its page.
private let agentColors: [Color] = [
    Color(red: 0.49, green: 0.36, blue: 1), Color(red: 1, green: 0.36, blue: 0.66),
    Color(red: 1, green: 0.69, blue: 0.36), Color(red: 0.36, green: 0.78, blue: 1),
    Color(red: 0.49, green: 0.36, blue: 1),
]

private struct AgentGlow<S: InsettableShape>: View {
    let shape: S
    let lineWidth: CGFloat
    let blur: CGFloat

    var body: some View {
        TimelineView(.animation) { timeline in
            let turn = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3
            let gradient = AngularGradient(colors: agentColors, center: .center, angle: .degrees(turn * 360))
            ZStack {
                shape.strokeBorder(gradient, lineWidth: lineWidth).blur(radius: blur)
                shape.strokeBorder(gradient, lineWidth: lineWidth / 2)
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    func agentGlow<S: InsettableShape>(_ active: Bool, in shape: S, lineWidth: CGFloat = 2, blur: CGFloat = 3)
        -> some View
    {
        overlay {
            if active {
                AgentGlow(shape: shape, lineWidth: lineWidth, blur: blur).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: active)
    }
}

/// Over a page an agent is driving: the glow at its edges and a label naming the agent.
struct AgentPageOverlay: View {
    let pageID: UUID

    var body: some View {
        let activity = AgentActivity.shared
        let active = activity.pageIDs.contains(pageID)
        Color.clear
            .agentGlow(active, in: Rectangle(), lineWidth: 6, blur: 8)
            .overlay(alignment: .bottom) {
                if active {
                    // Arcy's own: a tab standing on the page's bottom edge, flat where it meets the edge.
                    let tab = UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous)
                    Label("\(activity.clientName) is working here", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.top, 6)
                        .padding(.bottom, 5)
                        .background(.regularMaterial, in: tab)
                        .agentGlow(true, in: tab, lineWidth: 1.5, blur: 2)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.easeInOut(duration: 0.35), value: active)
            .allowsHitTesting(false)
    }
}
