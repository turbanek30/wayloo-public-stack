import Combine
import CoreLocation
import MapKit
import SwiftUI
import TelemetryDeck

struct MapScreen: View {
    @EnvironmentObject private var store: DataStore
    @ObservedObject private var locationManager = LocationManager.shared
    /// Every programmatic camera move goes through here (`CameraRequest`); the map does not
    /// report its region back to this view. Starts where the person is likely to be
    /// (`MapLaunchRegion`), so the first fix is a small step, not a flight from Prague.
    @State private var cameraRequest = CameraRequest(target: .region(MapLaunchRegion.region), animated: false)
    @State private var showingFilters = false
    /// Filter was tapped while a card was open: the filters open once the card has closed.
    @State private var filtersAfterCard = false
    @State private var selectedToilet: Toilet?
    /// The step open on the toilet card (Review, Report, Suggest an Edit) and whether its sign-in
    /// sheet is up. Held here, not in the card: a tap on the Live Activity has to tell a card that
    /// holds typed text from one that is only being read.
    @State private var cardTask: ToiletCardTask?
    @State private var cardIsSigningIn = false
    /// What the last drinking-water or baby-changing card needed (`MapCardSheet`).
    @State private var placeCardFit: PlaceDetailSheet.Fit?
    /// A location error or a Nearest that found nothing, with the title that says which (`MapAlerts`).
    @State private var alert: AlertText?
    @State private var hasCenteredOnUser = false
    /// Whether the map follows the person, and with their heading (design review N7). The map
    /// reports it: a pan or a camera move ends it from MapKit's side.
    @State private var trackingMode: MKUserTrackingMode = .none
    /// Holds Nearest and My location while the permission prompt or the first fix is awaited,
    /// and says why when location is off (`LocationGate`).
    @StateObject private var locationGate = LocationGate()
    /// The nearest-toilet request is out (the fix is in hand).
    @State private var isFindingNearest = false
    /// Which Nearest tap is still waiting for its answer. A pin tap, a search result or a newer
    /// tap clears or replaces it, so a late answer does not take over a card the person opened.
    @State private var nearestRequestID: UUID?
    @StateObject private var navigationService = NavigationService()
    @StateObject private var navigationLiveActivityManager = NavigationLiveActivityManager.shared
    @State private var navigationDestinationToilet: Toilet?
    @State private var lastNavLocationUpdate = Date.distantPast
    /// Bottom of the chips and buttons on the map, so a route is fitted below them.
    @State private var topObstruction: CGFloat = 0
    /// A sheet's height at full size: the screen below the status bar, as `CameraFraming` has it.
    @State private var sheetFullHeight: CGFloat = 0
    /// `store.layerStatus` once it has lasted long enough to be worth saying (`mapNotice`).
    @State private var shownLayerStatus: DataStore.LayerStatus = .idle
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The filter sheet grows out of its button and shrinks back into it (design review P11).
    @Namespace private var mapNamespace
    /// Haptics of what the map shows (design review P4): the camera on the person, the nearest
    /// toilet found.
    @State private var myLocationFeedback = 0
    @State private var nearestFeedback: ResultFeedback?

    var body: some View {
        ZStack {
            AppleMapViewRepresentable(
                cameraRequest: cameraRequest,
                selectedToiletID: selectedToilet?.id,
                onSelectToilet: { select($0, camera: .reveal($0.coordinate)) },
                features: visibleMapFeatures,
                routeID: navigationService.currentRoute?.id,
                routeCoordinates: navigationService.currentRoute?.coordinates ?? [],
                // The whole walk is framed once, when it is found. A new route after a detour is
                // drawn where the walker has the camera.
                fitsCameraToRoute: navigationService.currentRoute?.isReroute != true,
                colorScheme: colorScheme,
                showUserLocation: locationManager.isAuthorized,
                topObstruction: topObstruction,
                // Cluster zooms and the route's framing cut instead of flying under Reduce Motion;
                // the requests above carry their own setting (design review P3).
                animatesCamera: !reduceMotion,
                trackingMode: trackingMode,
                onTrackingModeChange: { trackingMode = $0 },
                onUserMovedMap: {
                    // The person has the map now: a first fix arriving late must not take it back.
                    if !hasCenteredOnUser { hasCenteredOnUser = true }
                }
            )
            .ignoresSafeArea()

            // Filter Button Base (Top-Left, symmetrically aligned with right controls)
            VStack(spacing: 8) {
                VStack(spacing: 8) {
                    // Layer chips first, directly under the status bar; the filter and
                    // location buttons sit below them. Shown during navigation too.
                    // The overlay respects the safe area, so 0 puts the row right under the
                    // status bar and Dynamic Island.
                    LayerChipRow(activeLayer: store.activeLayer) { store.selectLayer($0) }

                    // Spacing stays at or below the interior VStack's 12pt so any controls
                    // stacked on the right read as separate shapes at rest.
                    // These buttons answer a press with interactive glass (it swells and
                    // lightens the glyph); the layer chips above shrink their content instead,
                    // since interactive glass would push a chip into its 8-pt gap
                    // (`LayerChipStyle`). The two looks differ on purpose.
                    GlassEffectContainer(spacing: 12) {
                        HStack(alignment: .top) {
                            Button {
                                openFilters()
                            } label: {
                                Image(systemName: "line.3.horizontal.decrease")
                                    // Fixed: the glyph sits in a 50-pt glass circle that does not grow.
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 50, height: 50)
                                    .glassEffect(.regular.interactive(), in: .circle)
                                    // How many filters are on, as a number: the tint that used to say
                                    // "some" is the colour of Nearest and the chosen layer chip too.
                                    // Not on a layer they do not touch: the number would promise a
                                    // narrowing that is not there (design review S33).
                                    .overlay(alignment: .topTrailing) {
                                        if activeFilterCount > 0 && filtersApply { filterCountBadge }
                                    }
                            }
                            .buttonStyle(.plain)
                            .matchedTransitionSource(id: Self.filtersTransitionID, in: mapNamespace)
                            .accessibilityLabel(String(localized: "a11y_filter", defaultValue: "Filter"))
                            // A fixed glyph, so below the accessibility sizes the large content viewer shows it big.
                            .accessibilityShowsLargeContentViewer {
                                Label(String(localized: "a11y_filter", defaultValue: "Filter"),
                                      systemImage: "line.3.horizontal.decrease")
                            }
                            .accessibilityValue(
                                activeFilterCount == 0 || !filtersApply
                                    ? ""
                                    : String(localized: "a11y_filter_active_count",
                                             defaultValue: "\(activeFilterCount) active"))
                            .accessibilityHint(
                                filtersApply
                                    ? ""
                                    : String(localized: "filter_toilets_only_note",
                                             defaultValue: "Filters apply to toilets only."))
                            .padding(.leading, 10)

                            Spacer()

                            VStack(spacing: 12) {
                                Button {
                                    cycleLocationMode()
                                } label: {
                                    // Outline, filled, or with the arrow: the mode the map is in. Slashed
                                    // when only Settings can turn location on. Not before the first
                                    // ask: that tap still shows the system prompt.
                                    Image(systemName: locationSymbol)
                                        // Fixed: the glyph sits in a 50-pt glass circle that does not grow.
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(AppTheme.brandText)
                                        .frame(width: 50, height: 50)
                                        .glassEffect(.regular.interactive(), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .sensoryFeedback(.impact(weight: .light), trigger: myLocationFeedback)
                                .accessibilityLabel(String(localized: "a11y_my_location", defaultValue: "My Location"))
                                .accessibilityShowsLargeContentViewer {
                                    Label(String(localized: "a11y_my_location", defaultValue: "My Location"),
                                          systemImage: locationSymbol)
                                }
                                .accessibilityValue(locationValue)
                                .accessibilityHint(locationHint)
                            }
                            .padding(.trailing, 10)
                        }
                    }
                }
                // A route is fitted below this. The map ignores the safe area, so a global
                // y is a y on the map.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
                    topObstruction = $0
                }

                #if DEBUG
                // Says the build is not on production; constant, so it moves nothing below it.
                BackendBadge()
                #endif

                // Under the buttons, so showing or hiding it moves nothing above it.
                mapNotice

                Spacer()
            }

            // Navigation Panel + Nearest Button (Bottom)
            VStack {
                Spacer()

                // The way back from a report, which hides the toilet here (design review S29).
                HiddenPinNoticeBanner()

                // In-app navigation states
                switch navigationService.state {
                case .loading:
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(AppTheme.brandText)
                        Text(String(localized: "nav_loading", defaultValue: "Finding route…"))
                            .font(AppTheme.subheadlineFont.weight(.medium))
                        Spacer()
                        Button {
                            navigationService.stopNavigation()
                            navigationLiveActivityManager.stopNavigation()
                        } label: {
                            // Plain fill, not glass: the panel behind it is already
                            // glass and the system doesn't render glass on glass.
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                // Color.secondary: the hierarchical .secondary in a Button takes the tint.
                                .foregroundStyle(Color.secondary)
                                .frame(width: 28, height: 28)
                                .background(.quaternary, in: Circle())
                                // The circle stays 28 pt; the tap area is 44.
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(.rect)
                        }
                        // It cancels the search; "Done" says nothing about what it ends.
                        .accessibilityLabel(String(localized: "nav_cancel_search", defaultValue: "Cancel Route Search"))
                        .accessibilityShowsLargeContentViewer {
                            Label(String(localized: "nav_cancel_search", defaultValue: "Cancel Route Search"), systemImage: "xmark")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: .rect(cornerRadius: 14))
                    .padding(.horizontal)
                    .transition(navTransition)

                case .navigating:
                    NavigationPanelView(
                        navigationService: navigationService,
                        onStop: {
                            navigationService.stopNavigation()
                            navigationLiveActivityManager.stopNavigation()
                        }
                    )
                    .padding(.horizontal)
                    .transition(navTransition)

                case .arrived:
                    arrivedBanner
                        .padding(.horizontal)
                        .transition(navTransition)

                case .error(let message):
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            // The message says it, and it is announced.
                            .accessibilityHidden(true)
                        Text(message)
                            .font(AppTheme.subheadlineFont)
                            .lineLimit(3)
                        Spacer()
                        Button {
                            navigationService.stopNavigation()
                            navigationLiveActivityManager.stopNavigation()
                        } label: {
                            Text("OK")
                                .font(AppTheme.captionFont.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(AppTheme.brandFill, in: Capsule())
                                // Nearest is hidden while this shows, so this is the way back to
                                // it: a 44-pt target around the small pill.
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(.rect)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: .rect(cornerRadius: 14))
                    .padding(.horizontal)
                    .transition(navTransition)

                case .idle:
                    EmptyView()
                }

                if navigationService.state == .idle {
                    HStack {
                        Spacer()
                        // Searching from the tap on: while the prompt or the first fix is awaited, too.
                        let isSearchingNearest = isFindingNearest || locationGate.waiting == .nearest
                        Button {
                            focusOnNearestToilet()
                        } label: {
                            Label(
                                isSearchingNearest
                                    ? String(localized: "nearest_searching", defaultValue: "Searching…") : String(localized: "map_nearest", defaultValue: "Nearest"),
                                systemImage: "location.magnifyingglass"
                            )
                            .font(.headline)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(AppTheme.brandFill)
                        .disabled(isSearchingNearest)
                        .accessibilityLabel(String(localized: "a11y_find_nearest", defaultValue: "Nearest Toilet"))
                        // The label is fixed, so say why the button is dimmed.
                        .accessibilityValue(isSearchingNearest ? String(localized: "nearest_searching", defaultValue: "Searching…") : "")
                        .padding()
                    }
                }
            }
            .animation(Motion.respecting(reduceMotion, Motion.softSpring), value: navigationService.state)
            // Arriving is the outcome of the walk, so it gets the success haptic, with the banner
            // and the announcement. It used to play only on Done, which just closes the banner.
            // Stopping mid-walk is felt as the panel goes.
            .sensoryFeedback(trigger: navigationService.state) { old, new in
                if new == .arrived { return .success }
                if old == .navigating && new == .idle { return .impact(weight: .medium) }
                return nil
            }
            .resultFeedback(nearestFeedback)
        }
        // The ZStack keeps to the safe area: what is below its top edge is the full sheet.
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.bottom } action: {
            sheetFullHeight = $0
        }
        .sheet(item: openCard, onDismiss: cardDidClose) { card in
            // A toilet keeps its full card. A drinking-water or baby-changing pin gets the
            // compact one, built from its tile (no `/toilets/:id` request).
            MapCardSheet(
                place: card.place, firstDetent: Self.cardDetent(for: card.place), fullHeight: sheetFullHeight,
                task: $cardTask, isSigningIn: $cardIsSigningIn, placeCardFit: $placeCardFit)
                .environmentObject(store)
                // The map is usable behind the card but cannot present anything over it.
                .modifier(MapAlerts(alert: $alert, gate: locationGate, isActive: selectedToilet != nil))
        }
        .onChange(of: mapFilterSignature) { _, _ in
            Task { await store.refreshVisibleMapForFilters() }
        }
        .sheet(isPresented: $showingFilters) {
            FilterSheetView()
                .environmentObject(store)
                .presentationDetents([.medium, .large])
                // Still a sheet with its detents; it opens from the button and closes into it, so
                // it reads as that button's panel (design review P11). The system makes the zoom a
                // fade under Reduce Motion.
                .navigationTransition(.zoom(sourceID: Self.filtersTransitionID, in: mapNamespace))
        }
        .modifier(MapAlerts(alert: $alert, gate: locationGate, isActive: selectedToilet == nil))
        .onAppear {
            requestInitialLocation()
        }
        .onReceive(locationManager.$lastLocation.compactMap { $0 }) { location in
            if !hasCenteredOnUser {
                hasCenteredOnUser = true
                centerOnFirstFix(location)
            }
            // Forward location to navigation service (throttled to every 3s)
            if navigationService.state == .navigating,
               Date().timeIntervalSince(lastNavLocationUpdate) >= 3 {
                lastNavLocationUpdate = Date()
                Task {
                    await navigationService.updateLocation(location)
                    updateNavigationLiveActivity()
                }
            }
        }
        .onReceive(locationManager.$lastError.compactMap { $0 }) { error in
            // Core Location reports this while it is still looking for a fix, mostly at a cold
            // start. It is not a failure: a waiting action goes on, and the gate's own timeout
            // explains it if no fix ever comes.
            if let clError = error as? CLError, clError.code == .locationUnknown { return }
            if let clError = error as? CLError, clError.code == .denied {
                // Uživatel cíleně zamítl polohu, nebudeme mu to cpát do Error alertu.
            } else {
                alert = AlertText(
                    title: String(localized: "location_error_title", defaultValue: "Location Unavailable"),
                    message: error.localizedDescription)
            }
            locationGate.cancel()
            isFindingNearest = false
            nearestRequestID = nil
        }
        // `onChange`, not `onReceive`: `@Published` publishes before it stores, so a clear from the
        // sink would be overwritten by the place, and a rebuilt map would jump back to it.
        // `initial`: one chosen while the map was not there.
        .onChange(of: store.highlightedPlace, initial: true) { _, place in
            guard let place else { return }
            store.highlightedPlace = nil
            focus(on: place)
        }
        .onReceive(store.$highlightedToilet.compactMap { $0 }) { toilet in
            // A search result: the same zoom as before, but above its card rather than under it.
            select(toilet, camera: .focus(
                toilet.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
            store.highlightedToilet = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .startInAppNavigation)) { notification in
            // The fix the card's gate waited for. `lastLocation` is still the older one it turned
            // down (or nil, right after the permission prompt) while the gate runs the action:
            // `@Published` publishes before it stores.
            guard let toilet = notification.userInfo?["toilet"] as? Toilet,
                  let userLocation = notification.userInfo?["origin"] as? CLLocation ?? locationManager.lastLocation
            else { return }
            startWalk(to: toilet, from: userLocation)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showRunningNavigation)) { _ in
            // A tap on the Live Activity asks to see the walk.
            guard navigationService.state != .idle else { return }
            uncoverNavigationPanel()
        }
        // `onChange`, not `onReceive`: `@Published` publishes before it stores, so a clear from the
        // sink would be overwritten by the request. `initial`: one made while the map was not there.
        .onChange(of: store.pendingShortcutRequest, initial: true) { _, request in
            guard let request else { return }
            store.pendingShortcutRequest = nil
            switch request {
            case .navigateToNearest: navigateToNearestFromShortcut()
            }
        }
        .onChange(of: navigationService.state) { _, newState in
            handleNavigationStateChange(newState)
        }
        .onChange(of: navigationService.instructionChange) {
            // A walker with VoiceOver on does not look at the panel, so the next turn is spoken: a
            // step passed, or a new route after a detour that starts differently. The first route
            // announces itself when it is found (`handleNavigationStateChange`).
            guard navigationService.state == .navigating, let step = navigationService.currentStep else { return }
            announce(step.instruction, urgent: true)
        }
        .onChange(of: navigationService.isRerouting) { _, isRerouting in
            // The panel says it; a walker who cannot see it learns they left the route.
            guard isRerouting, navigationService.state == .navigating else { return }
            announce(String(localized: "nav_rerouting", defaultValue: "Rerouting…"))
        }
    }



    private var locationSymbol: String {
        LocationFollow.symbol(for: trackingMode, isBlocked: locationManager.isBlocked)
    }

    private var locationValue: String {
        if locationManager.isBlocked {
            return String(localized: "location_off_title", defaultValue: "Location Is Off")
        }
        switch trackingMode {
        case .follow:
            return String(localized: "a11y_my_location_following", defaultValue: "Following Your Location")
        case .followWithHeading:
            return String(localized: "a11y_my_location_heading", defaultValue: "Following Your Location and Direction")
        default:
            return ""
        }
    }

    /// What the next tap does: the button's glyph changes, and VoiceOver and Voice Control users are
    /// told where it leads.
    private var locationHint: String {
        guard !locationManager.isBlocked else { return "" }
        switch trackingMode {
        case .follow:
            // Without a compass the next tap ends following instead of turning the map.
            if LocationFollow.afterTap(.follow) == .none {
                return String(localized: "a11y_my_location_hint_stop", defaultValue: "Stops following your location.")
            }
            return String(localized: "a11y_my_location_hint_follow", defaultValue: "Turns the map with the direction you face.")
        case .followWithHeading:
            return String(localized: "a11y_my_location_hint_heading", defaultValue: "Keeps north at the top.")
        default:
            return String(localized: "a11y_my_location_hint_start", defaultValue: "Centers the map on you and follows you.")
        }
    }

    /// The slot under the buttons: "Zoom in to see Drinking water" while the active layer is
    /// below the tile range, otherwise why it has nothing on the map (loading, or nothing
    /// here). Its own stack, so its fade never reaches the chips' transaction.
    private var mapNotice: some View {
        VStack(spacing: 0) {
            if let hintLayer = store.zoomHintLayer {
                Label(zoomHintText(for: hintLayer), systemImage: "plus.magnifyingglass")
                    // A switch between two layers that both need it swaps the name at once:
                    // the default crossfade drew both names over each other.
                    .contentTransition(.identity)
                    .modifier(MapNoticeCapsule())
                    .accessibilityIdentifier("map.layerZoomHint")
                    .transition(noticeTransition)
            } else if let text = layerStatusText(shownLayerStatus) {
                Group {
                    switch shownLayerStatus {
                    case .loading:
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(text)
                        }
                    case .failed:
                        // No spinner: it is stopped, and the retry runs by itself.
                        Label(text, systemImage: "exclamationmark.triangle")
                    default:
                        Label(text, systemImage: "mappin.slash")
                    }
                }
                .contentTransition(.identity)
                .modifier(MapNoticeCapsule())
                .accessibilityIdentifier("map.layerStatus")
                .transition(noticeTransition)
            }
        }
        .animation(Motion.quickFade, value: store.zoomHintLayer)
        .animation(Motion.quickFade, value: shownLayerStatus)
        .task(id: store.layerStatus) {
            let status = store.layerStatus
            guard status != shownLayerStatus else { return }
            switch (shownLayerStatus, status) {
            case (_, .idle):
                shownLayerStatus = .idle
            case (.loading(let shown), .empty(let layer)) where shown == layer,
                 (.loading(let shown), .failed(let layer)) where shown == layer,
                 (.failed(let shown), .empty(let layer)) where shown == layer:
                // The load being shown just ended: say so in place.
                shownLayerStatus = status
            case (.failed(let shown), .loading(let layer)) where shown == layer:
                // The retry is running: "Trying again" already says so, and a spinner for a
                // moment would only flicker.
                break
            case (.empty(let shown), .loading(let layer)) where shown == layer:
                // A pan across an area already known to be empty keeps saying so while the
                // next tiles come in; only a slow load turns it into "Loading".
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                shownLayerStatus = status
            default:
                // A notice about another layer goes at once; this one only shows if it lasts,
                // so a fast network or a cached tile never flashes it.
                shownLayerStatus = .idle
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                shownLayerStatus = status
            }
        }
        // The notices are what explains an empty map; VoiceOver hears them after the chip.
        .onChange(of: store.zoomHintLayer) { _, layer in
            if let layer { announce(zoomHintText(for: layer)) }
        }
        .onChange(of: shownLayerStatus) { _, status in
            if let text = layerStatusText(status) { announce(text) }
        }
    }

    /// The navigation panels rise from the bottom edge; under Reduce Motion they fade in place.
    private var navTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private static let filtersTransitionID = "filters"

    /// Opacity alone under Reduce Motion: the scale is movement.
    private var noticeTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96))
    }

    private func zoomHintText(for layer: PlaceCategory) -> String {
        String(format: String(localized: "layer_zoom_hint", defaultValue: "Zoom in to see %@"), layer.label)
    }

    private func layerStatusText(_ status: DataStore.LayerStatus) -> String? {
        switch status {
        case .idle:
            return nil
        case .loading(.toilet):
            return String(localized: "layer_loading_toilet", defaultValue: "Loading toilets…")
        case .loading(.water):
            return String(localized: "layer_loading_water", defaultValue: "Loading drinking water…")
        case .loading(.changing):
            return String(localized: "layer_loading_changing", defaultValue: "Loading baby changing…")
        case .empty(.toilet):
            // An empty toilet map says nothing: the request is in flight or done.
            return nil
        case .failed(.toilet):
            return String(localized: "layer_failed_toilet", defaultValue: "Toilets can't load. Retrying…")
        case .empty(.water):
            return String(localized: "layer_empty_water", defaultValue: "No drinking water spots here yet")
        case .empty(.changing):
            return String(localized: "layer_empty_changing", defaultValue: "No baby changing spots here yet")
        case .failed(.water):
            return String(localized: "layer_failed_water", defaultValue: "Couldn't load drinking water. Trying again…")
        case .failed(.changing):
            return String(localized: "layer_failed_changing", defaultValue: "Couldn't load baby changing. Trying again…")
        }
    }

    private func announce(_ string: String, urgent: Bool = false) {
        VoiceOverAnnouncement.post(string, urgent: urgent)
    }

    private var arrivedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
                // The title says it, and the arrival is announced.
                .accessibilityHidden(true)
            // The same words as the Live Activity and the announcement. No "0 m" under it: arriving
            // is the whole message.
            Text(String(localized: "nav_arrive", defaultValue: "You have arrived"))
                .font(AppTheme.subheadlineFont.weight(.bold))
            Spacer()
            Button {
                navigationService.stopNavigation()
                navigationLiveActivityManager.stopNavigation()
            } label: {
                Text(String(localized: "nav_dismiss", defaultValue: "Done"))
                    .font(AppTheme.subheadlineFont.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(AppTheme.brandFill, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    /// Always include the selected toilet and the navigation destination on the map, even if
    /// they don't match active filters, the latest server-side cluster response or the
    /// active layer (switching layers during navigation took the destination's pin away and
    /// left the route ending on an empty map).
    private var visibleMapFeatures: [MapFeature] {
        var features = store.mapFeatures
        for var pinned in [selectedToilet, navigationDestinationToilet].compactMap({ $0 }) {
            let present = features.contains { feature in
                guard case .pin(let toilet) = feature else { return false }
                return toilet.id == pinned.id
            }
            guard !present else { continue }
            // Drawn as the layer it was picked in only while that layer is the active one;
            // otherwise as what it is.
            if pinned.presentation?.layer != store.activeLayer { pinned.presentation = nil }
            features.append(.pin(pinned))
        }
        return features
    }

    /// First detent of the toilet card. The camera keeps a selected pin above it.
    private static let toiletCardDetent: CGFloat = 0.55
    /// The highest the card of a place rests. It is fitted to its content (`MapCardSheet`) and
    /// usually stops lower; this is enough for the whole card of a water point with hours, a tag
    /// and the potability notice, laid out like a toilet's card.
    private static let placeCardDetent: CGFloat = 0.7

    private static func cardDetent(for toilet: Toilet) -> CGFloat {
        toilet.resolvedCategory == .toilet ? toiletCardDetent : placeCardDetent
    }

    /// The open card as a sheet item. Every place has the same identity here, so a pin tapped
    /// while a card is open swaps the card's content in place instead of closing and reopening
    /// the sheet (design review S6).
    private struct OpenCard: Identifiable {
        let place: Toilet
        var id: String { "card" }
    }

    private var openCard: Binding<OpenCard?> {
        Binding(
            get: { selectedToilet.map(OpenCard.init) },
            set: { if $0 == nil { selectedToilet = nil } })
    }

    /// One sheet at a time: with a card open the filters replace it, once it has gone.
    private func openFilters() {
        if selectedToilet != nil {
            filtersAfterCard = true
            selectedToilet = nil
        } else {
            showingFilters = true
        }
    }

    private func cardDidClose() {
        // Its step and its sign-in sheet went with it.
        cardTask = nil
        cardIsSigningIn = false
        showFiltersAfterCard()
    }

    private func showFiltersAfterCard() {
        guard filtersAfterCard else { return }
        filtersAfterCard = false
        // A pin tapped while the card was going away opened a new one; that one wins.
        guard selectedToilet == nil else { return }
        showingFilters = true
    }

    private var mapFilterSignature: String {
        [
            store.filterIsFreeOnly ? "1" : "0",
            store.filterOpenNowOnly ? "1" : "0",
            String(store.filterMinimumRating),
            store.filterSelectedTypes.map(\.rawValue).sorted().joined(separator: ","),
            store.filterToiletStyle?.rawValue ?? "-",
            store.filterVenueTypes.map(\.rawValue).sorted().joined(separator: ","),
            store.filterWheelchairOnly ? "1" : "0",
            store.filterEurokeyOnly ? "1" : "0",
            store.filterBabyChangingOnly ? "1" : "0",
            store.filterBidetOnly ? "1" : "0",
            store.filterSinkOnly ? "1" : "0",
            store.filterChangingPlacesOnly ? "1" : "0",
            store.filterOstomyFriendlyOnly ? "1" : "0",
            store.filterSympatheticOnly ? "1" : "0",
        ].joined(separator: "|")
    }

    /// How many of the filter sheet's controls are away from their default. The type and place
    /// lists count once each, however many rows they hold.
    private var activeFilterCount: Int {
        store.filterState.labels.count
    }

    /// The filters are the toilets' (`/map/features` applies them in SQL); the tiles of the water and
    /// baby-changing layers are drawn without them.
    private var filtersApply: Bool {
        store.activeLayer == .toilet
    }

    /// Hidden from VoiceOver: the button's value already says the count.
    private var filterCountBadge: some View {
        Text(activeFilterCount, format: .number)
            .font(AppTheme.caption2Font.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(AppTheme.brandFill, in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 1.5) }
            .offset(x: 2, y: -2)
            .accessibilityHidden(true)
    }
}

extension MapScreen {
    fileprivate func requestInitialLocation() {
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.requestLocation()
        case .notDetermined:
            // Ask from onboarding or a location button, never just by opening the map.
            break
        default:
            break
        }
    }

    /// Asks the map for one camera move (`CameraRequest`). A newer request replaces one the map
    /// has not run yet. Under Reduce Motion the camera cross-fades instead of flying.
    fileprivate func moveCamera(_ target: CameraRequest.Target, cardDetent: CGFloat = 0) {
        cameraRequest = CameraRequest(
            target: target, cardDetent: cardDetent, animated: !reduceMotion, crossFades: reduceMotion)
    }

    /// The My Location button (design review N7). Off: it centers on the person and follows. MapKit
    /// keeps a zoom the person set closer than about 2 km, and only comes closer from farther away
    /// (it used to snap to 1 km at every tap). Following: the next tap adds the heading (where the
    /// device has a compass), and the one after goes back to north up. Without a
    /// fix the gate asks for permission, waits for the first fix, or explains that location is off.
    fileprivate func cycleLocationMode() {
        switch trackingMode {
        case .follow, .followWithHeading:
            trackingMode = LocationFollow.afterTap(trackingMode)
            myLocationFeedback += 1
        default:
            // Follow mode tracks MapKit's own dot, so any fix will do.
            locationGate.perform(.myLocation, needsCurrentFix: false) { _ in
                // The camera is placed now; a first fix must not pull it elsewhere.
                hasCenteredOnUser = true
                trackingMode = LocationFollow.afterTap(.none)
                myLocationFeedback += 1
            }
        }
    }

    /// A place chosen in Search (design review S50): the map goes there, with the toilets around it
    /// loading as for any pan. A toilet card left open would cover it, so it closes, unless it holds
    /// what the person typed (the same rule as a tap on the Live Activity).
    fileprivate func focus(on place: PlaceFocus) {
        abandonNearest()
        if cardTask == nil, !cardIsSigningIn { selectedToilet = nil }
        // The camera is placed now; a first fix arriving later must not pull it back.
        hasCenteredOnUser = true
        cameraRequest = CameraRequest.travel(
            to: place.coordinate, span: place.span, from: store.lastMapCenter,
            cardDetent: selectedToilet.map { Self.cardDetent(for: $0) } ?? 0, reduceMotion: reduceMotion)
        announce(
            String(
                format: String(localized: "search_place_shown_a11y", defaultValue: "Showing toilets near %@"),
                place.name),
            urgent: true)
    }

    /// The first fix of a launch (design review P7). Near where the map already is (the launch
    /// region is usually the last fix), the camera glides there; from farther away it cross-fades,
    /// so a launch never flies across the country, and under Reduce Motion it always fades.
    fileprivate func centerOnFirstFix(_ location: CLLocation) {
        cameraRequest = MapLaunchRegion.firstFixRequest(
            fix: location, mapCenter: store.lastMapCenter, reduceMotion: reduceMotion)
    }

    /// Opens a toilet's card and frames its pin above the card. One path for a pin tap,
    /// Nearest and a search result, so all three end the same way: pin marked, card open.
    fileprivate func select(_ toilet: Toilet, camera target: CameraRequest.Target) {
        // A pin or a search result chosen while Nearest is still waiting wins: its answer must
        // not swap the card the person is reading. (Nearest clears its own token first.)
        abandonNearest()
        selectedToilet = toilet
        // The camera is placed now; a first fix arriving later must not pull it off the card.
        hasCenteredOnUser = true
        moveCamera(target, cardDetent: Self.cardDetent(for: toilet))
    }

    /// Without a fix the gate asks for permission, waits for the first fix, or explains that
    /// location is off; the search starts once there is one. `thenNavigate` (the shortcut) walks
    /// to the toilet found instead of opening its card.
    fileprivate func focusOnNearestToilet(thenNavigate: Bool = false) {
        let requestID = UUID()
        nearestRequestID = requestID
        locationGate.perform(.nearest) {
            focusOnNearest(using: $0, requestID: requestID, thenNavigate: thenNavigate)
        }
    }

    /// "Navigate to the nearest toilet" from Siri, Spotlight or the Action button (design review
    /// S19). It is the Nearest button, so permission, a missing fix and no toilet nearby are
    /// answered the same way, and the button shows "Searching…" meanwhile.
    fileprivate func navigateToNearestFromShortcut() {
        switch navigationService.state {
        case .loading, .navigating:
            // Nearest is hidden during a walk, and the person picked this toilet themselves: the
            // shortcut shows that walk rather than dropping it for another.
            uncoverNavigationPanel()
            return
        case .arrived, .error:
            // The banner's Done or OK, which is what brings Nearest back.
            navigationService.stopNavigation()
            navigationLiveActivityManager.stopNavigation()
        case .idle:
            break
        }
        filtersAfterCard = false
        showingFilters = false
        focusOnNearestToilet(thenNavigate: true)
    }

    /// Closes what would cover the navigation panel: the filters, ones waiting for the card to
    /// close, and the card.
    fileprivate func uncoverNavigationPanel() {
        filtersAfterCard = false
        showingFilters = false
        // A step of the card or its sign-in sheet may hold what the person typed, and a close
        // from here skips the "Discard Changes?" question. The map tab is already forward; the
        // card stays as it was, and closing it shows the walk.
        guard cardTask == nil, !cardIsSigningIn else { return }
        selectedToilet = nil
    }

    /// The walk the card's Navigate starts, and the shortcut after Nearest.
    fileprivate func startWalk(to toilet: Toilet, from location: CLLocation) {
        navigationDestinationToilet = toilet
        locationManager.startNavigationTracking()
        Task {
            await navigationService.startNavigation(from: location.coordinate, to: toilet.coordinate)
            updateNavigationLiveActivity()
        }
    }

    /// Drops a Nearest that has not answered yet: its fix wait and its request.
    fileprivate func abandonNearest() {
        nearestRequestID = nil
        isFindingNearest = false
        if locationGate.waiting == .nearest { locationGate.cancel() }
    }

    fileprivate func focusOnNearest(using location: CLLocation, requestID: UUID, thenNavigate: Bool) {
        isFindingNearest = true
        Task { @MainActor in
            let nearest = await store.nearestToilet(to: location)
            // Something else was chosen, or Nearest was tapped again, while the request was out.
            guard nearestRequestID == requestID else { return }
            nearestRequestID = nil
            isFindingNearest = false
            guard let nearest else {
                alert = AlertText(
                    title: String(localized: "nearest_none_title", defaultValue: "No Toilet Found"),
                    message: String(
                        localized: "nearest_none_found",
                        defaultValue: "We couldn't find a toilet near you. Move the map or try the search."))
                return
            }
            if thenNavigate {
                // As the card's Navigate: no card over the panel, and the route frames the walk.
                TelemetryDeck.signal(Analytics.navigationStarted, parameters: ["source": "shortcut"])
                hasCenteredOnUser = true
                uncoverNavigationPanel()
                startWalk(to: nearest, from: location)
            } else {
                // Selected, so it is drawn as its own pin even inside a server cluster or on another
                // layer, and its card says how far it is. The camera shows both ends of the walk
                // (at least 300 m, so a toilet next door does not zoom to the street furniture).
                select(nearest, camera: .fit([location.coordinate, nearest.coordinate], minimumMeters: 300))
            }
            nearestFeedback = .success
            announce(String(
                format: String(localized: "nearest_found_a11y", defaultValue: "Nearest toilet: %1$@, %2$@ away"),
                nearest.displayName, LocaleFormat.spokenDistance(nearest.distance(to: location))), urgent: true)
        }
    }

    fileprivate func handleNavigationStateChange(_ state: NavigationState) {
        switch state {
        case .navigating:
            updateNavigationLiveActivity()
            if let route = navigationService.currentRoute, let step = navigationService.currentStep {
                announce(
                    String(localized: "nav_route_found_a11y",
                           defaultValue: "Route found, \(LocaleFormat.spokenDistance(route.totalDistance)). \(step.instruction)"),
                    urgent: true)
            }
        case .arrived:
            locationManager.stopNavigationTracking()
            navigationLiveActivityManager.finishNavigation()
            navigationDestinationToilet = nil
            announce(String(localized: "nav_arrive", defaultValue: "You have arrived"), urgent: true)
        case .error(let message):
            locationManager.stopNavigationTracking()
            navigationLiveActivityManager.stopNavigation()
            navigationDestinationToilet = nil
            announce(message, urgent: true)
        case .idle:
            locationManager.stopNavigationTracking()
            navigationLiveActivityManager.stopNavigation()
            navigationDestinationToilet = nil
        case .loading:
            break
        }
    }

    fileprivate func updateNavigationLiveActivity() {
        guard navigationService.state == .navigating,
              let destination = navigationDestinationToilet,
              navigationService.currentRoute != nil else { return }

        // The panel's figure, so the Lock Screen and the app never disagree, and the activity's
        // progress bar measures one thing from start to end.
        let distance = navigationService.remainingDistance
        let step = navigationService.currentStep

        if navigationLiveActivityManager.isActive,
           navigationLiveActivityManager.destinationID == destination.id {
            navigationLiveActivityManager.updateNavigation(distanceMeters: distance, step: step)
        } else {
            navigationLiveActivityManager.startNavigation(
                to: destination,
                initialDistance: distance,
                step: step
            )
        }
    }
}

/// The map's alerts: a location error, no toilet found nearby, and why location is off. The map
/// stays usable behind an open card, but nothing can be presented over the card from the map, so
/// both carry these and only one is active: the card while it is open, the map otherwise. A
/// message raised meanwhile waits for its host. A map that cannot load its toilets is not here: it
/// keeps its pins and retries by itself, so it gets a notice, not an alert (design review S39).
private struct MapAlerts: ViewModifier {
    @Binding var alert: AlertText?
    let gate: LocationGate
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .alert(
                alert?.title ?? "",
                isPresented: Binding(
                    get: { isActive && alert != nil },
                    set: { newValue in if !newValue { alert = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alert?.message ?? "")
            }
            .locationGateAlert(gate, isActive: isActive)
    }
}

/// The capsule of the notices under the map buttons (zoom hint, layer loading or empty).
private struct MapNoticeCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(AppTheme.footnoteFont.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .combine)
    }
}
