import SwiftUI

/// What the two "where" lists show as checked. Both follow one rule (design review S45): nothing
/// checked means every kind of place. The kind-of-place list is stored the other way round (all
/// types selected is "no filter"), so a full set is drawn as none checked, and the first tap
/// narrows it to that one type.
enum PlaceKindSelection {
    static func isChecked(_ type: ToiletType, in selected: Set<ToiletType>) -> Bool {
        selected.count < ToiletType.allCases.count && selected.contains(type)
    }

    static func toggled(_ type: ToiletType, in selected: Set<ToiletType>) -> Set<ToiletType> {
        let all = Set(ToiletType.allCases)
        if selected.isEmpty || selected == all { return [type] }
        var next = selected
        if next.contains(type) { next.remove(type) } else { next.insert(type) }
        // Unchecking the last row, or checking every row, is "no filter" again.
        return next.isEmpty ? all : next
    }
}

struct FilterSheetView: View {
    @EnvironmentObject var store: DataStore
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                // The water and baby-changing layers are drawn without these (design review S33).
                if store.activeLayer != .toilet {
                    Section {
                        Label(
                            String(localized: "filter_toilets_only_note", defaultValue: "Filters apply to toilets only."),
                            systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle(
                        String(localized: "filter_free_only", defaultValue: "Free Only"), isOn: $store.filterIsFreeOnly
                    )
                    .tint(AppTheme.brandText)
                    Toggle(String(localized: "filter_open_now", defaultValue: "Open Now"), isOn: $store.filterOpenNowOnly)
                        .tint(AppTheme.brandText)
                } header: {
                    Text(String(localized: "filter_quick_options", defaultValue: "Quick Options"))
                } footer: {
                    Text(
                        String(
                            localized: "filter_open_now_footer",
                            defaultValue: "Toilets without known opening hours will remain visible."
                        ))
                }

                Section(content: {
                    // 1 is the stored "no minimum", so the first segment says so. Five stars
                    // drew it as an active "1 star and up", with a lone filled star by default.
                    Picker(String(localized: "Minimum Rating"), selection: $store.filterMinimumRating) {
                        Text(String(localized: "filter_all", defaultValue: "All")).tag(1)
                        ForEach(2...4, id: \.self) { rating in
                            Text(verbatim: "\(rating)+").tag(rating)
                        }
                        Text(verbatim: "5").tag(5)
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 4)
                }, header: {
                    Text(String(localized: "Minimum Rating"))
                })

                Section {
                    ForEach(ToiletType.allCases) { type in
                        let isChecked = PlaceKindSelection.isChecked(type, in: store.filterSelectedTypes)
                        Button {
                            store.filterSelectedTypes = PlaceKindSelection.toggled(type, in: store.filterSelectedTypes)
                        } label: {
                            HStack {
                                Label(type.label, systemImage: type.symbolName)
                                    .foregroundStyle(Color.primary)
                                Spacer()
                                if isChecked {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(AppTheme.brandText)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityAddTraits(isChecked ? .isSelected : [])
                    }
                } header: {
                    Text(String(localized: "filter_kind_section", defaultValue: "Kind of Place"))
                } footer: {
                    // Said once for both lists.
                    Text(String(localized: "venue_filter_footer", defaultValue: "With nothing selected, toilets at every kind of place are shown."))
                }

                Section(content: {
                    ForEach(VenueType.allCases) { venue in
                        Button {
                            if store.filterVenueTypes.contains(venue) {
                                store.filterVenueTypes.remove(venue)
                            } else {
                                store.filterVenueTypes.insert(venue)
                            }
                        } label: {
                            HStack {
                                Label(venue.label, systemImage: venue.symbolName)
                                    .foregroundStyle(Color.primary)
                                Spacer()
                                if store.filterVenueTypes.contains(venue) {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(AppTheme.brandText)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityAddTraits(store.filterVenueTypes.contains(venue) ? .isSelected : [])
                    }
                }, header: {
                    Text(String(localized: "venue_section", defaultValue: "Special Places"))
                })

                Section {
                    // A menu row: four segments did not fit their labels in Portuguese, and
                    // truncated in every language at large text sizes (design review V9).
                    Picker(String(localized: "toilet_style"), selection: $store.filterToiletStyle) {
                        Text(String(localized: "filter_all", defaultValue: "All")).tag(ToiletStyle?(nil))
                        ForEach(ToiletStyle.allCases) { style in
                            Text(style.label).tag(ToiletStyle?(style))
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(String(localized: "features_and_amenities")) {
                    Toggle(String(localized: "access_wheelchair"), isOn: $store.filterWheelchairOnly)
                    Toggle(String(localized: "access_eurokey"), isOn: $store.filterEurokeyOnly)
                    Toggle(String(localized: "access_baby"), isOn: $store.filterBabyChangingOnly)
                    Toggle(String(localized: "amenity_bidet"), isOn: $store.filterBidetOnly)
                    Toggle(String(localized: "amenity_sink"), isOn: $store.filterSinkOnly)
                    Toggle(String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed"), isOn: $store.filterSympatheticOnly)
                }
                .tint(AppTheme.brandText)

                Section {
                    Toggle(String(localized: "changing_places", defaultValue: "Changing Places"), isOn: $store.filterChangingPlacesOnly)
                    Toggle(String(localized: "ostomy_friendly", defaultValue: "Ostomy-Friendly"), isOn: $store.filterOstomyFriendlyOnly)
                } header: {
                    Text(String(localized: "medical_special", defaultValue: "Special Needs"))
                } footer: {
                    // Where the name is chosen, it is explained once (V34).
                    Text(String(localized: "changing_places_hint", defaultValue: "Changing Places: a toilet with a hoist and an adult changing bench."))
                }
                .tint(AppTheme.brandText)

                // Where it is read after the filters it clears. At the top left it sat where Cancel
                // goes, and a reflex tap wiped every filter, My Needs included. Not red: nothing is
                // lost for good, and the red was 3.2:1 on the bar (design review S8).
                Section {
                    Button(String(localized: "filter_reset_defaults", defaultValue: "Reset Filters")) {
                        store.resetFilters()
                    }
                    .disabled(store.filterState.isDefault)
                }
            }
            .navigationTitle(String(localized: "Map Filters"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // The filters apply as they are set, so there is nothing to cancel or to confirm:
                    // one Close, not a Close and a Done that do the same.
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
    }
}
