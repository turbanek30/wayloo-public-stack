import ActivityKit
import SwiftUI
import WidgetKit

/// The brand teal as it is drawn here: the app's `AppTheme.accent`, #3BD1B6. The widget cannot see
/// AppTheme, and it does not need the app's light-mode role colors either: the Lock Screen card is
/// locked to the dark scheme and the island is black, where this teal reads about 11:1. The system
/// `.teal` this replaced is a cyan.
private let brandTeal = Color(hue: 0.47, saturation: 0.72, brightness: 0.82)

struct LooCationLiveActivityWidget: Widget {
    /// Tapping the card or the island opens the app on the map, where the walk is running. The
    /// same URL as `AppLink.navigation` in the app, which this target cannot import;
    /// `AppLinkTests` reads this file and fails if the two drift apart.
    private static let navigationURL = URL(string: "wayloo://navigation")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavigationActivityAttributes.self) { context in
            // Lock Screen / Banner UI
            lockScreenView(context: context)
                .widgetURL(Self.navigationURL)
        } dynamicIsland: { context in
            let hasArrived = context.state.hasArrived
            return DynamicIsland {
                // Expanded
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Text(context.attributes.destinationEmoji)
                            .font(.title2)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.destinationName)
                                .font(.system(.headline, design: .rounded))
                                .lineLimit(1)
                            Text(context.attributes.destinationAddress)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if hasArrived {
                        // The line below says it in words.
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                    } else {
                        VStack(alignment: .trailing, spacing: 4) {
                            LiveDistance(meters: context.state.distanceMeters,
                                         font: .system(.title2, design: .rounded, weight: .bold))
                                .opacity(staleOpacity(context))
                                .accessibilityLabel(LocaleFormat.spokenDistance(context.state.distanceMeters))
                            ManeuverGlyph(name: context.state.maneuverSymbolName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(brandTeal)
                                // The instruction in the bottom region says the same in words.
                                .accessibilityHidden(true)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(instructionText(context))
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(hasArrived ? Color.green : Color.primary)
                            .lineLimit(2)
                        if !hasArrived {
                            distanceBar(progress: walkProgress(context))
                                .opacity(staleOpacity(context))
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                // The only place the turn shows here, so the glyph is named by the instruction.
                ManeuverGlyph(name: context.state.maneuverSymbolName)
                    .foregroundStyle(hasArrived ? Color.green : brandTeal)
                    .accessibilityLabel(instructionText(context))
            } compactTrailing: {
                if hasArrived {
                    // Nothing left to count down. The place stays, like in the expanded island.
                    Text(context.attributes.destinationEmoji)
                        .accessibilityHidden(true)
                } else {
                    LiveDistance(meters: context.state.distanceMeters,
                                 font: .system(.callout, design: .rounded, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .opacity(staleOpacity(context))
                        .accessibilityLabel(LocaleFormat.spokenDistance(context.state.distanceMeters))
                }
            } minimal: {
                if hasArrived {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel(instructionText(context))
                } else {
                    // Updated information rather than just a logo: the walk so far, around the turn.
                    WalkRing(progress: walkProgress(context), symbolName: context.state.maneuverSymbolName)
                        .opacity(staleOpacity(context))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(instructionText(context))
                        .accessibilityValue(context.isStale
                            ? "" : LocaleFormat.spokenDistance(context.state.distanceMeters))
                }
            }
            .keylineTint(hasArrived ? Color.green : brandTeal)
            .widgetURL(Self.navigationURL)
        }
    }

    // MARK: - Lock Screen View

    @ViewBuilder
    private func lockScreenView(context: ActivityViewContext<NavigationActivityAttributes>) -> some View {
        let hasArrived = context.state.hasArrived
        VStack(spacing: 12) {
            // Header
            HStack {
                if hasArrived {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(instructionText(context))
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(.green)
                    Spacer()
                } else {
                    Image(systemName: "location.north.line.fill")
                        .foregroundStyle(brandTeal)
                    Text(String(localized: "nav_live_title", defaultValue: "Navigating"))
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(brandTeal)
                    Spacer()
                    ManeuverGlyph(name: context.state.maneuverSymbolName)
                        .foregroundStyle(brandTeal)
                }
            }

            // Main content
            HStack(spacing: 12) {
                Text(context.attributes.destinationEmoji)
                    .font(.system(size: 36))

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.destinationName)
                        .font(.system(.headline, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if hasArrived {
                        // Arriving is the whole message, so no turn and no "0 m" here.
                        if !context.attributes.destinationAddress.isEmpty {
                            Text(context.attributes.destinationAddress)
                                .font(.system(.subheadline, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.75))
                                .lineLimit(1)
                        }
                    } else {
                        // The turn is the line the user reads at a glance, so it is semibold like in the
                        // expanded Dynamic Island and in the primary color, not the palest text on the card.
                        LockScreenInstruction(text: instructionText(context), isStale: context.isStale)
                    }
                }

                Spacer()

                if !hasArrived {
                    LiveDistance(meters: context.state.distanceMeters,
                                 font: .system(.title, design: .rounded, weight: .bold))
                        .opacity(staleOpacity(context))
                }
            }

            // Distance progress bar
            if !hasArrived {
                distanceBar(progress: walkProgress(context))
                    .opacity(staleOpacity(context))
            }
        }
        .padding(16)
        // One element, "Navigating to the library, Turn left, 350 meters": the glyphs, the emoji and
        // the progress bar are drawn, not read. A stale card has no distance worth saying, and an
        // arrived one says where, not how far.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            hasArrived
                ? instructionText(context)
                : String(localized: "a11y_live_label",
                         defaultValue: "Navigating to \(context.attributes.destinationName)"))
        .accessibilityValue(
            hasArrived
                ? context.attributes.destinationName
                : context.isStale
                    ? instructionText(context)
                    : "\(instructionText(context)), \(LocaleFormat.spokenDistance(context.state.distanceMeters))")
        // The card is always dark. Left on the system scheme, text without a color of its own is black
        // in the light appearance and sits on near-black (1.2:1), so the scheme is locked to match.
        .environment(\.colorScheme, .dark)
        .activityBackgroundTint(.black.opacity(0.85))
        // The controls the system draws on the card, such as the dismiss button, take this color.
        .activitySystemActionForegroundColor(.white)
    }

    // MARK: - Helpers

    /// iOS marks the activity stale once the app has not updated it before its `staleDate`
    /// (the app was suspended or killed). The distance is then of unknown age, so it is dimmed
    /// and the instruction line asks the user to reopen the app.
    private func staleOpacity(_ context: ActivityViewContext<NavigationActivityAttributes>) -> Double {
        context.isStale ? 0.4 : 1
    }

    /// The line under the destination. An arrived card says so in the widget's own words, not the
    /// text the app put in the state, so it matches the language of the header next to it.
    private func instructionText(_ context: ActivityViewContext<NavigationActivityAttributes>) -> String {
        if context.state.hasArrived {
            return String(localized: "nav_arrive", defaultValue: "You have arrived")
        }
        return context.isStale
            ? String(localized: "nav_live_stale", defaultValue: "Open the app to update")
            : context.state.currentInstruction
    }

    /// How much of the walk is behind the user, 0 to 1. A reroute that makes the route longer than it
    /// started clamps at 0 rather than running backwards.
    private func walkProgress(_ context: ActivityViewContext<NavigationActivityAttributes>) -> Double {
        let initial = max(context.attributes.initialDistanceMeters, 1)
        return max(0, min(1, 1 - (context.state.distanceMeters / initial)))
    }

    @ViewBuilder
    private func distanceBar(progress: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.gray.opacity(0.3))
                    .frame(height: 6)
                Capsule()
                    .fill(brandTeal)
                    .frame(width: geo.size.width * progress, height: 6)
            }
        }
        .frame(height: 6)
    }
}

/// A live distance. The digits have a fixed width, so the compact island does not change width as the
/// figure ticks down, and they roll to the new value (a cross-fade under Reduce Motion). A view of its
/// own because a Widget cannot read the environment.
private struct LiveDistance: View {
    let meters: Double
    let font: Font
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(LocaleFormat.distance(meters))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(brandTeal)
            .contentTransition(reduceMotion ? .opacity : .numericText(value: meters))
    }
}

/// The glyph of the next turn. It is replaced with the symbol transition when the turn changes (a
/// cross-fade under Reduce Motion). Size and color come from the caller.
private struct ManeuverGlyph: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
    }
}

/// The walk so far as a ring around the next turn, for the minimal island. It has room for neither
/// words nor a figure, but a ring that fills as the walk goes is live information, which a logo is not.
private struct WalkRing: View {
    let progress: Double
    let symbolName: String

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(brandTeal, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                // The ring starts at the top, like a clock.
                .rotationEffect(.degrees(-90))
            ManeuverGlyph(name: symbolName)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(brandTeal)
        }
        // A circle in whatever slot the island gives, not an oval.
        .aspectRatio(1, contentMode: .fit)
        .padding(2)
    }
}

/// The turn line of the Lock Screen card. A view of its own because a Widget cannot read the environment,
/// and the line gets bolder when the user has asked for more contrast.
private struct LockScreenInstruction: View {
    let text: String
    let isStale: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .rounded, weight: contrast == .increased ? .bold : .semibold))
            // The stale prompt is a state, not the turn, so it stays a step quieter.
            .foregroundStyle(isStale ? Color.white.opacity(0.75) : Color.white)
            .lineLimit(2)
    }
}
