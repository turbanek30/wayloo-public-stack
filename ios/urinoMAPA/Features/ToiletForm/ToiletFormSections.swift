import SwiftUI

/// A field of the Add and Edit toilet forms. Edit marks the ones its proposal would change.
enum ToiletFormField: Hashable {
    case title, type, rating, note, price, currency
    case openFrom, openTo, openFromWeekend, openToWeekend
    case venue, style, bidet, sink, wheelchair, eurokey
    case babyChanging, changingPlaces, ostomy, sympathetic
}

/// The sections Add and Edit share, everything below Add's location picker. They were two
/// copies that had drifted apart (design review N17), and every control in them was hand-built
/// with no accessible name, state or usable size (K7, V9). Built once here from system controls:
/// toggle rows for the amenities, a segmented style picker, a labelled price slider and currency
/// picker, and one opening-hours control per row.
struct ToiletFormSections: View {
    @Binding var input: NewToiletInput
    /// Fields whose value differs from the toilet being edited. Add passes none.
    var changed: Set<ToiletFormField> = []
    /// Shown under the title field, such as Edit's "Title cannot be empty".
    var titleError: String? = nil
    /// Footer of the details section, such as why Edit cannot submit yet.
    var detailsFooter: String? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                // A long name wraps at accessibility sizes instead of cutting off. A vertical
                // field takes Return as a line break, so those are dropped again below.
                TextField(
                    String(localized: "Title"), text: $input.title,
                    axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal)
                    .onChange(of: input.title) { _, title in
                        if title.contains("\n") { input.title = title.replacingOccurrences(of: "\n", with: " ") }
                    }
                    .formChangeMarker(changed.contains(.title), label: String(localized: "Title"))
                if let titleError {
                    Text(titleError)
                        .font(.caption)
                        .foregroundStyle(AppTheme.errorText)
                }
            }
            // One picker for `type` and `venue_type` (S45).
            Picker(String(localized: "form_place", defaultValue: "Place"), selection: placeChoice) {
                ForEach(PlaceChoice.all) { choice in
                    FormRowLabel(title: choice.label, symbol: choice.symbolName).tag(choice)
                }
            }
            .formChangeMarker(
                changed.contains(.type) || changed.contains(.venue),
                label: String(localized: "form_place", defaultValue: "Place"))
            ratingRow
            PriceInput(input: $input, changed: changed)
        } header: {
            Text(String(localized: "Details"))
        } footer: {
            if let detailsFooter {
                Text(detailsFooter)
            }
        }

        OpeningHoursSection(input: $input, changed: changed)

        Section(String(localized: "toilet_style")) {
            ToiletStylePicker(selection: $input.toiletStyle, isChanged: changed.contains(.style))
        }

        Section(String(localized: "amenities")) {
            amenityToggle(String(localized: "amenity_bidet"), symbol: "shower.fill", isOn: $input.hasBidet, field: .bidet)
            amenityToggle(String(localized: "amenity_sink"), symbol: "drop.fill", isOn: $input.hasSink, field: .sink)
            amenityToggle(
                String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed"),
                symbol: "door.left.hand.open", isOn: $input.sympathetic, field: .sympathetic)
        }
        .tint(AppTheme.brandText)

        Section(String(localized: "accessibility")) {
            amenityToggle(String(localized: "access_wheelchair"), symbol: "figure.roll", isOn: $input.wheelchair, field: .wheelchair)
            amenityToggle(String(localized: "access_eurokey"), symbol: "key.fill", isOn: $input.eurokey, field: .eurokey)
            amenityToggle(String(localized: "access_baby"), symbol: "stroller.fill", isOn: $input.babyChanging, field: .babyChanging)
        }
        .tint(AppTheme.brandText)

        Section {
            amenityToggle(
                String(localized: "changing_places", defaultValue: "Changing Places"),
                symbol: "bed.double.fill", isOn: $input.changingPlaces, field: .changingPlaces)
            amenityToggle(
                String(localized: "ostomy_friendly", defaultValue: "Ostomy-Friendly"),
                symbol: "cross.case.fill", isOn: $input.ostomyFriendly, field: .ostomy)
        } header: {
            Text(String(localized: "medical_special", defaultValue: "Special Needs"))
        } footer: {
            // Where the name is chosen, it is explained once (V34).
            Text(String(localized: "changing_places_hint", defaultValue: "Changing Places: a toilet with a hoist and an adult changing bench."))
        }
        .tint(AppTheme.brandText)

        Section {
            // A TextField rather than a TextEditor with an overlaid placeholder: the field gets
            // a spoken name, and the prompt is neither read as content nor in the way of taps (S2).
            TextField(
                String(localized: "Note"), text: $input.note,
                prompt: Text(String(localized: "Cleanliness, accessibility, who can use it…")),
                axis: .vertical
            )
            .lineLimit(4...10)
            .formChangeMarker(changed.contains(.note), label: String(localized: "Note"))
        } header: {
            Text(String(localized: "Note"))
        } footer: {
            Text(String(localized: "ugc_eula_footer"))
        }
    }

    private var placeChoice: Binding<PlaceChoice> {
        Binding(
            get: { PlaceChoice.current(type: input.type, venue: input.venueType) },
            set: {
                let applied = PlaceChoice.applying($0, type: input.type, venue: input.venueType)
                input.type = applied.type
                input.venueType = applied.venue
            })
    }

    // MARK: - Rating

    private var ratingRow: some View {
        // Side by side while it fits; at large text sizes the stars go under their title.
        ViewThatFits(in: .horizontal) {
            HStack {
                ratingTitle
                Spacer(minLength: 8)
                stars
            }
            VStack(alignment: .leading, spacing: 4) {
                ratingTitle
                stars
            }
        }
        .formChangeDot(changed.contains(.rating))
    }

    /// Visual only: the stars carry the name and the value ("Not rated" stands in for "Optional").
    private var ratingTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(localized: "Rating"))
            if input.rating == 0 {
                Text(String(localized: "rating_optional", defaultValue: "Optional"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
    }

    private var stars: some View {
        StarRatingInput(
            rating: $input.rating,
            accessibilityName: ToiletFormChange.label(
                String(localized: "a11y_rating_label", defaultValue: "Rating"),
                isChanged: changed.contains(.rating)))
    }

    // MARK: - Amenities

    private func amenityToggle(_ title: String, symbol: String, isOn: Binding<Bool>, field: ToiletFormField) -> some View {
        Toggle(isOn: isOn) {
            FormRowLabel(title: title, symbol: symbol)
        }
        .formChangeMarker(changed.contains(field), label: title)
    }
}

/// An icon and a title, or the title alone at accessibility sizes: there the icon and the
/// switch or menu chevron leave half the row, which cut words in two ("Ka…rna", "Umyva-dlo").
private struct FormRowLabel: View {
    let title: String
    let symbol: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Text(title)
        } else {
            Label(title, systemImage: symbol)
        }
    }
}

// MARK: - Price

/// Price slider and currency. The slider speaks the amount in the chosen currency ("20 Kč", not
/// "40 %"), and the currency is a labelled picker of its own row instead of a shrunken, unnamed
/// menu squeezed next to the title (K7).
struct PriceInput: View {
    @Binding var input: NewToiletInput
    var changed: Set<ToiletFormField> = []

    var body: some View {
        Picker(String(localized: "form_currency", defaultValue: "Currency"), selection: $input.selectedCurrency) {
            ForEach(CurrencyDefinition.options(including: input.selectedCurrency)) { currency in
                Text(currency.code).tag(currency.code)
            }
        }
        .formChangeMarker(
            changed.contains(.currency), label: String(localized: "form_currency", defaultValue: "Currency"))

        VStack(alignment: .leading, spacing: 8) {
            // The slider below says the same thing to VoiceOver.
            HStack {
                Text(String(localized: "Price"))
                Spacer()
                Text(input.priceLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            Slider(value: $input.price, in: 0...input.maxPrice, step: input.priceStep) {
                Text(String(localized: "Price"))
            }
            .accessibilityValue(input.priceLabel)
            .accessibilityLabel(
                ToiletFormChange.label(String(localized: "Price"), isChanged: changed.contains(.price)))
            .accessibilityInputLabels([String(localized: "Price")])
        }
        .formChangeDot(changed.contains(.price))
    }
}

// MARK: - Opening hours

/// Opening hours in a section of their own, one control per row (S23). They used to be stacked
/// up to seven deep inside a single row with no separators.
struct OpeningHoursSection: View {
    @Binding var input: NewToiletInput
    var changed: Set<ToiletFormField> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The rows a switch reveals settle into the form instead of appearing in one frame (design
    /// review P19).
    private var reveal: Animation { Motion.respecting(reduceMotion, Motion.reveal) }

    private var weekdayChanged: Bool { changed.contains(.openFrom) || changed.contains(.openTo) }
    private var weekendChanged: Bool { changed.contains(.openFromWeekend) || changed.contains(.openToWeekend) }

    var body: some View {
        Section {
            Toggle(String(localized: "form_hours_set", defaultValue: "Set Opening Hours"), isOn: $input.hasOpeningHours.animation(reveal))
                // Switching hours off is a change Edit sends as cleared times.
                .formChangeMarker(
                    !input.hasOpeningHours && (weekdayChanged || weekendChanged),
                    label: String(localized: "form_hours_set", defaultValue: "Set Opening Hours"))

            if input.hasOpeningHours {
                Toggle(String(localized: "hours_nonstop", defaultValue: "Open 24 Hours"), isOn: $input.isNonstop.animation(reveal))
                    .formChangeMarker(
                        input.isNonstop && weekdayChanged,
                        label: String(localized: "hours_nonstop", defaultValue: "Open 24 Hours"))

                if !input.isNonstop {
                    timeRow(String(localized: "Opens at"), selection: $input.openFrom, field: .openFrom)
                    timeRow(String(localized: "Closes at"), selection: $input.openTo, field: .openTo)
                }

                Toggle(String(localized: "weekend_hours_different"), isOn: $input.hasDifferentWeekendHours.animation(reveal))
                    .formChangeMarker(
                        !input.hasDifferentWeekendHours && weekendChanged,
                        label: String(localized: "weekend_hours_different"))

                if input.hasDifferentWeekendHours {
                    timeRow(String(localized: "form_hours_weekend_opens", defaultValue: "Weekend Opens"), selection: $input.openFromWeekend, field: .openFromWeekend)
                    timeRow(String(localized: "form_hours_weekend_closes", defaultValue: "Weekend Closes"), selection: $input.openToWeekend, field: .openToWeekend)
                }
            }
        } header: {
            Text(String(localized: "form_hours_section", defaultValue: "Opening Hours"))
        } footer: {
            if input.hasOpeningHours {
                Text("detail_hours_local_time")
            }
        }
        .tint(AppTheme.brandText)
    }

    private func timeRow(_ title: String, selection: Binding<Date>, field: ToiletFormField) -> some View {
        DatePicker(title, selection: selection, displayedComponents: .hourAndMinute)
            .formChangeMarker(changed.contains(field), label: title)
    }
}

// MARK: - Toilet style

/// One of three, so a segmented control rather than chips that looked the same as the
/// multi-select amenities (S12). At accessibility sizes the segments would truncate, so it
/// becomes a menu row, which also keeps one element for Edit's "changed" mark.
///
/// There is no "Not specified": `toilet_style` is NOT NULL with "seated" as the default in the
/// database, and the app decodes a missing style as seated, so the choice could not be stored.
struct ToiletStylePicker: View {
    @Binding var selection: ToiletStyle
    var isChanged = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker(String(localized: "toilet_style"), selection: $selection) {
            ForEach(ToiletStyle.allCases) { style in
                Text(style.label).tag(style)
            }
        }
        .formChangeMarker(isChanged, label: String(localized: "toilet_style"))
    }
}

// MARK: - Change marker

enum ToiletFormChange {
    /// "Title, changed": the dot beside a changed field is not visible to VoiceOver.
    static func label(_ label: String, isChanged: Bool) -> String {
        isChanged
            ? String(localized: "a11y_field_changed", defaultValue: "\(label), changed")
            : label
    }
}

extension View {
    /// Edit's mark on a field whose proposed value differs from the toilet: a dot in the row's
    /// leading margin, so the fields keep one left edge (N17), and ", changed" after the spoken
    /// name. Both modifiers are always applied, so a field that becomes changed while it is
    /// being typed in keeps its identity and its focus.
    func formChangeMarker(_ isChanged: Bool, label: String) -> some View {
        formChangeDot(isChanged)
            .accessibilityLabel(ToiletFormChange.label(label, isChanged: isChanged))
            // Voice Control keeps answering to the plain name.
            .accessibilityInputLabels([label])
    }

    /// The visual half of `formChangeMarker`, for rows whose spoken name is set elsewhere.
    func formChangeDot(_ isChanged: Bool) -> some View {
        overlay(alignment: .leading) {
            Circle()
                .fill(AppTheme.brandText)
                .frame(width: 6, height: 6)
                .offset(x: -11)
                .opacity(isChanged ? 1 : 0)
                .accessibilityHidden(true)
        }
    }
}
