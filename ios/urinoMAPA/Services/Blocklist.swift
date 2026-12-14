import Foundation

/// One row of the Blocked users or Hidden pins list in Settings.
nonisolated struct BlocklistEntry: Identifiable, Equatable {
    let id: String
    /// What the person saw when they hid it (a pin's name, a user's display name). Nil for
    /// entries made before names were kept, and for ones that never had a name.
    let label: String?
}

/// What this device hides: single pins, and whole users with everything they added. It never
/// leaves the device. The ids decide what is filtered out of the map and search; the labels
/// only let Settings show something better than an id.
///
/// The id lists keep the UserDefaults keys the app has always used, so what people already
/// blocked or hid carries over.
nonisolated struct Blocklist: Equatable {
    static let toiletsKey = "blockedToiletIds"
    static let usersKey = "blockedUserIds"
    static let toiletLabelsKey = "hiddenToiletLabels"
    static let userLabelsKey = "blockedUserLabels"
    /// Set once `purgeSystemUsers` has run. v2 runs it again for `deleted-user`, which builds
    /// from before it joined the system accounts let people block.
    static let systemPurgeKey = "systemBlockedUsersPurged.v2"

    private static let maxLabelLength = 80

    private(set) var toiletIds: Set<String> = []
    private(set) var userIds: Set<String> = []
    private var toiletLabels: [String: String] = [:]
    private var userLabels: [String: String] = [:]

    init() {}

    init(defaults: UserDefaults) {
        toiletIds = Set(defaults.stringArray(forKey: Self.toiletsKey) ?? [])
        userIds = Set(defaults.stringArray(forKey: Self.usersKey) ?? [])
        toiletLabels = defaults.dictionary(forKey: Self.toiletLabelsKey) as? [String: String] ?? [:]
        userLabels = defaults.dictionary(forKey: Self.userLabelsKey) as? [String: String] ?? [:]
    }

    func save(to defaults: UserDefaults) {
        defaults.set(Array(toiletIds), forKey: Self.toiletsKey)
        defaults.set(Array(userIds), forKey: Self.usersKey)
        Self.store(labels: toiletLabels, kept: toiletIds, key: Self.toiletLabelsKey, in: defaults)
        Self.store(labels: userLabels, kept: userIds, key: Self.userLabelsKey, in: defaults)
    }

    private static func store(labels: [String: String], kept: Set<String>, key: String, in defaults: UserDefaults) {
        let pruned = labels.filter { kept.contains($0.key) }
        if pruned.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(pruned, forKey: key)
        }
    }

    // MARK: Changes

    mutating func hidePin(_ id: String, label: String? = nil) {
        guard !id.isEmpty else { return }
        toiletIds.insert(id)
        toiletLabels[id] = Self.cleaned(label)
    }

    mutating func unhidePin(_ id: String) {
        toiletIds.remove(id)
        toiletLabels[id] = nil
    }

    mutating func unhideAllPins() {
        toiletIds = []
        toiletLabels = [:]
    }

    /// False, and nothing changes, for a system account or an empty id.
    @discardableResult
    mutating func blockUser(_ id: String, label: String? = nil) -> Bool {
        guard canBlockAccount(id) else { return false }
        userIds.insert(id)
        userLabels[id] = Self.cleaned(label)
        return true
    }

    mutating func unblockUser(_ id: String) {
        userIds.remove(id)
        userLabels[id] = nil
    }

    mutating func unblockAllUsers() {
        userIds = []
        userLabels = [:]
    }

    // MARK: Lists for Settings

    var hiddenPins: [BlocklistEntry] { Self.entries(ids: toiletIds, labels: toiletLabels) }
    var blockedUsers: [BlocklistEntry] { Self.entries(ids: userIds, labels: userLabels) }

    /// Named entries first, alphabetically; the rest after them in a stable order.
    private static func entries(ids: Set<String>, labels: [String: String]) -> [BlocklistEntry] {
        ids.map { BlocklistEntry(id: $0, label: labels[$0]) }.sorted { lhs, rhs in
            switch (lhs.label, rhs.label) {
            case let (l?, r?):
                let order = l.localizedStandardCompare(r)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.id < rhs.id
            }
        }
    }

    private static func cleaned(_ label: String?) -> String? {
        guard let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxLabelLength))
    }

    // MARK: Migration

    /// Takes the importers' account ids (and empty ids) out of the persisted blocked users,
    /// once. Earlier builds offered "Block this user" on every imported toilet, and blocking
    /// `system` hides every imported place: the map of those people is nearly empty. Runs when
    /// the store is created, before the first map request, so that request is already filtered
    /// by the cleaned list. The flag keeps it from running again, so it never takes away a block
    /// made later.
    static func purgeSystemUsers(in defaults: UserDefaults) {
        guard !defaults.bool(forKey: systemPurgeKey) else { return }
        defer { defaults.set(true, forKey: systemPurgeKey) }
        guard let blocked = defaults.stringArray(forKey: usersKey) else { return }
        let kept = blocked.filter(canBlockAccount)
        guard kept.count != blocked.count else { return }
        defaults.set(kept, forKey: usersKey)
        if var labels = defaults.dictionary(forKey: userLabelsKey) as? [String: String] {
            labels = labels.filter { kept.contains($0.key) }
            if labels.isEmpty {
                defaults.removeObject(forKey: userLabelsKey)
            } else {
                defaults.set(labels, forKey: userLabelsKey)
            }
        }
    }
}
