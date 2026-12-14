import SwiftUI

/// A step the toilet card opens on top of itself. It is pushed onto the card's own stack: a
/// second sheet over the card hid where it came from, and a third (sign-in, an alert) piled on
/// top of that (design review S7).
enum ToiletCardTask: Hashable {
    case review
    case reportToilet
    case reportReview(ReviewDTO)
    case edit
}

/// What a map pin opens: a toilet's card, or the compact card of a drinking-water or
/// baby-changing place, in a navigation stack with a Close button (design review S6).
///
/// The map stays usable behind it up to its first detent, so a tap on another pin swaps the
/// content in place: `MapScreen` keeps the sheet open for that, and the content is rebuilt for
/// each place. A step of the toilet card takes the full height while it is open.
struct MapCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let place: Toilet
    /// The first detent, as a fraction of the sheet. `MapScreen` frames the selected pin above it.
    /// A place card that needs less stops lower.
    let firstDetent: CGFloat
    /// The sheet's height at full size, in points; 0 while `MapScreen` has not measured it.
    let fullHeight: CGFloat

    /// The step open on the card, and whether its sign-in sheet is up. `MapScreen` holds both, not
    /// this view: before it closes the card for something else (a tap on the Live Activity) it has
    /// to know whether the card is holding what the person typed.
    @Binding var task: ToiletCardTask?
    @Binding var isSigningIn: Bool
    /// What the last place card needed, which the place card's detent follows. A sheet keeps the
    /// detent it opened with: a change made after that moved it on a swap to another place, but
    /// not on the card it opened with. So `MapScreen` keeps this between cards, and the next one
    /// opens at that height; the first place card of a session opens at `firstDetent`.
    @Binding var placeCardFit: PlaceDetailSheet.Fit?
    /// The card was pulled up to full height. A flag rather than the detent itself, so a swap to
    /// a card with another first detent cannot leave a detent the sheet no longer has.
    @State private var isExpanded = false
    /// The place card's newest measure. It becomes `placeCardFit` once it has held for a moment:
    /// a detent changed while the sheet slides in is dropped, and the sheet kept the height of a
    /// layout pass made before its bar was in place.
    @State private var measuredFit: PlaceDetailSheet.Fit?

    var body: some View {
        NavigationStack {
            Group {
                if place.resolvedCategory == .toilet {
                    ToiletDetailView(toilet: place, task: $task, showingAuthSheet: $isSigningIn)
                } else {
                    PlaceDetailSheet(place: place) { fit in
                        // Full height has other insets and width; only the first detent counts.
                        if !isExpanded { measuredFit = fit }
                    }
                }
            }
            // A new place is a new card: its loads, reviews and feedback start over.
            .id(place.id)
            .toolbar {
                // On the trailing side, level with the card's heading (`cardUnderBar`), where
                // Apple Maps and Google Maps have theirs. Leading, it had a bar to itself.
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .presentationDetents(detents, selection: detent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: restingDetent))
        .onChange(of: place.id) {
            task = nil
        }
        .task(id: measuredFit) {
            guard let measuredFit, measuredFit != placeCardFit else { return }
            // Longer than a sheet takes to slide in.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.respecting(reduceMotion, Motion.softSpring)) {
                placeCardFit = measuredFit
            }
        }
    }

    /// Where the card rests. A drinking-water or baby-changing card is short: it gets the height
    /// it needs, at most `firstDetent`, instead of half a sheet with nothing in its lower part.
    /// A toilet's card always has more below, so it keeps the fraction.
    private var restingDetent: PresentationDetent {
        guard place.resolvedCategory != .toilet, let placeCardFit, fullHeight > 0 else {
            return .fraction(firstDetent)
        }
        // The cap and the measure count the whole sheet, as the camera does; `.height` counts
        // the sheet above its bottom safe area.
        let height = min(placeCardFit.height, firstDetent * fullHeight) - placeCardFit.bottomInset
        return .height(height.rounded(.up))
    }

    /// A step is a form: it gets the whole height, and with no lower detent left the map behind
    /// it is out of reach until the step is done.
    private var detents: Set<PresentationDetent> {
        task == nil ? [restingDetent, .large] : [.large]
    }

    private var detent: Binding<PresentationDetent> {
        Binding(
            get: { task != nil || isExpanded ? .large : restingDetent },
            set: { if task == nil { isExpanded = $0 == .large } })
    }
}

/// Measures of a map card that its parts share.
enum MapCardMetrics {
    /// Between the card's blocks: the top card, the buttons, the reviews.
    static let blockSpacing: CGFloat = 14
    /// From the top of the sheet to the top card, which clears the drag indicator.
    static let topPadding: CGFloat = 18
    /// Kept free at the trailing end of the heading's row, where the bar's Close button floats
    /// over the card.
    static let closeButtonReserve: CGFloat = 40
}

extension View {
    /// Starts a card's scroll view at the top of the sheet, under its navigation bar. The bar
    /// holds only Close at rest; as a row of its own it put an empty band above every card, and
    /// pushed the buttons under the first detent. The heading's row keeps
    /// `MapCardMetrics.closeButtonReserve` free for the button.
    ///
    /// While the heading is on screen the bar's scroll edge effect is off: it blurred the
    /// heading that now lies under the bar. It comes back with the bar's title, once the heading
    /// has scrolled away.
    func cardUnderBar(isHeadingVisible: Bool) -> some View {
        ignoresSafeArea(.container, edges: .top)
            .scrollEdgeEffectHidden(isHeadingVisible, for: .top)
    }

    /// Names a map card in its navigation bar. The card's own heading shows the name at rest, so
    /// the bar draws it only once that heading has scrolled away; twice in a row it only repeated
    /// itself and took a line from the first detent's content.
    func cardNavigationTitle(_ title: String, showsInBar: Bool) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        // The system's inline title, as in the bars of the steps pushed on top.
                        .font(.headline)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        // Fully transparent is also hidden from VoiceOver, which reads the heading.
                        .opacity(showsInBar ? 1 : 0)
                        .animation(Motion.quickFade, value: showsInBar)
                }
            }
    }
}
