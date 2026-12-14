import SwiftUI

/// Why someone reports a toilet or a review (design review S28). A choice instead of an empty
/// text box: most reports are one of a few things, and typing on a phone, outside, is the part
/// people give up on.
///
/// The API still takes one text field (`reason`), so what is sent is `apiLabel`, the same English
/// words whatever the phone's language (the admin dashboard groups on them), followed by the
/// optional details: "Wrong location: It is on the other side of the street."
enum ReportReason: String, CaseIterable, Identifiable {
    case permanentlyClosed, locked, wrongLocation, doesNotExist
    case spamOrOffensive, other
    case fakeOrMisleading, aboutAnotherToilet

    var id: String { rawValue }

    /// What a toilet can be reported for.
    static let toilet: [ReportReason] = [
        .permanentlyClosed, .locked, .wrongLocation, .doesNotExist, .spamOrOffensive, .other,
    ]

    /// What a review can be reported for. Not the toilet's reasons: a review is not closed or
    /// in the wrong place.
    static let review: [ReportReason] = [.spamOrOffensive, .fakeOrMisleading, .aboutAnotherToilet, .other]

    /// The text sent to the API: stable English, never localized.
    var apiLabel: String {
        switch self {
        case .permanentlyClosed: "Permanently closed"
        case .locked: "Locked / key needed"
        case .wrongLocation: "Wrong location"
        case .doesNotExist: "Does not exist"
        case .spamOrOffensive: "Spam or offensive"
        case .other: "Other"
        case .fakeOrMisleading: "Fake or misleading"
        case .aboutAnotherToilet: "About another toilet"
        }
    }

    var title: String {
        switch self {
        case .permanentlyClosed:
            String(localized: "report_reason_closed", defaultValue: "Permanently Closed")
        case .locked:
            String(localized: "report_reason_locked", defaultValue: "Locked or Key Needed")
        case .wrongLocation:
            String(localized: "report_reason_wrong_location", defaultValue: "Wrong Location")
        case .doesNotExist:
            String(localized: "report_reason_not_exist", defaultValue: "Does Not Exist")
        case .spamOrOffensive:
            String(localized: "report_reason_spam", defaultValue: "Spam or Offensive")
        case .other:
            String(localized: "report_reason_other", defaultValue: "Other")
        case .fakeOrMisleading:
            String(localized: "report_reason_fake", defaultValue: "Fake or Misleading")
        case .aboutAnotherToilet:
            String(localized: "report_reason_wrong_toilet", defaultValue: "About Another Toilet")
        }
    }

    /// The Worker keeps 500 characters of a toilet report (`MAX_REASON_LENGTH`) and refuses a
    /// review report of more than 2000. UTF-16 units, the way JavaScript counts: never less than
    /// the Unicode scalars the review route counts.
    static let toiletPayloadLimit = 500
    static let reviewPayloadLimit = 2000

    /// What the details field lets a person type, in characters. Well inside the payload limits,
    /// so the label and the separator always fit; `payload` is the guarantee, not this.
    static let toiletDetailsLimit = 400
    static let reviewDetailsLimit = 1000

    /// The one text the API receives: the label alone, or the label and the details after it.
    /// Details that do not fit are cut at a character boundary, and the label is never cut.
    func payload(details: String, limit: Int) -> String {
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return apiLabel }
        let prefix = apiLabel + ": "
        var room = limit - prefix.utf16.count
        var kept = ""
        for character in trimmed {
            let size = String(character).utf16.count
            guard size <= room else { break }
            kept.append(character)
            room -= size
        }
        return kept.isEmpty ? apiLabel : prefix + kept
    }
}

/// The Reason and Details sections both report sheets share: an inline list of reasons (none
/// chosen to begin with, so Submit stays off until the person picks one) and an optional,
/// named details field.
struct ReportReasonSections: View {
    let reasons: [ReportReason]
    @Binding var selection: ReportReason?
    @Binding var details: String
    /// Characters the details field takes.
    let detailsLimit: Int

    var body: some View {
        Section {
            Picker(String(localized: "report_reason", defaultValue: "Reason"), selection: $selection) {
                ForEach(reasons) { reason in
                    Text(reason.title).tag(Optional(reason))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text(String(localized: "report_reason", defaultValue: "Reason"))
        } footer: {
            // What keeps Submit grey (design review S31), under the list it is waiting for.
            if selection == nil {
                Text(String(localized: "report_choose_reason", defaultValue: "Choose a reason to send the report."))
            }
        }

        Section {
            TextField(
                String(localized: "report_details", defaultValue: "Details (Optional)"),
                text: $details,
                prompt: Text(String(localized: "report_details_prompt", defaultValue: "Anything else we should know?")),
                axis: .vertical
            )
            .lineLimit(3...8)
            .onChange(of: details) { _, text in
                if text.count > detailsLimit { details = String(text.prefix(detailsLimit)) }
            }
        } header: {
            Text(String(localized: "report_details", defaultValue: "Details (Optional)"))
        }
    }
}
