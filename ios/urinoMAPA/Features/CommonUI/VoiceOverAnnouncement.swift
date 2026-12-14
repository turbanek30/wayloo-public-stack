import SwiftUI

/// Speaks a message that has no element to focus: a toast, a saved confirmation, data that
/// arrived behind a placeholder. Text that only appears on screen is never read by VoiceOver.
enum VoiceOverAnnouncement {
    /// Low priority by default, so it waits for VoiceOver to finish reading what was just
    /// tapped. `urgent` is for the answer to something the person asked for, which must not be
    /// dropped for a card that opens at the same moment.
    static func post(_ string: String, urgent: Bool = false) {
        var text = AttributedString(string)
        text.accessibilitySpeechAnnouncementPriority = urgent ? .high : .low
        AccessibilityNotification.Announcement(text).post()
    }
}
