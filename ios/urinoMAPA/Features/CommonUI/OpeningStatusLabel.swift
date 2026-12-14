import SwiftUI

/// Only this small subtree ticks; the map and full detail do not render every second.
/// Renders nothing for a schedule without listed hours (`hasListedHours`).
///
/// The state is told by the symbol's shape and the word, and the color rides on the symbol only:
/// green or red text at this size would be under 3:1, and the state is the most important
/// thing on the row.
struct OpeningStatusLabel: View {
    let schedule: OpeningHoursSchedule
    /// The small status text of a row by default; the card's status line sets its own size.
    var font: Font = AppTheme.metaFont

    var body: some View {
        if schedule.hasListedHours {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let isOpen = schedule.isOpen(at: context.date) {
                    // Not a `Label`: in a List row it reserves a wide column for the icon.
                    HStack(spacing: 3) {
                        Image(systemName: isOpen ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(isOpen ? AppTheme.statusOpen : AppTheme.statusClosed)
                            .accessibilityHidden(true)
                        Text(isOpen ? String(localized: "status_open") : String(localized: "status_closed"))
                            .foregroundStyle(Color.primary)
                    }
                    .font(font)
                } else {
                    Text(String(localized: "status_hours_unknown"))
                        .font(font)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
