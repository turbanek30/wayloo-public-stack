import Testing
import Combine
import CoreLocation
import Foundation
@testable import LooCation

// Blocking and hiding (design review K9): the importers' accounts cannot be blocked, the
// block of one that earlier builds allowed is lifted once, and what is hidden can be shown
// again from Settings. Author names (design review V13): an account without a name publishes
// none. HTTP is mocked; nothing here reaches the network. Every store gets its own
// UserDefaults suite, so nothing leaks into another test or into the app's own lists.

// MARK: - Support

/// Its own protocol class and handler, like the other suites.
private final class BlocklistMock: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((BlocklistMock) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            if let handler = Self.handler { handler(self) } else { respond(200, Data("[]".utf8)) }
        }
    }
    override func stopLoading() {}
    func respond(_ status: Int, _ data: Data = Data()) {
        client?.urlProtocol(
            self,
            didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private struct WaitTimeout: Error {}

private func wait(_ seconds: TimeInterval = 5, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw WaitTimeout()
}

/// A request body, decoded: `URLProtocol` receives it as a stream, not as `httpBody`.
private func json(of request: URLRequest) -> Any? {
    var data = request.httpBody
    if data == nil, let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var collected = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 4096)
            if count <= 0 { break }
            collected.append(buffer, count: count)
        }
        data = collected
    }
    return data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
}

private func isolatedDefaults() -> (UserDefaults, cleanup: () -> Void) {
    let name = "BlocklistTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    return (defaults, { defaults.removePersistentDomain(forName: name) })
}

private let importers = ["system", "LOOCATION-SYSTEM", "SYSTEM-BOT-001"]

// MARK: - System accounts

struct SystemAccountTests {
    @Test(arguments: ["system", "LOOCATION-SYSTEM", "SYSTEM-BOT-001"])
    func theThreeImporterIdsAreSystemAccounts(id: String) {
        #expect(isSystemAccount(id))
        #expect(!canBlockAccount(id))
    }

    @Test(arguments: ["SYSTEM", "System", " system ", "loocation-system", "system-bot-001"])
    func caseAndWhitespaceDoNotMakeOneABlockableUser(id: String) {
        #expect(isSystemAccount(id))
        #expect(!canBlockAccount(id))
    }

    @Test(arguments: ["", " ", "\n"])
    func anEmptyIdCannotBeBlocked(id: String) {
        #expect(!isSystemAccount(id))
        #expect(!canBlockAccount(id))
    }

    /// The OSM scripts file a country's imports under made-up people ("Karel P."): importers
    /// too, whatever their names suggest.
    @Test(arguments: ["USER-CZ-001", "USER-AU-006", "user-br-003", " USER-DE-005 "])
    func theImportScriptsPersonasAreSystemAccounts(id: String) {
        #expect(isSystemAccount(id))
        #expect(!canBlockAccount(id))
    }

    /// The owner of every deleted account's toilets: one block would hide all of them.
    @Test(arguments: ["deleted-user", "Deleted-User", " deleted-user "])
    func theAnonymousOwnerOfDeletedAccountsIsASystemAccount(id: String) {
        #expect(isSystemAccount(id))
        #expect(!canBlockAccount(id))
    }

    @Test(arguments: ["USER-CZ-1", "USER-CZ-0001", "USER-CZE-001", "USER-C1-001", "XUSER-CZ-001", "USER-CZ-001-x"])
    func onlyTheExactPersonaShapeCounts(id: String) {
        #expect(!isSystemAccount(id))
    }

    @Test(arguments: [
        "6f1c7f0e-8c5e-4a0e-9d2b-3f2b9f7a1c11", "systemic", "my-system", "anonymous-ios",
    ])
    func peopleAreBlockable(id: String) {
        #expect(!isSystemAccount(id))
        #expect(canBlockAccount(id))
    }
}

// MARK: - The list

struct BlocklistTests {
    @Test func aSystemAccountIsNotBlockedAndNothingChanges() {
        var list = Blocklist()
        for id in importers + ["", " "] {
            let blocked = list.blockUser(id, label: "Importer")
            #expect(!blocked)
        }
        #expect(list.userIds.isEmpty)
        #expect(list.blockedUsers.isEmpty)
    }

    @Test func blockingAndUnblockingOneUser() {
        var list = Blocklist()
        let janaBlocked = list.blockUser("jana", label: "Jana")
        let petrBlocked = list.blockUser("petr", label: "Petr")
        #expect(janaBlocked && petrBlocked)
        list.unblockUser("jana")
        #expect(list.userIds == ["petr"])
        #expect(list.blockedUsers == [BlocklistEntry(id: "petr", label: "Petr")])
    }

    @Test func hidingAndShowingPins() {
        var list = Blocklist()
        list.hidePin("a", label: "Cafe Louvre")
        list.hidePin("b")
        #expect(list.toiletIds == ["a", "b"])
        list.unhidePin("a")
        #expect(list.toiletIds == ["b"])
        list.unhideAllPins()
        #expect(list.toiletIds.isEmpty)
        #expect(list.hiddenPins.isEmpty)
    }

    @Test func unblockAllLeavesHiddenPinsAlone() {
        var list = Blocklist()
        list.blockUser("jana")
        list.hidePin("pin-1")
        list.unblockAllUsers()
        #expect(list.userIds.isEmpty)
        #expect(list.toiletIds == ["pin-1"])
    }

    @Test func namedEntriesComeFirstAlphabeticallyThenTheRestById() {
        var list = Blocklist()
        list.hidePin("z-id")
        list.hidePin("b-id", label: "Zoo")
        list.hidePin("a-id")
        list.hidePin("c-id", label: "alpha")
        #expect(list.hiddenPins.map(\.id) == ["c-id", "b-id", "a-id", "z-id"])
    }

    @Test func aBlankLabelIsNoLabelAndALongOneIsCut() {
        var list = Blocklist()
        list.hidePin("a", label: "   ")
        list.hidePin("b", label: String(repeating: "x", count: 500))
        #expect(list.hiddenPins.first { $0.id == "a" }?.label == nil)
        #expect(list.hiddenPins.first { $0.id == "b" }?.label?.count == 80)
    }

    @Test func roundTripKeepsIdsAndLabelsUnderTheOldKeys() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        var list = Blocklist()
        list.blockUser("jana", label: "Jana")
        list.hidePin("pin-1", label: "Cafe Louvre")
        list.save(to: defaults)

        // The id lists stay where earlier builds kept them, as plain string arrays.
        #expect(Set(defaults.stringArray(forKey: "blockedUserIds") ?? []) == ["jana"])
        #expect(Set(defaults.stringArray(forKey: "blockedToiletIds") ?? []) == ["pin-1"])
        #expect(Blocklist(defaults: defaults) == list)
    }

    @Test func idsFromAnEarlierBuildLoadWithoutLabels() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(["old-user"], forKey: "blockedUserIds")
        defaults.set(["old-pin"], forKey: "blockedToiletIds")
        let list = Blocklist(defaults: defaults)
        #expect(list.blockedUsers == [BlocklistEntry(id: "old-user", label: nil)])
        #expect(list.hiddenPins == [BlocklistEntry(id: "old-pin", label: nil)])
    }

    @Test func labelsOfRemovedEntriesAreNotKept() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        var list = Blocklist()
        list.blockUser("jana", label: "Jana")
        list.hidePin("pin-1", label: "Cafe Louvre")
        list.save(to: defaults)
        list.unblockAllUsers()
        list.unhideAllPins()
        list.save(to: defaults)
        #expect(defaults.dictionary(forKey: "blockedUserLabels") == nil)
        #expect(defaults.dictionary(forKey: "hiddenToiletLabels") == nil)
    }
}

// MARK: - The one-time migration

struct SystemBlockMigrationTests {
    @Test func removesTheImportersAndEmptyIdsAndKeepsPeople() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(["system", "jana", "LOOCATION-SYSTEM", "", "SYSTEM-BOT-001", "petr"], forKey: "blockedUserIds")
        defaults.set(["system": "OSM Import", "jana": "Jana"], forKey: "blockedUserLabels")

        Blocklist.purgeSystemUsers(in: defaults)

        #expect(Set(defaults.stringArray(forKey: "blockedUserIds") ?? []) == ["jana", "petr"])
        #expect(defaults.dictionary(forKey: "blockedUserLabels") as? [String: String] == ["jana": "Jana"])
        #expect(defaults.bool(forKey: "systemBlockedUsersPurged.v2"))
    }

    @Test func liftsAnEarlierBlockOfAnImportScriptPersona() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(["USER-CZ-001", "jana"], forKey: "blockedUserIds")
        defaults.set(["USER-CZ-001": "Karel P.", "jana": "Jana"], forKey: "blockedUserLabels")

        Blocklist.purgeSystemUsers(in: defaults)

        #expect(defaults.stringArray(forKey: "blockedUserIds") == ["jana"])
        #expect(defaults.dictionary(forKey: "blockedUserLabels") as? [String: String] == ["jana": "Jana"])
    }

    /// A device that ran the first purge still loses its block of `deleted-user`, once.
    @Test func liftsABlockOfTheDeletedUserAfterTheFirstPurge() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: "systemBlockedUsersPurged.v1")
        defaults.set(["deleted-user", "jana"], forKey: "blockedUserIds")
        defaults.set(["jana": "Jana"], forKey: "blockedUserLabels")

        Blocklist.purgeSystemUsers(in: defaults)

        #expect(defaults.stringArray(forKey: "blockedUserIds") == ["jana"])
        #expect(defaults.dictionary(forKey: "blockedUserLabels") as? [String: String] == ["jana": "Jana"])
    }

    @Test func leavesHiddenPinsAlone() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(["system"], forKey: "blockedToiletIds")
        defaults.set(["system"], forKey: "blockedUserIds")
        Blocklist.purgeSystemUsers(in: defaults)
        #expect(defaults.stringArray(forKey: "blockedToiletIds") == ["system"])
    }

    @Test func runsOnlyOnce() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(["system"], forKey: "blockedUserIds")
        Blocklist.purgeSystemUsers(in: defaults)
        #expect(defaults.stringArray(forKey: "blockedUserIds") == [])

        // Whatever is written afterwards is the person's own doing.
        defaults.set(["system", "jana"], forKey: "blockedUserIds")
        Blocklist.purgeSystemUsers(in: defaults)
        #expect(defaults.stringArray(forKey: "blockedUserIds") == ["system", "jana"])
    }

    @Test func aFreshInstallJustSetsTheFlag() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        Blocklist.purgeSystemUsers(in: defaults)
        #expect(defaults.bool(forKey: "systemBlockedUsersPurged.v2"))
        #expect(defaults.object(forKey: "blockedUserIds") == nil)
    }
}

// MARK: - In the store

private enum Wire {
    static func row(_ id: String, by creator: String, name: String? = nil, lat: Double = 50) -> [String: Any] {
        var row: [String: Any] = [
            "id": id, "name": "Place \(id)", "type": "public", "rating": 4, "lat": lat, "lng": 14.0,
            "created_at": "2026-10-08T12:30:00Z", "created_by": creator,
        ]
        if let name { row["created_by_name"] = name }
        return row
    }

    static func features(_ rows: [[String: Any]]) throws -> Data {
        let pins = rows.enumerated().map { index, row -> [String: Any] in
            ["kind": "pin", "id": "pin:\(row["id"] as! String)", "lat": 50.0 + Double(index) * 0.001, "lng": 14.0,
             "count": 1, "toilet": row]
        }
        return try JSONSerialization.data(withJSONObject: [
            "features": pins, "feature_count": pins.count, "source_count": pins.count, "max_features": 320,
        ] as [String: Any])
    }

    static let bbox: [String: Double] = ["minLat": 49.9, "maxLat": 50.1, "minLng": 13.9, "maxLng": 14.1]
}

@Suite(.serialized) @MainActor
struct BlocklistStoreTests {
    private let importedA = "11111111-1111-4111-8111-111111111111"
    private let importedB = "22222222-2222-4222-8222-222222222222"
    private let janas = "33333333-3333-4333-8333-333333333333"
    private let petrs = "44444444-4444-4444-8444-444444444444"

    @MainActor private final class Harness {
        let defaults: UserDefaults
        let store: DataStore
        private let cleanup: () -> Void

        init(blockedUsers: [String]? = nil, hiddenPins: [String]? = nil, signedInAs userID: String? = nil) {
            let (defaults, cleanup) = isolatedDefaults()
            self.defaults = defaults
            self.cleanup = cleanup
            if let blockedUsers { defaults.set(blockedUsers, forKey: "blockedUserIds") }
            if let hiddenPins { defaults.set(hiddenPins, forKey: "blockedToiletIds") }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [BlocklistMock.self]
            store = DataStore(
                api: CloudflareService(session: URLSession(configuration: configuration)),
                restorePersistedState: false,
                blockDefaults: defaults)
            // A My Needs profile saved on the simulator would otherwise filter the fixtures out.
            store.resetFilters()
            if let userID {
                store.currentUser = AppUser(id: userID, aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
            }
        }

        func finish() {
            store.pauseAutoRefresh()
            BlocklistMock.handler = nil
            cleanup()
        }

        var pinIDs: Set<String> {
            Set(store.mapFeatures.compactMap { feature -> String? in
                guard case .pin(let toilet) = feature else { return nil }
                return toilet.id
            })
        }
    }

    /// Serves `rows` as the map's features and as search results.
    private func serve(_ rows: [[String: Any]]) throws {
        let features = try Wire.features(rows)
        let results = try JSONSerialization.data(withJSONObject: rows)
        BlocklistMock.handler = { request in
            let path = request.request.url?.path ?? ""
            if path.hasSuffix("/map/features") {
                request.respond(200, features)
            } else if path.hasSuffix("/search") {
                request.respond(200, results)
            } else {
                request.respond(200, Data("[]".utf8))
            }
        }
    }

    private var everyone: [[String: Any]] {
        [
            Wire.row(importedA, by: "system"), Wire.row(importedB, by: "SYSTEM-BOT-001"),
            Wire.row(janas, by: "jana"), Wire.row(petrs, by: "petr"),
        ]
    }

    @Test func blockingAPersonHidesTheirPinsAndKeepsTheImportedOnes() async throws {
        let h = Harness()
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs.count == 4 }

        h.store.blockUser(userId: "jana", name: "Jana")
        try await wait { h.pinIDs == [importedA, importedB, petrs] }

        // What the next load brings is filtered too.
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14, force: true)
        try await wait { h.pinIDs == [importedA, importedB, petrs] }
        #expect(h.store.blocklist.blockedUsers == [BlocklistEntry(id: "jana", label: "Jana")])
    }

    @Test func blockingAnImporterAccountChangesNothing() async throws {
        let h = Harness()
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs.count == 4 }

        for id in importers + ["", " "] {
            #expect(!h.store.canBlockUser(userId: id))
            h.store.blockUser(userId: id)
        }
        #expect(h.store.blocklist.userIds.isEmpty)
        #expect((h.defaults.stringArray(forKey: "blockedUserIds") ?? []).isEmpty)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14, force: true)
        try await wait { h.pinIDs.count == 4 }
    }

    @Test func blockIsNotOfferedForYourselfOrForSomeoneAlreadyBlocked() {
        let h = Harness(signedInAs: "me")
        defer { h.finish() }
        #expect(!h.store.canBlockUser(userId: "me"))
        #expect(h.store.canBlockUser(userId: "jana"))
        h.store.blockUser(userId: "jana")
        #expect(!h.store.canBlockUser(userId: "jana"))
        h.store.blockUser(userId: "me")
        #expect(h.store.blocklist.userIds == ["jana"])
    }

    @Test func aSystemBlockFromAnEarlierBuildIsLiftedBeforeTheFirstMapLoad() async throws {
        // Someone who tapped Block on an imported place: the map showed almost nothing.
        let h = Harness(blockedUsers: ["system", "SYSTEM-BOT-001", "petr"])
        defer { h.finish() }
        #expect(h.store.blocklist.userIds == ["petr"])
        #expect(Set(h.defaults.stringArray(forKey: "blockedUserIds") ?? []) == ["petr"])

        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs == [importedA, importedB, janas] }
    }

    @Test func unblockingBringsTheirPinsBackWithoutARestart() async throws {
        let h = Harness(blockedUsers: ["jana"])
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs == [importedA, importedB, petrs] }

        h.store.unblockUser(id: "jana")
        try await wait { h.pinIDs.count == 4 }
        #expect(h.store.blocklist.userIds.isEmpty)
        #expect(h.defaults.stringArray(forKey: "blockedUserIds") == [])
    }

    @Test func unblockAllBringsBackEveryBlockedUser() async throws {
        let h = Harness(blockedUsers: ["jana", "petr"])
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs == [importedA, importedB] }

        h.store.unblockAllUsers()
        try await wait { h.pinIDs.count == 4 }
    }

    @Test func hidingKeepsTheNameAndShowingAgainBringsThePinBack() async throws {
        let h = Harness()
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs.count == 4 }
        let toilet = try #require(h.store.mapFeatures.compactMap { feature -> Toilet? in
            if case .pin(let toilet) = feature, toilet.id == janas { return toilet }
            return nil
        }.first)

        await h.store.hide(toilet)
        try await wait { !h.pinIDs.contains(janas) }
        #expect(h.store.blocklist.hiddenPins == [BlocklistEntry(id: janas, label: "Place \(janas)")])

        h.store.unhidePin(id: janas)
        try await wait { h.pinIDs.contains(janas) }
        #expect(h.store.blocklist.hiddenPins.isEmpty)
    }

    @Test func showAllBringsBackEveryHiddenPin() async throws {
        let h = Harness(hiddenPins: [janas, petrs])
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs == [importedA, importedB] }

        h.store.unhideAllPins()
        try await wait { h.pinIDs.count == 4 }
    }

    @Test func searchFollowsTheListsOnEveryQuery() async throws {
        let h = Harness(blockedUsers: ["jana"], hiddenPins: [petrs])
        defer { h.finish() }
        try serve(everyone)
        func found() async throws -> Set<String> {
            Set(try await h.store.searchToilets(query: "place", near: nil).map(\.id))
        }
        #expect(try await found() == [importedA, importedB])

        h.store.unblockUser(id: "jana")
        #expect(try await found() == [importedA, importedB, janas])
        h.store.unhidePin(id: petrs)
        #expect(try await found().count == 4)
    }

    // MARK: Nearest (design review V22)

    /// The Worker answers Nearest with `nearest`, whatever this iPhone hides; `loaded` is the map.
    private func serveNearest(_ nearest: [String: Any], loaded rows: [[String: Any]]) throws {
        let features = try Wire.features(rows)
        let answer = try JSONSerialization.data(withJSONObject: ["toilet": nearest])
        BlocklistMock.handler = { request in
            let path = request.request.url?.path ?? ""
            if path.hasSuffix("/map/features") {
                request.respond(200, features)
            } else if path.hasSuffix("/map/nearest") {
                request.respond(200, answer)
            } else {
                request.respond(200, Data("[]".utf8))
            }
        }
    }

    private let here = CLLocation(latitude: 50, longitude: 14)

    @Test func nearestDoesNotOfferABlockedUsersToiletButTheNearestOneStillShown() async throws {
        let h = Harness(blockedUsers: ["jana"])
        defer { h.finish() }
        let blocked = Wire.row(janas, by: "jana", lat: 50.0001)
        try serveNearest(blocked, loaded: [blocked, Wire.row(petrs, by: "petr", lat: 50.01), Wire.row(importedA, by: "system", lat: 50.02)])
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs == [petrs, importedA] }

        #expect(await h.store.nearestToilet(to: here)?.id == petrs)

        // Unblocked, the Worker's answer is the one that counts again.
        h.store.unblockUser(id: "jana")
        #expect(await h.store.nearestToilet(to: here)?.id == janas)
    }

    @Test func nearestDoesNotOfferAPinThatWasHidden() async throws {
        let h = Harness(hiddenPins: [janas])
        defer { h.finish() }
        let hidden = Wire.row(janas, by: "jana", lat: 50.0001)
        try serveNearest(hidden, loaded: [hidden, Wire.row(petrs, by: "petr", lat: 50.01)])
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs == [petrs] }

        #expect(await h.store.nearestToilet(to: here)?.id == petrs)
    }

    @Test func nearestFindsNothingWhenEverythingNearbyIsHidden() async throws {
        let h = Harness(blockedUsers: ["jana"])
        defer { h.finish() }
        let blocked = Wire.row(janas, by: "jana", lat: 50.0001)
        try serveNearest(blocked, loaded: [blocked])
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)

        #expect(await h.store.nearestToilet(to: here) == nil)
    }

    @Test func aReportedPinIsListedAsHiddenToo() async throws {
        let h = Harness(signedInAs: "me")
        defer { h.finish() }
        try serve(everyone)
        await h.store.fetchVisibleToilets(bbox: Wire.bbox, zoom: 14)
        try await wait { h.pinIDs.count == 4 }

        #expect(await h.store.report(toiletId: janas, reason: "Spam").isDone)
        #expect(h.store.blocklist.toiletIds == [janas])
    }

    @Test func theListIsPublishedSoSettingsFollowsIt() async throws {
        let h = Harness()
        defer { h.finish() }
        var changes = 0
        let subscription = h.store.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        h.store.blockUser(userId: "jana", name: "Jana")
        #expect(changes >= 1)
    }
}

// MARK: - Author names (V13)

@MainActor
struct DisplayNameTests {
    private func user(name: String?, email: String? = "jana.novakova@example.com") -> AppUser {
        AppUser(
            id: "6f1c7f0e-8c5e-4a0e-9d2b-3f2b9f7a1c11", aud: nil, email: email, phone: nil, appMetadata: nil,
            userMetadata: AppUserMetadata(email: email, emailVerified: true, name: name, phoneVerified: nil, sub: nil))
    }

    @Test func aChosenNameIsThePublicName() {
        #expect(user(name: "Jana").publicDisplayName == "Jana")
        #expect(user(name: "  Jana N.  ").publicDisplayName == "Jana N.")
    }

    @Test func withoutANameThereIsNoPublicNameNeitherTheEmailNorTheId() {
        #expect(user(name: nil).publicDisplayName == nil)
        #expect(user(name: "").publicDisplayName == nil)
        #expect(user(name: "  \n").publicDisplayName == nil)
        let bare = AppUser(id: "abc", aud: nil, email: "jana@example.com", phone: nil, appMetadata: nil, userMetadata: nil)
        #expect(bare.publicDisplayName == nil)
    }
}

/// In the suite above: the mock's handler is one static, so suites that use it cannot run
/// side by side.
extension BlocklistStoreTests {
    private func makeStore(defaults: UserDefaults, email: String?, name: String?) -> DataStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BlocklistMock.self]
        let store = DataStore(
            api: CloudflareService(session: URLSession(configuration: configuration)),
            restorePersistedState: false,
            blockDefaults: defaults,
            authorDefaults: defaults)
        store.resetFilters()
        store.currentUser = AppUser(
            id: "6f1c7f0e-8c5e-4a0e-9d2b-3f2b9f7a1c11", aud: nil, email: email, phone: nil, appMetadata: nil,
            userMetadata: AppUserMetadata(email: email, emailVerified: true, name: name, phoneVerified: nil, sub: nil))
        return store
    }

    @Test func aReviewFromAnAccountWithoutANameSendsNoAuthorName() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana.novakova@example.com", name: nil)
        var review: [String: Any]?
        BlocklistMock.handler = { request in
            if request.request.httpMethod == "POST", request.request.url?.path.hasSuffix("/reviews") == true {
                review = json(of: request.request) as? [String: Any]
            }
            request.respond(200, Data("[]".utf8))
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        #expect(await store.submitReview(toiletId: "t1", rating: 4, comment: "Clean").isDone)
        let body = try #require(review)
        #expect(body["user_name"] is NSNull, "\(body)")
        #expect(!String(describing: body).contains("example.com"))
    }

    // The card lists the review it gets back, without a reload (design review P6).

    @Test func aPublishedReviewComesBackAsTheCardListsIt() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        BlocklistMock.handler = { request in
            if request.request.httpMethod == "POST", request.request.url?.path.hasSuffix("/reviews") == true {
                request.respond(200, Data(#"{"success":true,"id":"review-9"}"#.utf8))
            } else {
                request.respond(200, Data("[]".utf8))
            }
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        let outcome = await store.submitReview(toiletId: "t1", rating: 4, comment: "Clean")
        guard case .published(let review) = outcome else {
            Issue.record("expected a published review, got \(outcome)")
            return
        }
        #expect(review.id == "review-9")
        #expect(review.toiletId == "t1")
        #expect(review.userId == store.currentUser?.id)
        #expect(review.userName == "Jana")
        #expect(review.rating == 4)
        #expect(review.comment == "Clean")
        #expect(review.createdAt != nil)
    }

    @Test func aReviewHeldForModerationIsNotListed() async {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        BlocklistMock.handler = { request in
            if request.request.httpMethod == "POST", request.request.url?.path.hasSuffix("/reviews") == true {
                request.respond(200, Data(#"{"success":true,"id":"review-9","pending_review":true}"#.utf8))
            } else {
                request.respond(200, Data("[]".utf8))
            }
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        #expect(await store.submitReview(toiletId: "t1", rating: 4, comment: nil) == .pendingReview)
    }

    @Test func withShowMyNameOffTheListedReviewHasNoAuthorEither() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        defaults.set(false, forKey: "profileShowAuthor")
        BlocklistMock.handler = { request in request.respond(200, Data("[]".utf8)) }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        let outcome = await store.submitReview(toiletId: "t1", rating: 5, comment: "")
        guard case .published(let review) = outcome else {
            Issue.record("expected a published review, got \(outcome)")
            return
        }
        #expect(review.userName == nil)
        #expect(review.comment == nil)
    }

    @Test func aNewToiletFromAnAccountWithoutANameCarriesNoAuthorName() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana.novakova@example.com", name: nil)
        var posted: [String: Any]?
        BlocklistMock.handler = { request in
            if request.request.httpMethod == "POST", request.request.url?.path.hasSuffix("/toilets") == true {
                // The Worker takes the toilet as a one-element array and answers with the same.
                posted = (json(of: request.request) as? [[String: Any]])?.first
                request.respond(201, (try? JSONSerialization.data(withJSONObject: [Wire.row(UUID().uuidString, by: "jana")])) ?? Data())
            } else {
                request.respond(200, Data("{\"toilets_added\":0,\"reviews_written\":0}".utf8))
            }
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        var input = NewToiletInput()
        input.coordinate = CLLocationCoordinate2D(latitude: 50, longitude: 14)
        #expect((await store.addToilet(from: input)).isPublished)
        let body = try #require(posted)
        // Absent or null, but never the address (or the account id).
        #expect(body["created_by_name"] == nil || body["created_by_name"] is NSNull, "\(body)")
        #expect(!String(describing: body).contains("example.com"))
    }

    @Test func turningShowMyNameOnWithoutANameAsksTheServerToPublishNone() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana.novakova@example.com", name: nil)
        var patch: [String: Any]?
        BlocklistMock.handler = { request in
            if request.request.httpMethod == "PATCH" { patch = json(of: request.request) as? [String: Any] }
            request.respond(200, Data("[]".utf8))
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        await store.applyAuthorPreference(showName: true)
        let body = try #require(patch)
        #expect(body["created_by_name"] is NSNull, "\(body)")
    }

    // The Worker stores the account's own name on every new place and review and ignores the
    // one in the body, so "Show my name" off has to clear it again afterwards.

    @Test func withShowMyNameOffANewReviewIsFollowedByTheClearingPatch() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        defaults.set(false, forKey: "profileShowAuthor")
        var log: [String] = []
        var patch: [String: Any]?
        BlocklistMock.handler = { request in
            let method = request.request.httpMethod ?? "GET"
            log.append("\(method) \(request.request.url?.path ?? "")")
            if method == "PATCH" { patch = json(of: request.request) as? [String: Any] }
            request.respond(200, Data("[]".utf8))
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        #expect(await store.submitReview(toiletId: "t1", rating: 4, comment: "Clean").isDone)
        let post = try #require(log.firstIndex { $0.hasPrefix("POST") && $0.hasSuffix("/reviews") })
        let clear = try #require(log.firstIndex { $0.hasPrefix("PATCH") }, "\(log)")
        #expect(post < clear)
        #expect(log.firstIndex { $0.hasPrefix("GET") && $0.hasSuffix("/toilets") }.map { clear < $0 } ?? true,
                "the refresh must not run before the name is cleared: \(log)")
        #expect(patch?["created_by_name"] is NSNull, "\(String(describing: patch))")
    }

    @Test func withShowMyNameOnNothingIsClearedAfterANewReview() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        var methods: [String] = []
        BlocklistMock.handler = { request in
            methods.append(request.request.httpMethod ?? "GET")
            request.respond(200, Data("[]".utf8))
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        #expect(await store.submitReview(toiletId: "t1", rating: 4, comment: nil).isDone)
        #expect(!methods.contains("PATCH"), "\(methods)")
    }

    @Test func withShowMyNameOffANewToiletShowsNoAuthorHereEitherAndTheNameIsClearedOnTheServer() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        defaults.set(false, forKey: "profileShowAuthor")
        var patched = false
        BlocklistMock.handler = { request in
            if request.request.httpMethod == "PATCH" { patched = true }
            if request.request.httpMethod == "POST", request.request.url?.path.hasSuffix("/toilets") == true {
                // What the Worker answers: it filed the toilet under the account's own name.
                request.respond(201, (try? JSONSerialization.data(
                    withJSONObject: [Wire.row(UUID().uuidString, by: "6f1c7f0e-8c5e-4a0e-9d2b-3f2b9f7a1c11", name: "Jana")])) ?? Data())
            } else {
                request.respond(200, Data("{\"toilets_added\":0,\"reviews_written\":0}".utf8))
            }
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        var input = NewToiletInput()
        input.coordinate = CLLocationCoordinate2D(latitude: 50, longitude: 14)
        #expect((await store.addToilet(from: input)).isPublished)
        #expect(patched)
        let added = try #require(store.toilets.first)
        #expect(added.authorName == nil)
    }

    @Test func aFailedClearingDoesNotFailTheContribution() async throws {
        let (defaults, cleanup) = isolatedDefaults()
        let store = makeStore(defaults: defaults, email: "jana@example.com", name: "Jana")
        defaults.set(false, forKey: "profileShowAuthor")
        BlocklistMock.handler = { request in
            request.respond(request.request.httpMethod == "PATCH" ? 500 : 200, Data("[]".utf8))
        }
        defer { store.pauseAutoRefresh(); BlocklistMock.handler = nil; cleanup() }

        #expect(await store.submitReview(toiletId: "t1", rating: 5, comment: nil).isDone)
        #expect(store.errorAlert == nil)
    }
}
