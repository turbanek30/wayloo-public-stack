import Foundation

/// What saving a new toilet came to (design review V28). The tab and the form react differently
/// to each, so the store says which instead of answering yes or no: a yes that meant "the Worker
/// kept it" left the person on an empty map, looking for a pin that was waiting for moderation.
enum AddOutcome {
    /// Stored and visible: the map takes over and shows it.
    case published(Toilet)
    /// Stored hidden, because moderation had no verdict (`pending_review`). Not on the map until
    /// an admin approves it, and the form says so.
    case pendingReview
    /// Nothing was saved. The text is shown on the form, which keeps the draft.
    case failed(String)
}

extension NewToiletInput {
    /// Whether anything has been entered, which is what "Discard Draft" would throw away (design
    /// review S9). Compared field by field with a fresh input: a pre-selected type, style or
    /// currency is not a draft, and the clock times only count once hours are switched on.
    var hasDraft: Bool {
        let fresh = NewToiletInput()
        return coordinate != nil
            || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || rating != fresh.rating
            || price != fresh.price
            || type != fresh.type
            || venueType != fresh.venueType
            || toiletStyle != fresh.toiletStyle
            || hasOpeningHours
            || hasBidet || hasSink || wheelchair || eurokey || babyChanging
            || changingPlaces || ostomyFriendly || sympathetic
    }
}
