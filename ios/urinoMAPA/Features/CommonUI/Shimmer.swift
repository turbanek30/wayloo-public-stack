import SwiftUI

/// Placeholder treatment for content that is still loading: the view is drawn
/// redacted with a soft highlight sweeping across it. With Reduce Motion on, the
/// sweep is replaced by a slow pulse so the placeholder still reads as "loading".
/// VoiceOver gets one "Loading" element in place of the drawn placeholder, or nothing when
/// `announced` is false (a screen with several placeholders names only one of them).
struct ShimmerModifier: ViewModifier {
    var active: Bool
    var announced: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if active {
            content
                .redacted(reason: .placeholder)
                .opacity(reduceMotion ? (phase > 0 ? 0.55 : 1) : 1)
                .overlay {
                    if !reduceMotion {
                        GeometryReader { proxy in
                            let width = proxy.size.width
                            LinearGradient(
                                colors: [.clear, Color.white.opacity(0.45), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: width * 0.6)
                            .offset(x: phase * width * 1.3)
                            .blendMode(.plusLighter)
                        }
                        .mask { content.redacted(reason: .placeholder) }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(announced ? String(localized: "a11y_loading", defaultValue: "Loading") : "")
                .accessibilityHidden(!announced)
                .onAppear {
                    phase = -1
                    withAnimation(
                        reduceMotion
                            ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                            : .linear(duration: 1.2).repeatForever(autoreverses: false)
                    ) {
                        phase = 1
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func shimmering(_ active: Bool = true, announced: Bool = true) -> some View {
        modifier(ShimmerModifier(active: active, announced: announced))
    }
}
