import Testing
import Foundation
@testable import LooCation

// The Add and Edit forms now share their sections (design review N17); these pin down what
// they send. An untouched Edit form proposes nothing, every proposal carries exactly the
// fields that changed, and the new "Open 24 hours" toggle is stored as "00:00"–"24:00".

@Suite @MainActor
struct ToiletEditProposalTests {
    private func toilet(
        name: String = "Café Louvre", rating: Int = 4,
        openFrom: String? = nil, openTo: String? = nil,
        openFromWeekend: String? = nil, openToWeekend: String? = nil,
        venueType: VenueType? = nil
    ) -> Toilet {
        Toilet(
            id: "11111111-1111-4111-8111-111111111111", name: name, type: .cafe, rating: rating,
            note: "Second floor", priceValue: 20, currencyCode: "CZK",
            latitude: 50.08, longitude: 14.42, createdAt: Date(timeIntervalSince1970: 0),
            createdBy: "user", avgRating: Double(rating), reviewCount: 0,
            openFrom: openFrom, openTo: openTo, toiletStyle: .squat, hasSink: true,
            openFromWeekend: openFromWeekend, openToWeekend: openToWeekend, venueType: venueType)
    }

    /// The encoded `changes` object as a dictionary; JSON null becomes NSNull.
    private func payload(_ toilet: Toilet, _ input: NewToiletInput) throws -> NSDictionary {
        let data = try JSONEncoder().encode(ToiletEditProposal.changes(from: toilet, to: input).encoded())
        return try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test func anUntouchedFormProposesNothing() throws {
        for t in [
            toilet(),
            toilet(openFrom: "08:00", openTo: "22:00"),
            toilet(openFrom: "08:00", openTo: "22:00", openFromWeekend: "09:30", openToWeekend: "18:00"),
            toilet(openFrom: "00:00", openTo: "24:00", venueType: .library),
            toilet(rating: 0),
        ] {
            let input = ToiletEditProposal.input(from: t)
            let changes = ToiletEditProposal.changes(from: t, to: input)
            #expect(changes.isEmpty, "\(t.openFrom ?? "-")–\(t.openTo ?? "-")")
            #expect(changes.changedFields.isEmpty)
            #expect(try payload(t, input) == [:])
        }
    }

    @Test func aProposalCarriesOnlyTheChangedFields() throws {
        let t = toilet()
        var input = ToiletEditProposal.input(from: t)
        input.title = "  Café Slavia "
        input.wheelchair = true
        input.hasSink = false

        #expect(try payload(t, input) == ["name": "Café Slavia", "wheelchair": 1, "has_sink": 0])
        #expect(ToiletEditProposal.changes(from: t, to: input).changedFields == [.title, .wheelchair, .sink])
    }

    @Test func aBlankTitleIsNotProposed() throws {
        let t = toilet()
        var input = ToiletEditProposal.input(from: t)
        input.title = "   "
        #expect(try payload(t, input) == [:])
    }

    @Test func clearingTheRatingSendsZero() throws {
        let t = toilet(rating: 4)
        var input = ToiletEditProposal.input(from: t)
        input.rating = 0
        #expect(try payload(t, input) == ["rating": 0])
    }

    @Test func clearingThePlaceSendsNull() throws {
        let t = toilet(venueType: .park)
        var input = ToiletEditProposal.input(from: t)
        input.venueType = nil
        #expect(try payload(t, input) == ["venue_type": NSNull()])
    }

    @Test func switchingHoursOffClearsEveryTime() throws {
        let t = toilet(openFrom: "08:00", openTo: "22:00", openFromWeekend: "10:00", openToWeekend: "16:00")
        var input = ToiletEditProposal.input(from: t)
        input.hasOpeningHours = false
        #expect(try payload(t, input) == [
            "open_from": NSNull(), "open_to": NSNull(),
            "open_from_weekend": NSNull(), "open_to_weekend": NSNull(),
        ])
    }

    @Test func nonstopIsSentAsTheWholeDay() throws {
        let t = toilet(openFrom: "08:00", openTo: "22:00")
        var input = ToiletEditProposal.input(from: t)
        input.isNonstop = true
        #expect(try payload(t, input) == ["open_from": "00:00", "open_to": "24:00"])
    }

    @Test func aNonstopToiletOpensWithTheToggleOn() {
        let input = ToiletEditProposal.input(from: toilet(openFrom: "00:00", openTo: "24:00"))
        #expect(input.hasOpeningHours && input.isNonstop)
        #expect(!input.hasDifferentWeekendHours)
    }

    @Test func changingWeekendHoursSendsOnlyThem() throws {
        let t = toilet(openFrom: "08:00", openTo: "22:00", openFromWeekend: "10:00", openToWeekend: "16:00")
        var input = ToiletEditProposal.input(from: t)
        input.openToWeekend = try #require(NewToiletInput.clockFormatter.date(from: "17:30"))
        #expect(try payload(t, input) == ["open_to_weekend": "17:30"])
    }
}

@Suite @MainActor
struct NewToiletInputHoursTests {
    @Test func noHoursSendNoTimes() {
        let input = NewToiletInput()
        #expect(input.openFromString == nil && input.openToString == nil)
        #expect(input.openFromWeekendString == nil && input.openToWeekendString == nil)
    }

    @Test func timesAreTwentyFourHourClock() {
        var input = NewToiletInput()
        input.hasOpeningHours = true
        #expect(input.openFromString == "08:00")
        #expect(input.openToString == "22:00")
    }

    @Test func nonstopReplacesTheWeekdayTimesOnly() {
        var input = NewToiletInput()
        input.hasOpeningHours = true
        input.isNonstop = true
        input.hasDifferentWeekendHours = true
        #expect(input.openFromString == "00:00")
        #expect(input.openToString == "24:00")
        #expect(input.openFromWeekendString == "09:00")
        #expect(input.openToWeekendString == "20:00")
    }

    @Test func nonstopWithoutHoursSendsNothing() {
        var input = NewToiletInput()
        input.isNonstop = true
        #expect(input.openFromString == nil && input.openToString == nil)
    }
}

@Suite @MainActor
struct FormRequirementTests {
    @Test func loginTakesAnyNonEmptyPassword() {
        // The Worker has no length rule at login; older accounts may have short passwords.
        #expect(AuthFormRules.isValid(isSignUp: false, email: "a@b.cz", password: "abc"))
        #expect(!AuthFormRules.isValid(isSignUp: false, email: "a@b.cz", password: ""))
        #expect(!AuthFormRules.isValid(isSignUp: false, email: "", password: "secret"))
    }

    @Test func signUpNeedsAnEmailAndSixCharacters() {
        #expect(!AuthFormRules.isValid(isSignUp: true, email: "a@b.cz", password: "12345"))
        #expect(!AuthFormRules.isValid(isSignUp: true, email: "", password: "123456"))
        #expect(AuthFormRules.isValid(isSignUp: true, email: "a@b.cz", password: "123456"))
    }

    @Test func theSummaryNamesOnlyWhatIsMissing() throws {
        let items: [RequirementChecklist.Item] = [
            .init(label: "Pick a location", isMet: true),
            .init(label: "Enter a name", isMet: false),
        ]
        let summary = try #require(RequirementChecklist.accessibilitySummary(title: "To save:", items: items))
        #expect(summary.hasPrefix("To save:"))
        #expect(summary.contains("Enter a name"))
        #expect(!summary.contains("Pick a location"))
        #expect(RequirementChecklist.accessibilitySummary(
            title: "To save:", items: [.init(label: "Enter a name", isMet: true)]) == nil)
    }
}
