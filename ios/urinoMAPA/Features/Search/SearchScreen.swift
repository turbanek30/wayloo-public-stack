import CoreLocation
import SwiftUI
import TelemetryDeck

struct SearchScreen: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var locationManager = LocationManager.shared
    /// Holds "Allow Location" while the permission prompt or the first fix is awaited, and says why
    /// when location is off (`LocationGate`).
    @StateObject private var locationGate = LocationGate()
    @State private var searchText = ""
    @State private var selectedType: ToiletType? = nil
    @State private var selectedVenue: VenueType? = nil
    @State private var freeOnly = false
    @State private var accessibleOnly = false
    @State private var babyOnly = false
    @State private var showingFilters = false
    @FocusState private var isSearchFocused: Bool
    var onSelectToilet: (Toilet) -> Void = { _ in }
    /// A place was chosen: the map goes there and shows the toilets around it.
    var onSelectPlace: (PlaceFocus) -> Void = { _ in }

    /// Cities, addresses and businesses MapKit completes the typing to, above the toilets
    /// (design review S50). The toilet search below is the Worker's and does not know about them.
    @StateObject private var places = PlaceSearch()
    /// The suggestion being turned into a coordinate: its row shows a spinner, and the others wait.
    @State private var resolvingPlaceID: String?
    @State private var placeFailed = false
    @State private var placeTask: Task<Void, Never>?

    // Server-side search: `store.toilets` holds only the current map viewport, so
    // filtering it locally would silently miss anything outside it. Filter chips are
    // forwarded as query parameters and applied in SQL alongside the map filters.
    @State private var phase: SearchPhase = .idle
    /// A newer query is running while the answer to the last one stays on screen.
    @State private var isRefreshing = false
    @State private var searchTask: Task<Void, Never>?
    /// Whether this tab is the one on screen. The tab stays alive behind the others, and a search
    /// started for a change made on the map would only cost the Worker a query nobody reads.
    @State private var isVisible = false
    /// Something changed while the tab was away (or a search was cut short): ask again on return.
    @State private var needsRefresh = true

    private var filterState: MapFilterState { store.filterState }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The list under an empty field is "nearest to you", which needs a position. Without one it
    /// would be fifty toilets from all over the world in alphabetical order.
    private var needsLocation: Bool {
        trimmedQuery.isEmpty && locationManager.lastLocation == nil
    }

    /// Place rows lead the list. Under an empty field there are none: the list is the nearest toilets.
    private var showsPlaces: Bool {
        !trimmedQuery.isEmpty && !places.suggestions.isEmpty
    }

    /// A chip of this tab is on (the map's own filters are `filterState`).
    private var hasChipFilters: Bool {
        freeOnly || accessibleOnly || babyOnly || selectedType != nil || selectedVenue != nil
    }

    private var isFiltering: Bool { hasChipFilters || !filterState.isDefault }

    /// What the results area shows. One value, so the change between two of them can be animated.
    private enum Area: Equatable {
        case locationPrompt, loading, empty, results, failed
    }

    private var area: Area {
        if needsLocation { return .locationPrompt }
        switch phase {
        case .idle, .loading: return .loading
        case .loaded(let toilets): return toilets.isEmpty ? .empty : .results
        case .failed: return .failed
        }
    }

    private func runSearch(debounce: Bool = false) {
        searchTask?.cancel()
        guard isVisible else {
            needsRefresh = true
            return
        }
        guard !needsLocation else {
            // The prompt for a position stands in for the list, and the first fix runs the search.
            isRefreshing = false
            return
        }
        needsRefresh = false
        searchTask = Task {
            // Debounce: one request when typing settles, not one per keystroke. A chip tap or a
            // retry has nothing to wait for.
            if debounce {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            switch phase {
            case .loaded:
                // The answer to the last query stays until the next one comes (the spinner in the
                // chip row says so), instead of the list going blank between two letters.
                isRefreshing = true
            case .idle, .loading, .failed:
                phase = .loading
            }
            defer {
                // Only the newest search puts the spinner away: a cancelled one has been replaced by
                // one that is about to turn it on.
                if !Task.isCancelled { isRefreshing = false }
            }
            do {
                let found = try await store.searchToilets(
                    query: searchText,
                    near: locationManager.lastLocation,
                    extraFilters: (
                        freeOnly: freeOnly,
                        accessibleOnly: accessibleOnly,
                        babyOnly: babyOnly,
                        type: selectedType,
                        venue: selectedVenue
                    )
                )
                guard !Task.isCancelled else { return }
                phase = .loaded(found)
            } catch {
                guard !Task.isCancelled, !SearchFailure.isCancellation(error) else { return }
                phase = .failed(SearchFailure(error))
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chipRow

                if !filterState.isDefault {
                    mapFiltersRow
                        .transition(.opacity)
                }

                content
                    .frame(maxHeight: .infinity)
            }
            .animation(reduceMotion ? nil : Motion.quickFade, value: filterState.isDefault)
            .navigationTitle(String(localized: "search_navigation_title", defaultValue: "Search"))
            .navigationBarTitleDisplayMode(.inline)
            // No placement: on a tab with the search role, iOS 26 puts the field where it puts the
            // tab's search button, and a fixed drawer overrode that.
            .searchable(
                text: $searchText,
                prompt: String(localized: "search_prompt", defaultValue: "Search toilets or places")
            )
            .searchFocused($isSearchFocused)
        }
        .sheet(isPresented: $showingFilters) {
            FilterSheetView()
                .environmentObject(store)
                .presentationDetents([.medium, .large])
        }
        .locationGateAlert(locationGate)
        .onAppear {
            isVisible = true
            switch locationManager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                locationManager.requestLocation()
            case .notDetermined:
                // Searching a city also works when onboarding location access was skipped.
                break
            default: break
            }
            if needsRefresh || phase.results?.isEmpty ?? true { runSearch() }
            // Cleared when the tab went away; the text is still in the field.
            places.update(query: searchText, near: store.lastMapCenter)
            focusSearchField()
        }
        .onChange(of: searchText) { _, newValue in
            if newValue.count == 1 {
                TelemetryDeck.signal(Analytics.searchStarted)
            }
            // Only typing waits for a pause. Emptying the field brings the nearest list back at once.
            runSearch(debounce: !newValue.isEmpty)
            // The places wait for the same pause (`PlaceSearch`); a new word is a new try.
            placeFailed = false
            places.update(query: newValue, near: store.lastMapCenter)
        }
        // Filter chips are server-side parameters now, so re-query when they change.
        .onChange(of: [freeOnly, accessibleOnly, babyOnly]) { _, _ in runSearch() }
        .onChange(of: selectedType) { _, _ in runSearch() }
        .onChange(of: selectedVenue) { _, _ in runSearch() }
        // The map's filters too: they are in every query, and the sheet is opened from here.
        .onChange(of: filterState) { _, _ in runSearch() }
        // The nearest list waits for a position; the first fix (or the answer to the permission
        // prompt) is what runs it.
        .onChange(of: locationManager.lastLocation != nil) { _, hasFix in
            if hasFix { runSearch() }
        }
        .task(id: store.filterOpenNowOnly && scenePhase == .active) {
            guard store.filterOpenNowOnly && scenePhase == .active else { return }
            while !Task.isCancelled {
                let delay = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                runSearch()
            }
        }
        .onDisappear {
            isVisible = false
            // A search cut short leaves nothing to show, so it is asked again on return.
            if isRefreshing || phase == .loading { needsRefresh = true }
            searchTask?.cancel()
            placeTask?.cancel()
            resolvingPlaceID = nil
            places.clear()
            isRefreshing = false
            if phase == .loading { phase = .idle }
            isSearchFocused = false
        }
        .onChange(of: phase) { _, newPhase in announce(newPhase) }
        .onChange(of: phase.results?.count) { _, count in
            if let count {
                TelemetryDeck.signal(Analytics.searchResultsShown, parameters: ["resultCount": String(count)])
            }
        }
    }

    /// The field is what the tab is for, so it takes the keyboard as the tab opens. Not on an iPad:
    /// there the keyboard would cover half of the list at once, and the field is one tap away.
    private func focusSearchField() {
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        isSearchFocused = true
    }

    /// What replaced the list is not on any element VoiceOver is looking at, so it is spoken.
    private func announce(_ phase: SearchPhase) {
        switch phase {
        case .loaded(let toilets):
            VoiceOverAnnouncement.post(
                toilets.isEmpty
                    ? String(localized: "search_empty_title", defaultValue: "No Results")
                    : String(localized: "search_results_count", defaultValue: "\(toilets.count) results"))
        case .failed(let failure):
            VoiceOverAnnouncement.post(Self.failureTitle(failure))
        case .idle, .loading:
            break
        }
    }

    /// Back to no filters at all: the map's and this tab's own chips.
    private func resetAllFilters() {
        selectedType = nil
        selectedVenue = nil
        freeOnly = false
        accessibleOnly = false
        babyOnly = false
        store.resetFilters()
    }

    // MARK: - Chips

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // First, because it is what takes everything off again.
                chipButton(
                    label: String(localized: "filter_all"), symbol: "magnifyingglass", isActive: !isFiltering
                ) {
                    resetAllFilters()
                }

                chipButton(
                    label: String(localized: "label_free", defaultValue: "Free"), symbol: "creditcard.fill",
                    isActive: freeOnly || store.filterIsFreeOnly
                ) {
                    toggle($freeOnly, alongside: \.filterIsFreeOnly)
                }

                chipButton(
                    label: String(localized: "access_wheelchair"), symbol: "figure.roll",
                    isActive: accessibleOnly || store.filterWheelchairOnly
                ) {
                    toggle($accessibleOnly, alongside: \.filterWheelchairOnly)
                }

                chipButton(
                    label: String(localized: "access_baby"), symbol: "stroller.fill",
                    isActive: babyOnly || store.filterBabyChangingOnly
                ) {
                    toggle($babyOnly, alongside: \.filterBabyChangingOnly)
                }

                placeMenu
            }
            .padding(.horizontal)
            // The chips are 44 pt tall for taps (`chipLabel`), so less room around them.
            .padding(.vertical, 3)
        }
        // At the end of the row, out of the chips' way, while the next answer is on its way.
        .overlay(alignment: .trailing) {
            if isRefreshing {
                InlineSpinner()
                    .padding(8)
                    .background(.regularMaterial, in: Circle())
                    .padding(.trailing)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.quickFade, value: isRefreshing)
    }

    /// A chip for something the map filters by too. It is lit when either is on, and then a tap
    /// turns both off: a chip that looks on but cannot be switched off, or one that does nothing
    /// because the map already filters, is what this replaces.
    private func toggle(_ chip: Binding<Bool>, alongside mapFilter: ReferenceWritableKeyPath<DataStore, Bool>) {
        if store[keyPath: mapFilter] {
            store[keyPath: mapFilter] = false
            chip.wrappedValue = false
        } else {
            chip.wrappedValue.toggle()
        }
    }

    /// The kind of place and the special places in one menu: fifteen chips in a row hid most of
    /// themselves behind the edge of the screen, and each of the two lists is a choice of one.
    private var placeMenu: some View {
        let title = String(localized: "filter_kind_section", defaultValue: "Kind of Place")
        let selection = [selectedType?.label, selectedVenue?.label].compactMap { $0 }.joined(separator: ", ")
        let isActive = selectedType != nil || selectedVenue != nil
        return Menu {
            // Submenus, one per list: inline, both lists showed an "All" with no heading to tell them apart.
            Picker(title, selection: $selectedType) {
                Text(String(localized: "filter_all", defaultValue: "All")).tag(ToiletType?.none)
                ForEach(ToiletType.allCases) { type in
                    Label(type.label, systemImage: type.symbolName).tag(ToiletType?.some(type))
                }
            }
            .pickerStyle(.menu)
            Picker(String(localized: "venue_section", defaultValue: "Special Places"), selection: $selectedVenue) {
                Text(String(localized: "filter_all", defaultValue: "All")).tag(VenueType?.none)
                ForEach(VenueType.allCases) { venue in
                    Label(venue.label, systemImage: venue.symbolName).tag(VenueType?.some(venue))
                }
            }
            .pickerStyle(.menu)
        } label: {
            chipLabel(
                isActive ? selection : title,
                symbol: selectedType?.symbolName ?? selectedVenue?.symbolName ?? "mappin.and.ellipse",
                isActive: isActive, trailingSymbol: "chevron.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        // The chip says what is chosen; VoiceOver and Voice Control also get what it is a choice of.
        .accessibilityLabel(title)
        .accessibilityValue(isActive ? selection : String(localized: "filter_all", defaultValue: "All"))
        .accessibilityInputLabels(isActive ? [title, selection] : [title])
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func chipButton(
        label: String, symbol: String, isActive: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            chipLabel(label, symbol: symbol, isActive: isActive)
        }
        .buttonStyle(.plain)
        // State is not the fill and weight alone: VoiceOver says "Selected".
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func chipLabel(
        _ label: String, symbol: String, isActive: Bool, trailingSymbol: String? = nil
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(label)
            if let trailingSymbol {
                Image(systemName: trailingSymbol)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .font(AppTheme.captionFont.weight(isActive ? .bold : .medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .chipSurface(isActive: isActive)
        // The pill stays as drawn; the tap area around it grows to 44 pt.
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    // MARK: - The map's filters

    /// What the map filters by, in the words of the filter sheet. The results below are narrowed by
    /// it whether the person ever opened the sheet or My Needs set it up, so it is said here, with
    /// the way to take it off.
    private var mapFiltersRow: some View {
        AdaptiveStack(spacing: 8) {
            Button {
                isSearchFocused = false
                showingFilters = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(localized: "Map Filters"))
                            .font(AppTheme.caption2Font)
                            .foregroundStyle(.secondary)
                        Text(filterState.labels.joined(separator: " · "))
                            .font(AppTheme.captionFont.weight(.semibold))
                            // Two lines are a reminder; at a large text size the whole list is read.
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button(String(localized: "filter_reset_defaults", defaultValue: "Reset Filters")) {
                store.resetFilters()
            }
            .font(AppTheme.captionFont.weight(.semibold))
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 12)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    // MARK: - Results

    private var content: some View {
        Group {
            if showsPlaces {
                placesAndToilets
            } else {
                switch area {
                case .locationPrompt:
                    locationPrompt
                case .loading:
                    placeholderList
                case .empty:
                    emptyState
                case .results:
                    resultsList(phase.results ?? [])
                case .failed:
                    if case .failed(let failure) = phase { failedState(failure) }
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.quickFade, value: area)
        .animation(reduceMotion ? nil : Motion.quickFade, value: showsPlaces)
    }

    // MARK: - Places

    /// One list for both answers, so a place never hides the toilets and the toilets' empty or failed
    /// state is a row under the places instead of a full-screen message over them.
    private var placesAndToilets: some View {
        List {
            Section {
                ForEach(places.suggestions) { suggestion in
                    Button {
                        choose(suggestion)
                    } label: {
                        PlaceSuggestionRow(suggestion: suggestion, isResolving: resolvingPlaceID == suggestion.id)
                    }
                    .tint(.primary)
                    // One at a time: a second tap while one is being looked up would race it.
                    .disabled(resolvingPlaceID != nil && resolvingPlaceID != suggestion.id)
                    .accessibilityHint(String(
                        localized: "search_place_hint", defaultValue: "Shows the toilets around this place on the map."))
                }
            } header: {
                Text(String(localized: "search_places_header", defaultValue: "Places"))
            } footer: {
                if placeFailed {
                    Text(String(
                        localized: "search_place_failed",
                        defaultValue: "Couldn't open that place. Try again in a moment."))
                }
            }

            Section {
                switch area {
                case .results:
                    rows(phase.results ?? [])
                case .loading, .locationPrompt:
                    ForEach(0..<3, id: \.self) { index in
                        SearchPlaceholderRow()
                            .shimmering(announced: index == 0)
                    }
                case .empty:
                    inlineEmpty
                case .failed:
                    if case .failed(let failure) = phase { inlineFailed(failure) }
                }
            } header: {
                Text(String(localized: "layer_toilets", defaultValue: "Toilets"))
            }
        }
        .listStyle(.plain)
    }

    /// The empty state of the toilets, as a row: the places above it are results too.
    private var inlineEmpty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "search_empty_title", defaultValue: "No Results"))
                .font(AppTheme.subheadlineFont.weight(.semibold))
            Text(String(localized: "search_empty_description", defaultValue: "Try a different search or filter."))
                .font(AppTheme.metaFont)
                .foregroundStyle(.secondary)
            if isFiltering {
                Button(String(localized: "filter_reset_defaults", defaultValue: "Reset Filters")) { resetAllFilters() }
                    .font(AppTheme.captionFont.weight(.semibold))
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func inlineFailed(_ failure: SearchFailure) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.failureTitle(failure))
                .font(AppTheme.subheadlineFont.weight(.semibold))
            Text(Self.failureMessage(failure))
                .font(AppTheme.metaFont)
                .foregroundStyle(.secondary)
            Button(String(localized: "search_retry", defaultValue: "Try Again")) { runSearch() }
                .font(AppTheme.captionFont.weight(.semibold))
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    /// Looks the suggestion up and hands the place to the map. A lookup that fails says so under the
    /// places, once, and leaves the rows to try again.
    private func choose(_ suggestion: PlaceSuggestion) {
        guard resolvingPlaceID == nil else { return }
        isSearchFocused = false
        placeFailed = false
        resolvingPlaceID = suggestion.id
        placeTask = Task {
            defer { if !Task.isCancelled { resolvingPlaceID = nil } }
            do {
                let place = try await places.resolve(suggestion)
                guard !Task.isCancelled else { return }
                TelemetryDeck.signal(Analytics.searchPlaceChosen)
                onSelectPlace(place)
            } catch {
                guard !Task.isCancelled else { return }
                placeFailed = true
                VoiceOverAnnouncement.post(
                    String(
                        localized: "search_place_failed",
                        defaultValue: "Couldn't open that place. Try again in a moment."),
                    urgent: true)
            }
        }
    }

    private func resultsList(_ toilets: [Toilet]) -> some View {
        List {
            if trimmedQuery.isEmpty {
                Section {
                    rows(toilets)
                } header: {
                    Text(String(localized: "search_nearest_header", defaultValue: "Nearest to You"))
                }
            } else {
                Section {
                    rows(toilets)
                }
            }
        }
        .listStyle(.plain)
    }

    private func rows(_ toilets: [Toilet]) -> some View {
        ForEach(toilets) { toilet in
            // A button, not a tap gesture: it answers a press with the row highlight, is reachable
            // with Full Keyboard Access and takes the pointer on an iPad. The tint keeps the row's
            // text out of the accent color a list button gives it.
            Button {
                isSearchFocused = false
                onSelectToilet(toilet)
            } label: {
                SearchResultRow(toilet: toilet, userLocation: locationManager.lastLocation)
            }
            .tint(.primary)
        }
    }

    /// Five rows in the shape of the answer, while the first one is on its way: an empty list would
    /// read as "nothing here".
    private var placeholderList: some View {
        List {
            ForEach(0..<5, id: \.self) { index in
                SearchPlaceholderRow()
                    // One "Loading" for VoiceOver, not five.
                    .shimmering(announced: index == 0)
            }
        }
        .listStyle(.plain)
        .scrollDisabled(true)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(String(localized: "search_empty_title", defaultValue: "No Results"), systemImage: "magnifyingglass")
        } description: {
            Text(String(localized: "search_empty_description", defaultValue: "Try a different search or filter."))
                .font(AppTheme.bodyFont)
        } actions: {
            // A filter may be what emptied the list, so it is the way out.
            if isFiltering {
                Button(String(localized: "filter_reset_defaults", defaultValue: "Reset Filters")) { resetAllFilters() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.brandFill)
            }
        }
    }

    private func failedState(_ failure: SearchFailure) -> some View {
        ContentUnavailableView {
            Label(
                Self.failureTitle(failure),
                systemImage: failure == .offline ? "wifi.slash" : "exclamationmark.triangle")
        } description: {
            Text(Self.failureMessage(failure))
                .font(AppTheme.bodyFont)
        } actions: {
            Button(String(localized: "search_retry", defaultValue: "Try Again")) { runSearch() }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.brandFill)
        }
    }

    private static func failureTitle(_ failure: SearchFailure) -> String {
        switch failure {
        case .offline:
            String(localized: "search_failed_offline_title", defaultValue: "No Internet Connection")
        case .unavailable:
            String(localized: "search_failed_title", defaultValue: "Couldn't Load Results")
        }
    }

    private static func failureMessage(_ failure: SearchFailure) -> String {
        switch failure {
        case .offline:
            String(localized: "search_failed_offline_description", defaultValue: "Check your connection and try again.")
        case .unavailable:
            String(localized: "search_failed_description", defaultValue: "Something went wrong. Try again in a moment.")
        }
    }

    /// The list under an empty field is the toilets nearest to the person. Without a position there
    /// are none to name: the button asks for it (`LocationGate`), and the first fix runs the search.
    private var locationPrompt: some View {
        let isWaiting =
            locationGate.waiting != nil
            || LocationReadiness(status: locationManager.authorizationStatus, hasFix: false) == .waitingForFix
        return ContentUnavailableView {
            Label(
                String(localized: "search_nearest_title", defaultValue: "Nearest Toilets"),
                systemImage: "location.fill")
        } description: {
            Text(String(
                localized: "search_nearest_description",
                defaultValue: "Allow location to see the toilets closest to you, or search by name or note."))
                .font(AppTheme.bodyFont)
        } actions: {
            Button {
                // The first fix runs the search (`onChange` of the position), so nothing to do with it here.
                locationGate.perform(.nearest) { _ in }
            } label: {
                if isWaiting {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(.white)
                        Text(String(localized: "location_waiting", defaultValue: "Waiting for location…"))
                    }
                } else {
                    Text(String(localized: "search_allow_location", defaultValue: "Allow Location"))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.brandFill)
        }
    }
}

/// A result row before its data is there: the same tile and two lines, drawn redacted by `shimmering`.
private struct SearchPlaceholderRow: View {
    @ScaledMetric(relativeTo: .title3) private var tileSize: CGFloat = 44

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.tertiarySystemFill))
                .frame(width: min(tileSize, 64), height: min(tileSize, 64))

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "Placeholder toilet name")
                    .font(AppTheme.subheadlineFont.weight(.semibold))
                Text(verbatim: "4.5 Free Open until 22:00")
                    .font(AppTheme.metaFont)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }
}

/// A place MapKit suggests: a neutral tile where a toilet's is brand-colored, the name, and what
/// tells two places of one name apart (the country, the street).
private struct PlaceSuggestionRow: View {
    let suggestion: PlaceSuggestion
    let isResolving: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var tileSize: CGFloat = 44

    private var tile: CGFloat { min(tileSize, 64) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: tile * 20 / 44))
                .foregroundStyle(.secondary)
                .frame(width: tile, height: tile)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.title)
                    .font(AppTheme.subheadlineFont.weight(.semibold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                if !suggestion.subtitle.isEmpty {
                    Text(suggestion.subtitle)
                        .font(AppTheme.metaFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                }
            }

            Spacer(minLength: 0)

            if isResolving {
                InlineSpinner()
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        // One swipe per place; the spinner's "Loading" is read after the name.
        .accessibilityElement(children: .combine)
    }
}

private struct SearchResultRow: View {
    let toilet: Toilet
    let userLocation: CLLocation?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The tile grows with the text, so the glyph in it can too; capped, because at the largest sizes
    /// an uncapped tile would take a third of the row.
    @ScaledMetric(relativeTo: .title3) private var tileSize: CGFloat = 44

    private var tile: CGFloat { min(tileSize, 64) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: toilet.symbolName)
                // Scales with the tile (20 pt in 44), so it never spills out of it.
                .font(.system(size: tile * 20 / 44))
                .foregroundStyle(.white)
                .frame(width: tile, height: tile)
                .background(AppTheme.brandFill, in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(toilet.displayName)
                    .font(AppTheme.subheadlineFont.weight(.semibold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)

                if dynamicTypeSize.isAccessibilitySize {
                    // One fact per line: side by side, the rating, the price and the status do not fit.
                    VStack(alignment: .leading, spacing: 3) {
                        facts
                        HStack(spacing: 6) { amenities }
                        distance(stacked: true)
                    }
                } else {
                    // Everything on one line when it fits, the amenity glyphs on their own line when not:
                    // squeezed into the same line, the rating and the price wrapped mid-word.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            facts
                            amenities
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) { facts }
                            HStack(spacing: 6) { amenities }
                        }
                    }
                }
            }

            // At accessibility sizes the distance sits under the facts, where it has the width.
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer()
                distance(stacked: false)
            }
        }
        .padding(.vertical, 4)
        // The whole row answers a press, not only what is drawn on it.
        .contentShape(.rect)
        // One swipe per restroom, instead of one per icon inside the row. The button trait comes
        // from the `Button` around it.
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func distance(stacked: Bool) -> some View {
        if let location = userLocation {
            let dist = toilet.distance(to: location)
            let layout = stacked
                ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
                : AnyLayout(VStackLayout(alignment: .trailing, spacing: 2))
            layout {
                // A figure to read, not a link: weight, not a brand color.
                Text(LocaleFormat.distance(dist))
                    .font(AppTheme.captionFont.weight(.bold))
                Text(String(localized: "distance_away", defaultValue: "away"))
                    .font(AppTheme.caption2Font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var facts: some View {
        // No stars for a place nobody has rated: an empty star would read as the worst score
        // (design review S40).
        if toilet.avgRating >= 1 {
            StarRatingDisplay(rating: toilet.avgRating, isCompact: true)
                // A figure never breaks in two ("5." over "0"); a line that is too tight gives up the status first.
                .fixedSize()
        }

        // Free or paid, the words say it. Weight, not a hue: green and orange text
        // at this size read under 3:1, and those hues mean open and stars elsewhere.
        Text(toilet.price)
            .font(AppTheme.metaFont)

        // The state is what the row is for: when the line is tight, the name gives way first.
        OpeningStatusLabel(schedule: toilet.openingSchedule)
            .layoutPriority(1)
    }

    @ViewBuilder
    private var amenities: some View {
        if toilet.isHandicapped {
            amenityIcon("figure.roll", String(localized: "access_wheelchair"))
        }
        if toilet.babyChanging {
            amenityIcon("stroller.fill", String(localized: "access_baby"))
        }
        if toilet.eurokey {
            amenityIcon("key.fill", String(localized: "access_eurokey"))
        }
        if toilet.changingPlaces {
            amenityIcon(
                "bed.double.fill",
                String(localized: "changing_places", defaultValue: "Changing Places"))
        }
        if toilet.ostomyFriendly {
            amenityIcon(
                "cross.case.fill",
                String(localized: "ostomy_friendly", defaultValue: "Ostomy-Friendly"))
        }
        if toilet.sympathetic {
            amenityIcon(
                "door.left.hand.open",
                String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed"))
        }
    }

    /// An amenity glyph carries real information, so it needs a spoken name —
    /// without one VoiceOver announces nothing at all for these. One neutral color for all of
    /// them: the shape tells them apart, and a hue each only repeats what other screens use
    /// for open, closed and stars.
    private func amenityIcon(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol)
            .font(.caption2)
            .foregroundStyle(Color.primary)
            .accessibilityLabel(label)
    }
}

#Preview {
    SearchScreen()
        .environmentObject(DataStore())
}
