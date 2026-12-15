import SwiftUI

/// Arc's `UpdateAvailableBanner`: a 24 pt pill that the pointer, after 0.3 s over it, opens upward into a card with
/// the Automatic Updates box and the button, and that closes as the pointer leaves.
struct UpdateAvailableBanner: View {
    let state: SidebarBanner.UpdateAvailableV2State
    let primaryAction: () -> Void
    let toggleAutoUpdateAction: () -> Void
    @State private var isExpanded = false
    @State private var isHovered = false
    @Environment(\.theme) private var theme

    var body: some View {
        let ink = theme.isDark ? Color.white : .black
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let pillOpacity = (theme.isDark ? 0.1 : 0.03) * (isHovered ? 2 : 1)
        let height: CGFloat = !isExpanded ? 24 : state.autoUpdateFeatureEnabled ? 88 : 65
        // As seen in Arc: the rows come with the card, so the button's colours start their turn at each opening, and
        // they keep their places about the card's middle while its top carries the title up.
        ZStack {
            if isExpanded {
                VStack(spacing: 0) {
                    Rectangle().fill(ink.opacity(0.08)).frame(height: 1).padding(.top, 24)
                    if state.autoUpdateFeatureEnabled {
                        Button(action: toggleAutoUpdateAction) {
                            HStack(spacing: 4) {
                                Image(systemName: state.autoUpdateEnabled ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                Text("Automatic Updates").font(.system(size: 12))
                            }
                            .foregroundStyle(ink.opacity(0.6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(height: 15)
                        .padding(.top, 8)
                    }
                    PrimaryButton(title: state.primaryButtonTitle, action: primaryAction).padding(8)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(AnimatedHeight(height: height))
        .overlay(alignment: .top) {
            Text(state.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .transaction { $0.animation = nil }
                .background {
                    shape.fill(ink.opacity(pillOpacity))
                        .stroke(.black.opacity(0.08), lineWidth: 1)
                        .opacity(isExpanded ? 0 : 1)
                }
        }
        .clipShape(shape)
        .background { BannerBackgroundContainer(isExpanded: isExpanded) }
        .contentShape(shape)
        .preference(key: SidebarBannerHeight.self, value: height)
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                withAnimation(.spring(response: 0.2, dampingFraction: 0.9)) { isExpanded = false }
            }
        }
        .task(id: isHovered) {
            guard isHovered else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { isExpanded = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updateAvailableBanner")
    }
}

/// The height the banner asks the sidebar for, which changes at once where the card's own is animated.
struct SidebarBannerHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The card's height laid out afresh at each frame, which the title follows with no animation of its own: left to
/// SwiftUI's, the title ran ahead of the card's edge.
private struct AnimatedHeight: ViewModifier, Animatable {
    var height: CGFloat
    nonisolated var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View { content.frame(height: height) }
}

private struct BannerBackgroundContainer: View {
    let isExpanded: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        shape.fill((theme.isDark ? Color.black : .white).opacity(0.9))
            .shadow(color: .black.opacity(theme.isDark ? 0.15 : 0.05), radius: 2, y: 2)
            .opacity(isExpanded ? 1 : 0)
            .overlay {
                if theme.isDark {
                    shape.stroke(.white.opacity(isExpanded ? 0.1 : 0.2), lineWidth: 1)
                        .padding(isExpanded ? -0.5 : 0)
                }
            }
    }
}

/// Arc's `PrimaryButton` and its style: 24 pt tall, pressed to 0.97 on a spring.
private struct PrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.2), radius: 1)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
        }
        .buttonStyle(Style())
    }

    private struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: configuration.isPressed ? 7 : 6, style: .continuous)
            configuration.label
                .opacity(configuration.isPressed ? 0.8 : 1)
                .background { ButtonBackground(blurRadius: 12, blurOpacity: 0.5).accessibilityHidden(true) }
                .clipShape(shape)
                .contentShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.2), lineWidth: 1) }
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }
}

/// Arc's `ButtonBackground`: over the theme's darkest colour, two blurred capsules of it turn against each other, one
/// brightened and once round in 8 s, one darkened and once round in 20 s, both in hard light.
private struct ButtonBackground: View {
    let blurRadius: CGFloat
    let blurOpacity: Double
    @State private var buttonSize = CGSize.zero
    @State private var rotation1 = 0.0
    @State private var rotation2 = 0.0
    @Environment(\.theme) private var theme

    var body: some View {
        let color = theme.bannerButtonFill
        ZStack {
            color
            ZStack {
                Capsule()
                    .frame(width: buttonSize.width / 1.5, height: buttonSize.height)
                    .scaleEffect(2)
                    .rotationEffect(.degrees(rotation1))
                    .foregroundStyle(color)
                    .hueRotation(.degrees(40))
                    .saturation(5)
                    .brightness(1.25)
                    .offset(y: -12)
                    .blur(radius: 2 * blurRadius)
                    .blendMode(.hardLight)
                    .onAppear { turn(in: 8) { rotation1 = -360 } }
                Capsule()
                    .frame(width: buttonSize.width * 0.5, height: buttonSize.height)
                    .scaleEffect(2)
                    .rotationEffect(.degrees(rotation2))
                    .foregroundStyle(color.opacity(0.6))
                    .hueRotation(.degrees(-20))
                    .saturation(2)
                    .brightness(-0.5)
                    .offset(y: buttonSize.height / -1.75)
                    .blur(radius: blurRadius)
                    .blendMode(.hardLight)
                    .onAppear { turn(in: 20) { rotation2 = 360 } }
            }
            .opacity(blurOpacity)
        }
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            buttonSize = $0
        }
    }

    private func turn(in duration: Double, _ body: () -> Void) {
        withAnimation(.linear(duration: duration).repeatForever(autoreverses: false), body)
    }
}
