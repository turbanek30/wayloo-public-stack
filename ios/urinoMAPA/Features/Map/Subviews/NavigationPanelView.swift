import CoreLocation
import SwiftUI

struct NavigationPanelView: View {
    @ObservedObject var navigationService: NavigationService
    let onStop: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            // Current maneuver
            currentStepSection

            // Next step preview
            if let next = navigationService.nextStep {
                nextStepPreview(next)
            }

            Divider()
                .padding(.vertical, 8)

            // Bottom bar: total distance + ETA + stop button
            bottomBar
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        // One quick ease for whatever a fix or a turn changes: the digits roll, the instruction
        // and its glyph cross-fade, and the panel's height follows instead of jumping in one frame.
        .animation(Motion.quickFade, value: navigationService.distanceToNextStep)
        .animation(Motion.quickFade, value: navigationService.remainingDistance)
        .animation(Motion.quickFade, value: navigationService.instructionChange)
        .animation(Motion.quickFade, value: navigationService.isRerouting)
        // A turn is felt as well as shown: the phone is in the hand, the eyes are on the street.
        .sensoryFeedback(.impact(weight: .medium), trigger: navigationService.instructionChange)
    }

    /// A live distance or time rolls its digits to the new value; under Reduce Motion it
    /// cross-fades instead.
    private func liveFigure(_ value: Double) -> ContentTransition {
        reduceMotion ? .opacity : .numericText(value: value)
    }

    // MARK: - Current Step

    /// The distance to the next turn as it is drawn: the live one, or the step's own length before the
    /// first location update.
    private var stepDistance: CLLocationDistance? {
        guard let step = navigationService.currentStep else { return nil }
        return navigationService.distanceToNextStep > 0 ? navigationService.distanceToNextStep : step.distance
    }

    @ViewBuilder
    private var currentStepSection: some View {
        if let step = navigationService.currentStep, let distance = stepDistance {
            let distanceText = Text(LocaleFormat.distance(distance))
                .font(AppTheme.titleFont)
                .monospacedDigit()
                .contentTransition(liveFigure(distance))
            // The turn is what the user acts on, so it is the prominent line under the distance
            // and not secondary text. It wraps freely at accessibility sizes: a turn cut short with
            // an ellipsis is a wrong turn.
            let instructionText = Text(step.instruction)
                .font(AppTheme.title3Font.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)

            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    // The glyph shares a row with the distance; the instruction gets the whole width.
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 14) {
                            maneuverBadge
                            distanceText
                        }
                        instructionText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 14) {
                        maneuverBadge
                        VStack(alignment: .leading, spacing: 3) {
                            distanceText
                            instructionText
                        }
                        Spacer(minLength: 4)
                    }
                }
            }
            // One element, "350 meters, Turn left": without this VoiceOver stops on the glyph, then
            // on the distance as "350 m", and only then on the instruction.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(LocaleFormat.spokenDistance(distance)), \(step.instruction)")
        }
    }

    private var maneuverBadge: some View {
        ZStack {
            if let step = navigationService.currentStep {
                Image(systemName: step.maneuver.symbolName)
                    // Fixed: the glyph sits in a 56-pt badge that does not grow.
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            }
        }
        .frame(width: 56, height: 56)
        .background(AppTheme.brandFill.gradient, in: RoundedRectangle(cornerRadius: 14))
        // The instruction says the same in words.
        .accessibilityHidden(true)
    }

    // MARK: - Next Step Preview

    private func nextStepPreview(_ step: NavigationStep) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let glyph = Image(systemName: step.maneuver.symbolName)
            // Fixed: the glyph sits in a 28-pt tile that does not grow.
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(AppTheme.brandText)
            .frame(width: 28, height: 28)
            .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        // Footnote semibold in .secondary: .tertiary on the glass reads about 1.7:1 in light mode.
        let thenText = Text(String(localized: "nav_then", defaultValue: "Then"))
            .font(AppTheme.footnoteFont.weight(.semibold))
            .foregroundStyle(.secondary)
        let instructionText = Text(step.instruction)
            .font(AppTheme.footnoteFont.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(isLarge ? nil : 1)
            .fixedSize(horizontal: false, vertical: isLarge)
        let distanceText = Text(LocaleFormat.distance(step.distance))
            .font(AppTheme.footnoteFont.weight(.semibold))
            .foregroundStyle(.secondary)
            .monospacedDigit()

        return Group {
            if isLarge {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        glyph
                        thenText
                        Spacer(minLength: 4)
                        distanceText
                    }
                    instructionText
                }
            } else {
                HStack(spacing: 10) {
                    glyph
                    thenText
                    instructionText
                    Spacer()
                    distanceText
                }
            }
        }
        .padding(.top, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(localized: "a11y_nav_next_step",
                   defaultValue: "Then: \(step.instruction), \(LocaleFormat.spokenDistance(step.distance))"))
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        // Side by side at the default size; at accessibility sizes the progress, the figures and Stop
        // each get a line, instead of squeezing the figures into wrapped columns.
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            // Step progress
            if let route = navigationService.currentRoute, !route.steps.isEmpty {
                stepProgressView(current: navigationService.currentStepIndex, total: route.steps.count)
            }

            if navigationService.isRerouting {
                // In place of the figures, which belong to the route being replaced. The panel and
                // the old route stay until the new one arrives.
                Label {
                    Text(String(localized: "nav_rerouting", defaultValue: "Rerouting…"))
                } icon: {
                    ProgressView()
                        .controlSize(.mini)
                }
                .font(AppTheme.captionFont.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            } else {
                // Distance remaining
                let remainingDistance = navigationService.remainingDistance
                Label {
                    Text(LocaleFormat.distance(remainingDistance))
                        .monospacedDigit()
                        .contentTransition(liveFigure(remainingDistance))
                } icon: {
                    Image(systemName: "figure.walk")
                }
                .font(AppTheme.captionFont.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    String(localized: "a11y_nav_remaining_distance",
                           defaultValue: "\(LocaleFormat.spokenDistance(remainingDistance)) to go"))
                .transition(.opacity)

                // ETA
                if navigationService.currentRoute != nil {
                    let remaining = navigationService.remainingDuration
                    Label {
                        Text(LocaleFormat.duration(remaining))
                            .monospacedDigit()
                            .contentTransition(liveFigure(remaining))
                    } icon: {
                        Image(systemName: "clock")
                    }
                    .font(AppTheme.captionFont.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        String(localized: "a11y_nav_remaining_time",
                               defaultValue: "About \(LocaleFormat.spokenDuration(remaining)) left"))
                    .transition(.opacity)
                }
            }

            if !isLarge { Spacer() }

            // Stop button
            Button(action: onStop) {
                Image(systemName: "xmark")
                    // Fixed: the glyph sits in a 36-pt button that does not grow.
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.red, in: Circle())
                    // The only way to end navigation, used while walking: a 44-pt target.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(String(localized: "nav_stop", defaultValue: "Stop Navigation"))
            // A fixed glyph, so below the accessibility sizes the large content viewer shows it big.
            .accessibilityShowsLargeContentViewer {
                Label(String(localized: "nav_stop", defaultValue: "Stop Navigation"), systemImage: "xmark")
            }
            // Its own line at accessibility sizes, at the trailing edge where it sits otherwise.
            .frame(maxWidth: isLarge ? .infinity : nil, alignment: .trailing)
        }
    }

    // MARK: - Step Progress

    /// One bar for any number of steps. It used to be one capsule per step, which stopped at eight,
    /// and the pale ones had no contrast against the glass.
    private func stepProgressView(current: Int, total: Int) -> some View {
        ProgressView(value: Double(min(current + 1, total)), total: Double(max(total, 1)))
            .tint(AppTheme.brandText)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 64)
            .animation(Motion.respecting(reduceMotion, Motion.gentleSpring), value: current)
        // The bar is drawn, not read: say where in the route this is.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "a11y_nav_progress", defaultValue: "Route progress"))
        .accessibilityValue(
            String(localized: "a11y_nav_progress_value", defaultValue: "Step \(current + 1) of \(total)"))
    }
}
