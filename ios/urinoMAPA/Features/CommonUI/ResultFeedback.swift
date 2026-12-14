import SwiftUI

/// The haptic for an answer a screen shows (design review P4). The store used to play one for
/// every write on its own, apart from the view: an error buzzed where nothing was shown, a toast
/// and the store both played success, and the timing followed the request, not the screen. Now a
/// view sets one of these in the same update that shows the answer, and `resultFeedback` plays it.
///
/// Every value is new, so two failures in a row are felt twice.
struct ResultFeedback: Equatable {
    let id = UUID()
    let feedback: SensoryFeedback

    static var success: ResultFeedback { ResultFeedback(feedback: .success) }
    static var error: ResultFeedback { ResultFeedback(feedback: .error) }

    /// Success for `.done`, error for `.failed`.
    init(_ result: ActionResult) {
        feedback = result.isDone ? .success : .error
    }

    private init(feedback: SensoryFeedback) {
        self.feedback = feedback
    }

    static func == (lhs: ResultFeedback, rhs: ResultFeedback) -> Bool { lhs.id == rhs.id }
}

extension View {
    /// Plays `event` when it changes to a new value.
    func resultFeedback(_ event: ResultFeedback?) -> some View {
        sensoryFeedback(trigger: event) { _, new in new?.feedback }
    }
}
