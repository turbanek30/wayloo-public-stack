import ActivityKit
import Combine
import Foundation
import UIKit

@MainActor
final class NavigationLiveActivityManager: ObservableObject {
    static let shared = NavigationLiveActivityManager()

    @Published var isActive = false
    private(set) var destinationID: String?
    /// Where the running walk goes, so its card can be redrawn when Settings changes what the Lock
    /// Screen may say about it (`lockScreenPrivacyDidChange`).
    private var destination: Toilet?

    private var activity: Activity<NavigationActivityAttributes>?
    /// The activity of a finished walk, kept while its arrival card is on the Lock Screen. It is no
    /// longer `activity` (nothing updates it), but "Done" and the next walk must still be able to
    /// take it down before its own dismissal date.
    private var arrivedActivity: Activity<NavigationActivityAttributes>?
    private var arrivedEnding: Task<Void, Never>?
    private var lastState: NavigationActivityAttributes.ContentState?
    private var heartbeat: Task<Void, Never>?
    private var backgroundObserver: AnyCancellable?

    /// How long after an update iOS keeps showing the content as current. Past it the widget
    /// renders its stale state ("Open the app to update"), which is what a phone sees once the app
    /// stops running: a killed or suspended app can no longer update or end the activity.
    static let staleInterval: TimeInterval = 120

    /// How often the running app re-sends the last state so a user standing still (no location
    /// fix, hence no update) does not see a stale activity. Must stay well under `staleInterval`.
    static let heartbeatInterval: TimeInterval = 45

    /// The stale interval once the app has left the screen without background location (When In
    /// Use, which is all navigation asks for). The fixes stop there and so do the updates: the
    /// distance and the turn on the card are frozen. After a minute of walking, about 80 m, they
    /// are no longer roughly right, so the card says it is out of date then instead of showing a
    /// frozen figure as live for the full `staleInterval`.
    static let frozenStaleInterval: TimeInterval = 60

    /// How long the arrival card stays on the Lock Screen when nobody taps Done: long enough to be
    /// seen when the phone comes out of the pocket at the door, short enough not to say
    /// "navigating" to nowhere for hours (the default policy keeps an ended card up to 4).
    static let arrivedLingerInterval: TimeInterval = 10 * 60

    /// The Settings switch "Show Toilet Name on Lock Screen" (design review N10). The Lock Screen is
    /// seen by anyone near the phone, for the whole walk and the arrival card after it, and for
    /// people with IBD or a stoma how often they head to a toilet is private.
    nonisolated static let showsDestinationNameKey = "liveActivityShowsDestinationName"

    /// On unless turned off, so nothing changes for anyone who never opens the setting.
    nonisolated static func showsDestinationName(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showsDestinationNameKey) as? Bool ?? true
    }

    /// What the Lock Screen and the Dynamic Island say about where the walk goes. With the name
    /// turned off nothing of the place is shown: no name, no note, and a pin instead of 🚻, so the
    /// card reads as directions to somewhere. The turns and the distance stay; they are the point.
    static func attributes(
        for toilet: Toilet, initialDistance: Double, showsName: Bool
    ) -> NavigationActivityAttributes {
        guard showsName else {
            return NavigationActivityAttributes(
                destinationName: String(localized: "live_activity_private_destination", defaultValue: "Destination"),
                destinationAddress: "",
                destinationEmoji: "📍",
                initialDistanceMeters: max(initialDistance, 1)
            )
        }
        // A drinking-water or baby-changing place is not a toilet: label it by its layer.
        let isToilet = toilet.resolvedCategory == .toilet
        return NavigationActivityAttributes(
            destinationName: toilet.displayName,
            destinationAddress: toilet.note.isEmpty
                ? (isToilet ? toilet.type.label : toilet.resolvedCategory.label)
                : String(toilet.note.prefix(50)),
            destinationEmoji: isToilet
                ? toilet.emoji
                : toilet.resolvedCategory.emoji,
            initialDistanceMeters: max(initialDistance, 1)
        )
    }

    static func staleDate(from now: Date = Date()) -> Date {
        now.addingTimeInterval(staleInterval)
    }

    static func frozenStaleDate(from now: Date = Date()) -> Date {
        now.addingTimeInterval(frozenStaleInterval)
    }

    private init() {
        // From the app, not from a view's scene phase: a walk goes on while another tab is open.
        backgroundObserver = NotificationCenter.default
            .publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.freezeIfLocationStops() }
    }

    /// Ends every navigation Live Activity this process does not own. Run at launch, when none
    /// can be ours: navigation state does not survive a relaunch, so an activity that is still
    /// there belongs to a terminated run and would otherwise sit on the Lock Screen indefinitely.
    func endOrphanedActivities() async {
        await Self.end(orphanedActivities())
    }

    private func orphanedActivities() -> [Activity<NavigationActivityAttributes>] {
        let ownIDs = [activity?.id, arrivedActivity?.id]
        return Activity<NavigationActivityAttributes>.activities.filter { !ownIDs.contains($0.id) }
    }

    private static func end(_ activities: [Activity<NavigationActivityAttributes>]) async {
        for activity in activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    func startNavigation(to toilet: Toilet, initialDistance: Double, step: NavigationStep?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            #if DEBUG
            print("[NavigationLiveActivity] Live Activities not enabled")
            #endif
            return
        }

        if isActive {
            stopNavigation()
        }
        // The last walk's arrival card has had its time: this walk gets the Lock Screen.
        dismissArrivedActivity()

        // Anything else still alive (a ghost the launch cleanup could not end) is not ours;
        // end it before the new one is requested so it cannot count against the system limit.
        let orphans = orphanedActivities()
        Task { await Self.end(orphans) }

        let attributes = Self.attributes(
            for: toilet, initialDistance: initialDistance, showsName: Self.showsDestinationName())

        let state = NavigationActivityAttributes.ContentState(
            distanceMeters: initialDistance,
            currentInstruction: step?.instruction ?? String(localized: "nav_continue", defaultValue: "Continue straight"),
            maneuverSymbolName: Self.symbolName(for: step),
            hasArrived: false
        )

        do {
            let content = ActivityContent(state: state, staleDate: Self.staleDate())
            activity = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            lastState = state
            startHeartbeat()
            isActive = true
            destinationID = toilet.id
            destination = toilet
            #if DEBUG
            print("[NavigationLiveActivity] Started for \(toilet.name) at \(Int(initialDistance))m")
            #endif
        } catch {
            #if DEBUG
            print("[NavigationLiveActivity] Failed to start: \(error.localizedDescription)")
            #endif
        }
    }

    /// Settings changed what the Lock Screen may say. An activity's destination cannot be changed
    /// once it is up, and the switch is most likely turned off right after the name was seen on a
    /// running walk, so that walk gets a new card at once, with the same progress and turn. An
    /// arrival card that would still name the place is taken down.
    func lockScreenPrivacyDidChange() {
        let showsName = Self.showsDestinationName()
        if !showsName { dismissArrivedActivity() }
        guard let old = activity, let destination, let state = lastState else { return }
        let attributes = Self.attributes(
            for: destination, initialDistance: old.attributes.initialDistanceMeters, showsName: showsName)
        do {
            // The new card first, so the Lock Screen is never without one.
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Self.staleDate()),
                pushType: nil
            )
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        } catch {
            #if DEBUG
            print("[NavigationLiveActivity] Failed to redraw: \(error.localizedDescription)")
            #endif
        }
    }

    func updateNavigation(distanceMeters: Double, step: NavigationStep?) {
        guard let activity else { return }

        let state = NavigationActivityAttributes.ContentState(
            distanceMeters: distanceMeters,
            currentInstruction: step?.instruction ?? String(localized: "nav_continue", defaultValue: "Continue straight"),
            maneuverSymbolName: Self.symbolName(for: step),
            hasArrived: false
        )
        lastState = state
        // A real update after a freeze: the figures are live again, and so is the heartbeat.
        if heartbeat == nil { startHeartbeat() }

        Task {
            await activity.update(ActivityContent(state: state, staleDate: Self.staleDate()))
        }
    }

    /// The app has left the screen. With background location (Always) the updates go on. Without
    /// it they stop now, so the heartbeat must not keep re-dating a frozen distance, and the card
    /// turns stale `frozenStaleInterval` from now. The next real update undoes this.
    private func freezeIfLocationStops() {
        guard let activity, let state = lastState,
              !LocationManager.shared.tracksNavigationInBackground else { return }
        heartbeat?.cancel()
        heartbeat = nil
        Task {
            await activity.update(ActivityContent(state: state, staleDate: Self.frozenStaleDate()))
        }
    }

    /// The walk is over: the card turns into the arrival card and stays for `arrivedLingerInterval`
    /// (or until Done, or the next walk). It no longer follows the walk, so it stops being `activity`.
    func finishNavigation() {
        guard let activity else { return }

        let finalState = Self.arrivedState()
        arrivedActivity = activity
        arrivedEnding = Task {
            await activity.end(
                ActivityContent(state: finalState, staleDate: nil),
                dismissalPolicy: .after(Date().addingTimeInterval(Self.arrivedLingerInterval))
            )
        }

        clearActivity()
        #if DEBUG
        print("[NavigationLiveActivity] Finished")
        #endif
    }

    /// What the card says on arrival. The widget draws its own header, checkmark and no distance
    /// from `hasArrived`; the text here is what VoiceOver and the island's bottom line fall back on.
    static func arrivedState() -> NavigationActivityAttributes.ContentState {
        NavigationActivityAttributes.ContentState(
            distanceMeters: 0,
            currentInstruction: String(localized: "nav_arrive", defaultValue: "You have arrived"),
            maneuverSymbolName: "checkmark.circle.fill",
            hasArrived: true
        )
    }

    /// Done, or a walk that ends without arriving. After an arrival `activity` is already gone, so
    /// Done used to find nothing to end and left the "arrived" card up for its full lingering time.
    func stopNavigation() {
        dismissArrivedActivity()
        guard let activity else { return }

        let finalState = NavigationActivityAttributes.ContentState(
            distanceMeters: 0,
            currentInstruction: String(localized: "nav_dismiss", defaultValue: "Done"),
            maneuverSymbolName: "xmark.circle.fill",
            hasArrived: false
        )

        Task {
            await activity.end(
                ActivityContent(state: finalState, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }

        clearActivity()
        #if DEBUG
        print("[NavigationLiveActivity] Stopped")
        #endif
    }

    /// Takes the arrival card down at once. It waits for the arrival content to be handed over
    /// first, so a quick Done cannot overtake it.
    private func dismissArrivedActivity() {
        guard let arrived = arrivedActivity else { return }
        let ending = arrivedEnding
        arrivedActivity = nil
        arrivedEnding = nil
        Task {
            await ending?.value
            await arrived.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func clearActivity() {
        heartbeat?.cancel()
        heartbeat = nil
        lastState = nil
        activity = nil
        destinationID = nil
        destination = nil
        isActive = false
    }

    /// Re-sends the last state with a fresh stale date while the app is running, so the
    /// activity only turns stale when the app has stopped updating it.
    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.heartbeatInterval))
                guard !Task.isCancelled,
                      let self,
                      let activity = self.activity,
                      let state = self.lastState else { return }
                await activity.update(ActivityContent(state: state, staleDate: Self.staleDate()))
            }
        }
    }

    /// The panel's glyph (`Maneuver.symbolName`). Without a step the instruction is "Continue
    /// straight", and so is the glyph.
    static func symbolName(for step: NavigationStep?) -> String {
        (step?.maneuver ?? .straight).symbolName
    }
}
