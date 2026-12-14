import MapKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: DataStore
    @State private var addInput = NewToiletInput()
    @AppStorage(RebrandIntroView.seenKey) private var didSeeRebrand = false
    @AppStorage(NeedsOnboardingView.seenKey) private var didSeeNeedsOnboarding = MyNeedsProfile.load().isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A new toilet is on the map: felt as the map shows it, once (design review P4).
    @State private var publishedFeedback: ResultFeedback?

    private var isShowingErrorBinding: Binding<Bool> {
        Binding(
            get: { didSeeNeedsOnboarding && store.errorAlert != nil },
            set: { if !$0 { store.errorAlert = nil } }
        )
    }

    private var isShowingInfoBinding: Binding<Bool> {
        Binding(
            get: { didSeeNeedsOnboarding && store.infoAlert != nil },
            set: { if !$0 { store.infoAlert = nil } }
        )
    }

    private var canShowRebrandNotice: Bool {
        !didSeeRebrand && didSeeNeedsOnboarding && !store.isInitialLoading
            && store.errorAlert == nil && store.infoAlert == nil
    }

    var body: some View {
        ZStack {
            // No splash between the two: the map is the launch screen's next frame. A branded
            // screen used to flash for one frame, since loading lets the UI through at once, and
            // the map then scaled in from 0.97 (design review N14).
            if !didSeeNeedsOnboarding {
                NeedsOnboardingView {
                    // New users learn what WayLoo does; the rename notice is for returning users.
                    store.applyMyNeedsIfEnabled()
                    didSeeRebrand = true
                    // The last page gives way to the map in a cross-fade, not a cut (design review P18).
                    withAnimation(Motion.respecting(reduceMotion, Motion.page)) {
                        didSeeNeedsOnboarding = true
                    }
                }
                .transition(.opacity)
            } else {
                TabView(selection: $store.selectedTab) {
                    Tab(String(localized: "tab_map", defaultValue: "Map"), systemImage: "map.fill", value: 0) {
                        MapScreen()
                            .environmentObject(store)
                    }

                    Tab(String(localized: "tab_add", defaultValue: "Add"), systemImage: "plus.circle.fill", value: 2) {
                        if store.currentUser != nil {
                            NavigationStack {
                                AddToiletView(
                                    input: $addInput,
                                    initialRegion: store.lastMapCenter.map {
                                        MKCoordinateRegion(
                                            center: $0,
                                            span: MKCoordinateSpan(
                                                latitudeDelta: 0.01, longitudeDelta: 0.01)
                                        )
                                    },
                                    onSave: { coordinate in
                                        addInput.coordinate = coordinate
                                        let outcome = await store.addToilet(from: addInput)
                                        switch outcome {
                                        case .published(let toilet):
                                            addInput = NewToiletInput()
                                            // The map centres on the new toilet and opens its card: that
                                            // is the confirmation (design review V28).
                                            store.selectedTab = 0
                                            store.highlightedToilet = toilet
                                            publishedFeedback = .success
                                        case .pendingReview:
                                            // Sent, so the draft is done. The form stays up and says it is
                                            // waiting for review: there is no pin to show yet.
                                            addInput = NewToiletInput()
                                        case .failed:
                                            break  // The draft stays; the form shows why.
                                        }
                                        return outcome
                                    })
                            }
                        } else {
                            GuestAddView()
                        }
                    }

                    Tab(String(localized: "tab_profile", defaultValue: "Profile"), systemImage: "person.circle.fill", value: 3) {
                        ProfileScreen()
                            .environmentObject(store)
                    }

                    // Search role marks this as the app's primary search entry point. The field
                    // stays inside SearchScreen: `.searchable` on the TabView would leak into Profile.
                    Tab(String(localized: "tab_search", defaultValue: "Search"), systemImage: "magnifyingglass", value: 1, role: .search) {
                        SearchScreen(
                            onSelectToilet: { toilet in
                                store.selectedTab = 0
                                store.highlightedToilet = toilet
                            },
                            onSelectPlace: { place in
                                store.selectedTab = 0
                                store.highlightedPlace = place
                            })
                        .environmentObject(store)
                    }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                // No .tint here: the AccentColor asset tints links and controls app-wide, and a
                // tint set on the TabView reaches every sheet, prominent buttons included.
                .transition(.opacity)
                // No haptic for a tab change: the tab bar gives none of its own, and one here also
                // played right after the success of Add, which switches to the map (design review P4).
                .resultFeedback(publishedFeedback)
            }

        }
        // Signing in closes the sheet or swaps the guest screen for the profile; that is the success
        // to feel (design review P4). It is keyed on the end of the sign-in, not on the user being
        // set, which happens a few round trips earlier. A failure plays with the line or the alert that says why.
        .sensoryFeedback(.success, trigger: store.signInCompleted)
        .sensoryFeedback(.error, trigger: store.errorAlert) { _, new in new != nil && didSeeNeedsOnboarding }
        .task {
            // Someone who already set up My Needs has nothing to pick in the onboarding step.
            if !NeedsOnboardingView.isUITest && MyNeedsProfile.load().isEnabled { didSeeNeedsOnboarding = true }
            await store.load()
        }
        // Returning users keep the one-time rename notice. First launch owns the whole screen,
        // so map permissions and network alerts cannot interrupt the onboarding.
        .sheet(isPresented: Binding(
            get: { canShowRebrandNotice },
            // A swipe down counts as seen: the notice is only informative. When the sheet goes
            // away because the data is loading again or an error alert took the screen, the
            // reader has not seen it, so it comes back afterwards.
            set: { if !$0 && canShowRebrandNotice { didSeeRebrand = true } }
        )) {
            RebrandIntroView { didSeeRebrand = true }
        }
        // What no screen of its own could show. The title says what failed, never just "Error"
        // (design review S39).
        .alert(
            store.errorAlert?.title ?? "", isPresented: isShowingErrorBinding,
            actions: {
                Button("OK", role: .cancel) { store.errorAlert = nil }
            },
            message: {
                Text(store.errorAlert?.message ?? "")
            })
        .alert(
            store.infoAlert?.title ?? "", isPresented: isShowingInfoBinding,
            actions: {
                Button("OK", role: .cancel) { store.infoAlert = nil }
            },
            message: {
                Text(store.infoAlert?.message ?? "")
            })
    }
}

#Preview {
    ContentView()
        .environmentObject(DataStore())
}
