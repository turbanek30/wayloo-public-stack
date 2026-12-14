import SwiftUI

/// One-time screen announcing the LooCation → WayLoo rename, for people who already used
/// LooCation. `ContentView` shows it while `seenKey` is unset. A first launch goes through
/// `NeedsOnboardingView` instead, which marks this as seen: a new user has no old name to
/// forget. `LegacyInstall` is what tells the two apart. It is only informative, so it can be
/// swiped away like any sheet; `ContentView` counts that as seen.
struct RebrandIntroView: View {
    static let seenKey = "didSeeWayLooRebrand"

    let onContinue: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // The circle holds the glyph, so both grow together instead of the glyph outgrowing its frame.
    @ScaledMetric(relativeTo: .largeTitle) private var circleSize: CGFloat = 120
    @ScaledMetric(relativeTo: .title3) private var rowIconWidth: CGFloat = 28

    var body: some View {
        CenteredScrollView {
            VStack(spacing: 28) {
                // Decoration: at a large text size it only takes room from the text.
                if !dynamicTypeSize.isAccessibilitySize {
                    ZStack {
                        Circle()
                            .fill(AppTheme.accent.opacity(0.12))
                            .frame(width: circleSize, height: circleSize)

                        Image(systemName: "toilet.fill")
                            .scaledGlyph(56, relativeTo: .largeTitle)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [AppTheme.accent, AppTheme.secondary],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                    .accessibilityHidden(true)
                }

                VStack(spacing: 10) {
                    Text(String(localized: "rebrand.title", defaultValue: "LooCation Is Now WayLoo"))
                        .font(AppTheme.displayFont)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                    Text(String(localized: "rebrand.subtitle", defaultValue: "New name, same app. Nothing changes for you."))
                        .font(AppTheme.bodyFont)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 18) {
                    row(icon: "map.fill",
                        text: String(localized: "rebrand.point_map", defaultValue: "The same map and every toilet you know."))
                    row(icon: "person.crop.circle.fill",
                        text: String(localized: "rebrand.point_account", defaultValue: "Your account, reviews and added toilets stay as they are."))
                    row(icon: "crown.fill",
                        text: String(localized: "rebrand.point_supporter", defaultValue: "Your tips and Supporter status carry over automatically."))
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        // The button stays under the text, so a large text size cannot push it off the screen.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onContinue) {
                Text(String(localized: "rebrand.continue", defaultValue: "Continue"))
                    .font(AppTheme.buttonFont)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: AppTheme.buttonRadius))
            .tint(AppTheme.brandFill)
            .accessibilityIdentifier("rebrand.continue")
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .background(AppTheme.background)
        }
        .background(AppTheme.background.ignoresSafeArea())
    }

    private func row(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AppTheme.brandText)
                .frame(width: rowIconWidth)
                .accessibilityHidden(true)
            Text(text)
                .font(AppTheme.bodyFont)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    RebrandIntroView(onContinue: {})
}
