import Foundation

/// The pure half of the Edit form: the form's starting values for a toilet, and the proposal
/// (`POST /rest/v1/toilets/:id/propose-edits`) its current values make. Kept out of the view so
/// the payload can be unit-tested.
enum ToiletEditProposal {
    /// What differs between the toilet and the form. nil = unchanged; a `clears…` flag sends an
    /// explicit null.
    struct ChangeSet {
        var name: String?
        var type: ToiletType?
        var rating: Int?
        var note: String?
        var priceValue: Double?
        var clearsPriceValue: Bool = false
        var currencyCode: String?
        var openFrom: String?
        var openTo: String?
        var openFromWeekend: String?
        var openToWeekend: String?
        var clearsOpenFrom: Bool = false
        var clearsOpenTo: Bool = false
        var clearsOpenFromWeekend: Bool = false
        var clearsOpenToWeekend: Bool = false
        var toiletStyle: ToiletStyle?
        var venueType: VenueType?
        var clearsVenueType: Bool = false
        var hasBidet: Bool?
        var hasSink: Bool?
        var wheelchair: Bool?
        var eurokey: Bool?
        var babyChanging: Bool?
        var changingPlaces: Bool?
        var ostomyFriendly: Bool?
        var sympathetic: Bool?

        var isEmpty: Bool {
            name == nil && type == nil && rating == nil && note == nil
                && priceValue == nil && !clearsPriceValue && currencyCode == nil
                && openFrom == nil && openTo == nil
                && openFromWeekend == nil && openToWeekend == nil
                && !clearsOpenFrom && !clearsOpenTo
                && !clearsOpenFromWeekend && !clearsOpenToWeekend
                && toiletStyle == nil
                && venueType == nil && !clearsVenueType
                && hasBidet == nil && hasSink == nil
                && wheelchair == nil && eurokey == nil
                && babyChanging == nil && changingPlaces == nil
                && ostomyFriendly == nil && sympathetic == nil
        }

        /// The fields the form marks as changed.
        var changedFields: Set<ToiletFormField> {
            var s: Set<ToiletFormField> = []
            if name != nil { s.insert(.title) }
            if type != nil { s.insert(.type) }
            if rating != nil { s.insert(.rating) }
            if note != nil { s.insert(.note) }
            if priceValue != nil || clearsPriceValue { s.insert(.price) }
            if currencyCode != nil { s.insert(.currency) }
            if openFrom != nil || clearsOpenFrom { s.insert(.openFrom) }
            if openTo != nil || clearsOpenTo { s.insert(.openTo) }
            if openFromWeekend != nil || clearsOpenFromWeekend { s.insert(.openFromWeekend) }
            if openToWeekend != nil || clearsOpenToWeekend { s.insert(.openToWeekend) }
            if toiletStyle != nil { s.insert(.style) }
            if venueType != nil || clearsVenueType { s.insert(.venue) }
            if hasBidet != nil { s.insert(.bidet) }
            if hasSink != nil { s.insert(.sink) }
            if wheelchair != nil { s.insert(.wheelchair) }
            if eurokey != nil { s.insert(.eurokey) }
            if babyChanging != nil { s.insert(.babyChanging) }
            if changingPlaces != nil { s.insert(.changingPlaces) }
            if ostomyFriendly != nil { s.insert(.ostomy) }
            if sympathetic != nil { s.insert(.sympathetic) }
            return s
        }

        /// The request body's `changes`. Only assigned fields are encoded.
        func encoded() -> ToiletEditChanges {
            var out = ToiletEditChanges()
            if let name { out.name = name }
            if let type { out.type = type }
            if let rating { out.rating = rating }
            if let note { out.note = note }
            if clearsPriceValue {
                out.priceValue = nil
            } else if let priceValue {
                out.priceValue = priceValue
            }
            if let currencyCode { out.currencyCode = currencyCode }
            if clearsOpenFrom {
                out.openFrom = nil
            } else if let openFrom {
                out.openFrom = openFrom
            }
            if clearsOpenTo {
                out.openTo = nil
            } else if let openTo {
                out.openTo = openTo
            }
            if clearsOpenFromWeekend {
                out.openFromWeekend = nil
            } else if let openFromWeekend {
                out.openFromWeekend = openFromWeekend
            }
            if clearsOpenToWeekend {
                out.openToWeekend = nil
            } else if let openToWeekend {
                out.openToWeekend = openToWeekend
            }
            if let toiletStyle { out.toiletStyle = toiletStyle }
            if clearsVenueType {
                out.venueType = nil
            } else if let venueType {
                out.venueType = venueType
            }
            if let hasBidet { out.hasBidet = hasBidet ? 1 : 0 }
            if let hasSink { out.hasSink = hasSink ? 1 : 0 }
            if let wheelchair { out.wheelchair = wheelchair ? 1 : 0 }
            if let eurokey { out.eurokey = eurokey ? 1 : 0 }
            if let babyChanging { out.babyChanging = babyChanging ? 1 : 0 }
            if let changingPlaces { out.changingPlaces = changingPlaces ? 1 : 0 }
            if let ostomyFriendly { out.ostomyFriendly = ostomyFriendly ? 1 : 0 }
            if let sympathetic { out.sympathetic = sympathetic ? 1 : 0 }
            return out
        }
    }

    static func trimmedTitle(_ input: NewToiletInput) -> String {
        input.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func changes(from toilet: Toilet, to input: NewToiletInput) -> ChangeSet {
        var c = ChangeSet()

        let title = trimmedTitle(input)
        // Names saved before 3.0 can end in a space; that alone is not an edit.
        if !title.isEmpty && title != toilet.name.trimmingCharacters(in: .whitespacesAndNewlines) {
            c.name = title
        }
        if input.type != toilet.type { c.type = input.type }
        if input.rating != toilet.rating { c.rating = input.rating }
        if input.note != toilet.note { c.note = input.note }

        let newPriceValue = input.price
        if input.price != (toilet.priceValue ?? 0) {
            c.priceValue = newPriceValue
        }
        if input.selectedCurrency != (toilet.currencyCode ?? "") && input.selectedCurrency != toilet.currencyCode {
            c.currencyCode = input.selectedCurrency
        }

        if input.hasOpeningHours {
            if input.openFromString != toilet.openFrom { c.openFrom = input.openFromString }
            if input.openToString != toilet.openTo { c.openTo = input.openToString }
            if input.hasDifferentWeekendHours {
                if input.openFromWeekendString != toilet.openFromWeekend { c.openFromWeekend = input.openFromWeekendString }
                if input.openToWeekendString != toilet.openToWeekend { c.openToWeekend = input.openToWeekendString }
            } else {
                c.clearsOpenFromWeekend = toilet.openFromWeekend != nil
                c.clearsOpenToWeekend = toilet.openToWeekend != nil
            }
        } else {
            c.clearsOpenFrom = toilet.openFrom != nil
            c.clearsOpenTo = toilet.openTo != nil
            c.clearsOpenFromWeekend = toilet.openFromWeekend != nil
            c.clearsOpenToWeekend = toilet.openToWeekend != nil
        }

        if input.toiletStyle != toilet.toiletStyle { c.toiletStyle = input.toiletStyle }
        if input.venueType != toilet.venueType {
            if let venue = input.venueType { c.venueType = venue } else { c.clearsVenueType = true }
        }
        if input.hasBidet != toilet.hasBidet { c.hasBidet = input.hasBidet }
        if input.hasSink != toilet.hasSink { c.hasSink = input.hasSink }
        if input.wheelchair != toilet.wheelchair { c.wheelchair = input.wheelchair }
        if input.eurokey != toilet.eurokey { c.eurokey = input.eurokey }
        if input.babyChanging != toilet.babyChanging { c.babyChanging = input.babyChanging }
        if input.changingPlaces != toilet.changingPlaces { c.changingPlaces = input.changingPlaces }
        if input.ostomyFriendly != toilet.ostomyFriendly { c.ostomyFriendly = input.ostomyFriendly }
        if input.sympathetic != toilet.sympathetic { c.sympathetic = input.sympathetic }

        return c
    }

    /// The form's starting values: the toilet as it is, so an untouched form proposes nothing.
    static func input(from t: Toilet) -> NewToiletInput {
        var input = NewToiletInput()
        input.title = t.name
        input.type = t.type
        input.rating = t.rating
        input.note = t.note
        if let code = t.currencyCode, !code.isEmpty {
            input.selectedCurrency = code
        }
        input.price = t.priceValue ?? 0
        input.toiletStyle = t.toiletStyle
        input.venueType = t.venueType
        input.hasBidet = t.hasBidet
        input.hasSink = t.hasSink
        input.wheelchair = t.wheelchair
        input.eurokey = t.eurokey
        input.babyChanging = t.babyChanging
        input.changingPlaces = t.changingPlaces
        input.ostomyFriendly = t.ostomyFriendly
        input.sympathetic = t.sympathetic

        let formatter = NewToiletInput.clockFormatter

        // "24:00" is no time of day a DatePicker can hold, so the nonstop pair is read as such
        // rather than dropped, which would have proposed clearing the hours.
        if t.openFrom == NewToiletInput.nonstopFrom && t.openTo == NewToiletInput.nonstopTo {
            input.hasOpeningHours = true
            input.isNonstop = true
        } else if let from = t.openFrom, let to = t.openTo,
           let fromDate = formatter.date(from: from), let toDate = formatter.date(from: to) {
            input.hasOpeningHours = true
            input.openFrom = fromDate
            input.openTo = toDate
        }

        if let wFrom = t.openFromWeekend, let wTo = t.openToWeekend,
           let wFromDate = formatter.date(from: wFrom), let wToDate = formatter.date(from: wTo) {
            input.hasDifferentWeekendHours = true
            input.openFromWeekend = wFromDate
            input.openToWeekend = wToDate
        }

        return input
    }
}
