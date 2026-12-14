import Foundation

/// Why a search produced no answer, as far as the person can do something about it.
nonisolated enum SearchFailure: Equatable {
    /// The phone is not online: checking the connection helps.
    case offline
    /// Everything else (a server error, a timeout, an answer that cannot be read): trying again may.
    case unavailable

    init(_ error: Error) {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            self = .offline
        default:
            self = .unavailable
        }
    }

    /// A search that was cancelled (a newer one replaced it, or the tab was left) failed at nothing.
    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

/// What the Search tab's results area shows. "Nothing found" is `loaded([])`, which is not the same
/// as a search that has not run (`idle`), is running for the first time (`loading`) or did not get
/// an answer (`failed`): each of these reads differently, and only the last has a way out.
nonisolated enum SearchPhase: Equatable {
    case idle
    /// The first answer is on its way: there is no list to keep on screen.
    case loading
    case loaded([Toilet])
    case failed(SearchFailure)

    var results: [Toilet]? {
        if case .loaded(let toilets) = self { toilets } else { nil }
    }

    /// The part that changes what is drawn; a new list of results changes only its rows.
    enum Stage: Equatable { case idle, loading, loaded, failed }

    var stage: Stage {
        switch self {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }
}
