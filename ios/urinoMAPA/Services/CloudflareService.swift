import CoreLocation
import Foundation

struct ApiConfig {
    enum ConfigError: LocalizedError {
        case missingSource
        case invalidURL
        case invalidContents
        var errorDescription: String? {
            switch self {
            case .missingSource:
                return
                    "ApiConfig.plist not found. Copy ApiConfig.plist.example and fill in your worker URL."
            case .invalidURL: return "API URL is invalid."
            case .invalidContents: return "ApiConfig.plist is missing required keys."
            }
        }
    }

    static let shared: ApiConfig = {
        do {
            return try ApiConfig.load()
        } catch {
            #if DEBUG
            fatalError("ApiConfig load failed: \(error.localizedDescription). Copy ApiConfig.plist.example and fill in your worker URL.")
            #else
            return ApiConfig(projectURL: productionURL)
            #endif
        }
    }()

    /// The Worker every shipped build talks to. `ApiConfig.plist` names the same one; a Release
    /// build reads the plist and falls back to this.
    nonisolated static let productionURL = URL(string: "https://urinomapa-backend.t-urbajzz.workers.dev")!

    let projectURL: URL

    private init(projectURL: URL) {
        self.projectURL = projectURL
    }

    private static func load() throws -> ApiConfig {
        let process = ProcessInfo.processInfo.environment
        if let urlString = process["API_URL"], let url = URL(string: urlString) {
            return ApiConfig(projectURL: url)
        }
        #if DEBUG
        // The Developer switch in Settings, or `-useStaging`. Production stays the plist's.
        if let url = BackendEnvironment.current.overridingURL {
            return ApiConfig(projectURL: url)
        }
        #endif
        guard let plistURL = Bundle.main.url(forResource: "ApiConfig", withExtension: "plist")
        else {
            throw ConfigError.missingSource
        }
        let data = try Data(contentsOf: plistURL)
        let raw = try PropertyListDecoder().decode(RawConfig.self, from: data)
        guard let url = URL(string: raw.projectURLString) else {
            throw ConfigError.invalidURL
        }
        return ApiConfig(projectURL: url)
    }

    private struct RawConfig: Decodable {
        let projectURLString: String
    }
}

enum ApiError: LocalizedError {
    case missingConfiguration
    case invalidResponse
    /// What the Worker answered with: its English sentence (`error`) and, from a Worker that sends
    /// one, the stable `code` beside it. The sentence is for logs and is never shown to anyone;
    /// the app words the failure itself from `serverCode` (design review V38).
    case message(String, code: String? = nil)

    /// What went wrong, as far as this build knows the Worker's code. A code it has never heard of
    /// (a newer Worker) is nil, and so is an answer with none that is not one of the sentences the
    /// app has always recognised (`ServerErrorCode.init(legacySentence:)`).
    var serverCode: ServerErrorCode? {
        guard case .message(let sentence, let code) = self else { return nil }
        guard let code else { return ServerErrorCode(legacySentence: sentence) }
        return ServerErrorCode(rawValue: code)
    }

    var errorDescription: String? {
        switch self {
        case .missingConfiguration: return "API configuration is missing."
        case .invalidResponse: return "The API returned an unexpected response."
        case .message(let sentence, _): return sentence
        }
    }
}

private struct NearestToiletResponseDTO: Decodable {
    let toilet: ToiletDTO
}

/// Why a places tile request produced no tile (`CloudflareService.fetchPlacesTile`).
enum PlacesTileError: Error, Equatable {
    /// 404 / 405: a Worker without `/rest/v1/places` (older than the layers).
    case unsupported
    /// 429, with the `Retry-After` the Worker sent (seconds), if any.
    case rateLimited(retryAfter: TimeInterval?)
    /// 503: the places routes are temporarily unavailable (e.g. the database lacks the
    /// category column); `Retry-After` if the Worker sent one.
    case unavailable(retryAfter: TimeInterval?)
    /// Any other non-2xx answer.
    case failed(status: Int)
    /// A 2xx that is not a tile.
    case malformed
}

/// One decoded places tile.
struct PlacesTileResponse {
    /// Only the features this build could read (unknown kinds and categories are dropped).
    let features: [MapFeature]
    /// The device `max-age` of the response (`Cache-Control`), nil when it carries none.
    let maxAge: TimeInterval?
    /// Features that were present but unreadable.
    let skipped: Int
}

final class CloudflareService {  // Renamed from SupabaseService
    private let config: ApiConfig
    private let session: URLSession
    /// Carries the public, anonymous tile requests. The app's session, except in a DEBUG
    /// build started with `-placesFixture` (`PlacesDebugFixture`).
    private let placesSession: URLSession
    private let jsonDecoder: JSONDecoder
    private let jsonEncoder: JSONEncoder

    private var currentSession: AppSession?

    private var restBaseURL: URL {
        config.projectURL.appending(path: "rest/v1")
    }

    init(config: ApiConfig = .shared, session: URLSession = .shared, placesSession: URLSession? = nil) {
        self.config = config
        self.session = session
        self.placesSession = placesSession ?? Self.defaultPlacesSession(for: session)
        self.jsonDecoder = Self.makeJSONDecoder()
        self.jsonEncoder = JSONEncoder()
        self.jsonEncoder.dateEncodingStrategy = .iso8601
    }

    private static func defaultPlacesSession(for session: URLSession) -> URLSession {
        #if DEBUG
        if PlacesDebugFixture.isEnabled { return PlacesDebugFixture.session }
        #endif
        return session
    }

    nonisolated static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateStr = try container.decode(String.self)
            if let date = formatter.date(from: dateStr) { return date }
            let isoFormatter = ISO8601DateFormatter()
            if let date = isoFormatter.date(from: dateStr) { return date }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Invalid date format")
        }
        return decoder
    }

    /// Decodes on the concurrent pool. This target defaults to MainActor, so a plain
    /// `decode` ran on the main thread — fine for a 320-feature map payload, not for the
    /// legacy bbox list, which can be thousands of rows. `@concurrent` is required: with
    /// approachable concurrency a bare `nonisolated async` function still runs on the
    /// caller's actor.
    @concurrent nonisolated static func decodeOffMain<T: Decodable & Sendable>(
        _ type: T.Type,
        from data: Data
    ) async throws -> T {
        try makeJSONDecoder().decode(type, from: data)
    }

    func updateSession(_ newSession: AppSession?) {
        currentSession = newSession
    }

    // MARK: - Auth

    func signIn(email: String, password: String) async throws -> AppSession {
        let url = config.projectURL.appending(path: "auth/v1/token")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try jsonEncoder.encode(["email": email, "password": password])
        applyCommonHeaders(to: &request, needsAuth: false, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Unknown auth error")
        }
        let authSession = try jsonDecoder.decode(AppSession.self, from: data)
        currentSession = authSession
        return authSession

    }

    func signInWithApple(identityToken: String, fullName: String?) async throws -> AppSession {
        let url = config.projectURL.appending(path: "auth/apple")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        var payload: [String: Any] = ["identityToken": identityToken]
        if let fn = fullName { payload["fullName"] = fn }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: false, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Apple auth failed")
        }
        let authSession = try jsonDecoder.decode(AppSession.self, from: data)
        currentSession = authSession
        return authSession
    }

    func signInWithGoogle(identityToken: String, fullName: String?) async throws -> AppSession {
        let url = config.projectURL.appending(path: "auth/google")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        var payload: [String: Any] = ["identityToken": identityToken]
        if let fn = fullName { payload["fullName"] = fn }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: false, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Google auth failed")
        }
        let authSession = try jsonDecoder.decode(AppSession.self, from: data)
        currentSession = authSession
        return authSession
    }

    @discardableResult
    func signUp(email: String, password: String, metadata: [String: String] = [:]) async throws
        -> AppSession?
    {
        let url = config.projectURL.appending(path: "auth/signup")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let payload: [String: Any] = ["email": email, "password": password, "data": metadata]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: false, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Unknown signup error")
        }
        let authSession = try jsonDecoder.decode(AppSession.self, from: data)
        currentSession = authSession
        return authSession
    }

    func signOut() async throws {
        guard currentSession != nil else { return }
        let url = config.projectURL.appending(path: "auth/v1/logout")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw parseError(from: data, defaultMsg: "Sign out failed (\(http.statusCode))")
        }
        self.currentSession = nil
    }

    func deleteAccount() async throws {
        guard currentSession != nil else { throw ApiError.missingConfiguration }
        let url = restBaseURL.appending(path: "rpc/delete_current_user")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = "{}".data(using: .utf8)
        applyCommonHeaders(to: &request, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to delete account")
        }
        currentSession = nil
    }

    func updateProfile(name: String) async throws -> AppUser {
        guard currentSession != nil else { throw ApiError.missingConfiguration }
        let url = config.projectURL.appending(path: "auth/v1/user")
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        let payload: [String: Any] = ["data": ["name": name]]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to update profile")
        }
        let updatedUser = try jsonDecoder.decode(AppUser.self, from: data)
        if let sesh = currentSession {
            currentSession = AppSession(
                accessToken: sesh.accessToken, refreshToken: sesh.refreshToken,
                tokenType: sesh.tokenType, expiresIn: sesh.expiresIn, user: updatedUser
            )
        }
        return updatedUser
    }

    // MARK: - Toilets

    /// Map markers — slim "pins" payload (id/coords/type + filterable fields).
    /// Heavy text (name, note) and review aggregates are omitted; fetch full
    /// detail on tap via `fetchToilet(id:)`. Decodes into the same `ToiletDTO`.
    func fetchToilets(bbox: [String: Double]? = nil) async throws -> [ToiletDTO] {
        var components = URLComponents(
            url: restBaseURL.appending(path: "toilets"), resolvingAgainstBaseURL: false)

        // `hours=1` adds the zone and weekly days, which the open-now check needs.
        // The server leaves them out otherwise.
        var items: [URLQueryItem] = [
            URLQueryItem(name: "fields", value: "pins"),
            URLQueryItem(name: "hours", value: "1"),
        ]
        if let bbox = bbox {
            items.append(contentsOf: [
                URLQueryItem(name: "minLat", value: String(bbox["minLat"] ?? 0)),
                URLQueryItem(name: "maxLat", value: String(bbox["maxLat"] ?? 0)),
                URLQueryItem(name: "minLng", value: String(bbox["minLng"] ?? 0)),
                URLQueryItem(name: "maxLng", value: String(bbox["maxLng"] ?? 0)),
            ])
        }
        components?.queryItems = items

        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch toilets")
        }
        // The legacy list can be thousands of rows, so decode it off the main actor.
        return try await Self.decodeOffMain([ToiletDTO].self, from: data)
    }

    /// Bounded viewport payload for current clients. Older deployed Workers do not
    /// have this additive route, so a 404/405 transparently falls back to the
    /// legacy bbox toilet list. The App Store client keeps using that old list.
    func fetchMapFeatures(
        bbox: [String: Double],
        zoom: Double,
        filters: MapFeatureFilterRequest
    ) async throws -> (features: [MapFeature], snappedBounds: MapBoundsDTO?, clockMinute: Int?) {
        var components = URLComponents(
            url: restBaseURL.appending(path: "map/features"),
            resolvingAgainstBaseURL: false
        )
        var items: [URLQueryItem] = [
            URLQueryItem(name: "minLat", value: String(bbox["minLat"] ?? -90)),
            URLQueryItem(name: "maxLat", value: String(bbox["maxLat"] ?? 90)),
            URLQueryItem(name: "minLng", value: String(bbox["minLng"] ?? -180)),
            URLQueryItem(name: "maxLng", value: String(bbox["maxLng"] ?? 180)),
            URLQueryItem(name: "zoom", value: String(zoom)),
            // MapKit annotations are noticeably more responsive below a few hundred
            // visible objects. The Worker turns the remaining points into server-side
            // clusters, so this does not hide locations; it just avoids handing the
            // renderer 900 views at once.
            URLQueryItem(name: "maxFeatures", value: "320"),
        ]
        items.append(contentsOf: mapFilterQueryItems(filters))
        components?.queryItems = items

        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        // No session token: these requests carry the viewport and the map filters,
        // including those My Needs switches on, and must not be tied to an account.
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ApiError.invalidResponse
        }

        if http.statusCode == 404 || http.statusCode == 405 {
            let pins = try await fetchToilets(bbox: bbox).map { MapFeature.pin($0.toDomain()) }
            return (pins, nil, nil)
        }
        guard (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch map features")
        }

        let payload = try jsonDecoder.decode(MapFeaturesResponseDTO.self, from: data)
        if filters.openNowOnly, !Self.isUsableOpenNowResponse(
            version: payload.openingHoursVersion, serverMinute: payload.openingClockMinute, now: Date())
        {
            throw ApiError.invalidResponse
        }
        return (payload.features.compactMap { $0.toDomain() }, payload.snappedBounds, payload.openingClockMinute)
    }

    /// An "open now" answer is for the Worker's minute, not the phone's. The two clocks differ by
    /// seconds, so around each minute boundary the minutes do too; asking for the same minute
    /// failed the map every minute on a phone running ahead, and always on one a minute off.
    /// One minute either way is accepted. Anything further is a stale cached answer.
    nonisolated static func isUsableOpenNowResponse(version: Int?, serverMinute: Int?, now: Date) -> Bool {
        guard version == 2, let serverMinute else { return false }
        return abs(serverMinute - Int(now.timeIntervalSince1970 / 60)) <= 1
    }

    func fetchNearestToilet(
        latitude: Double,
        longitude: Double,
        filters: MapFeatureFilterRequest
    ) async throws -> Toilet {
        var components = URLComponents(
            url: restBaseURL.appending(path: "map/nearest"),
            resolvingAgainstBaseURL: false
        )
        var items = [
            URLQueryItem(name: "lat", value: String(latitude)),
            URLQueryItem(name: "lng", value: String(longitude)),
        ]
        items.append(contentsOf: mapFilterQueryItems(filters))
        components?.queryItems = items

        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        // Exact position plus the map filters: never tie this request to an account.
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else {
            throw parseError(from: data, defaultMsg: "Failed to find nearest toilet")
        }
        let toilet = try jsonDecoder.decode(NearestToiletResponseDTO.self, from: data).toilet.toDomain()
        // Re-checked at this instant: a toilet that closed since the server answered
        // is dropped; unknown hours pass, as on the server.
        if filters.openNowOnly && !toilet.passesOpenNowFilter { throw ApiError.invalidResponse }
        return toilet
    }

    // MARK: - Places (map layers)

    /// One tile of the water or baby-changing layer: `GET /rest/v1/places/tile/{z}/{x}/{y}`.
    ///
    /// Sent WITHOUT `Authorization`: the answer is public and identical for everyone, which
    /// is what lets the edge and the device cache it. Never falls back to the toilet list
    /// (unlike `fetchMapFeatures`): a Worker without the route throws `.unsupported`.
    func fetchPlacesTile(category: PlaceCategory, z: Int, x: Int, y: Int) async throws -> PlacesTileResponse {
        var components = URLComponents(
            url: restBaseURL.appending(path: "places/tile/\(z)/\(x)/\(y)"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "cat", value: category.rawValue)]
        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await placesSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ApiError.invalidResponse }

        switch http.statusCode {
        case 200...299: break
        case 404, 405: throw PlacesTileError.unsupported
        case 429: throw PlacesTileError.rateLimited(retryAfter: Self.retryAfter(of: http))
        case 503: throw PlacesTileError.unavailable(retryAfter: Self.retryAfter(of: http))
        default: throw PlacesTileError.failed(status: http.statusCode)
        }
        let tile: PlaceTileDTO
        do {
            tile = try jsonDecoder.decode(PlaceTileDTO.self, from: data)
        } catch {
            throw PlacesTileError.malformed
        }
        return PlacesTileResponse(features: tile.features, maxAge: Self.maxAge(of: http), skipped: tile.skipped)
    }

    /// `Retry-After` as seconds: a number, or an HTTP date. Capped at an hour.
    static func retryAfter(of response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespaces), !raw.isEmpty
        else { return nil }
        if let seconds = TimeInterval(raw) {
            return seconds.isFinite ? min(3600, max(0, seconds)) : nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: raw) else { return nil }
        return min(3600, max(0, date.timeIntervalSince(now)))
    }

    /// The device `max-age` from `Cache-Control` (the edge's `s-maxage` is not it).
    static func maxAge(of response: HTTPURLResponse) -> TimeInterval? {
        guard let header = response.value(forHTTPHeaderField: "Cache-Control") else { return nil }
        for directive in header.split(separator: ",") {
            let trimmed = directive.trimmingCharacters(in: .whitespaces).lowercased()
            if trimmed.hasPrefix("max-age="), let seconds = TimeInterval(trimmed.dropFirst("max-age=".count)) {
                return max(0, seconds)
            }
        }
        return nil
    }

    private func mapFilterQueryItems(_ filters: MapFeatureFilterRequest) -> [URLQueryItem] {
        // Opt-in for the zone, weekly days and source text of each toilet (and the
        // map's opening_hours_version): the Worker leaves them out for shipped
        // builds. Used by /map/features, /map/nearest and /search.
        var items: [URLQueryItem] = [URLQueryItem(name: "hours", value: "1")]
        // Vary the HTTP cache by absolute minute only when "open now" is on.
        // Availability is evaluated by the server in each venue's timezone.
        if filters.openNowOnly {
            // Absolute minute only varies the HTTP cache key. The server uses
            // its own instant and each toilet's zone to decide availability.
            items.append(URLQueryItem(name: "clockMinute", value: String(filters.clockMinute)))
        }

        let flags: [(String, Bool)] = [
            ("freeOnly", filters.freeOnly),
            ("openNowOnly", filters.openNowOnly),
            ("wheelchairOnly", filters.wheelchairOnly),
            ("eurokeyOnly", filters.eurokeyOnly),
            ("babyChangingOnly", filters.babyChangingOnly),
            ("bidetOnly", filters.bidetOnly),
            ("sinkOnly", filters.sinkOnly),
            ("changingPlacesOnly", filters.changingPlacesOnly),
            ("ostomyFriendlyOnly", filters.ostomyFriendlyOnly),
            ("sympatheticOnly", filters.sympatheticOnly),
        ]
        for (name, enabled) in flags where enabled {
            items.append(URLQueryItem(name: name, value: "1"))
        }

        if filters.minRating > 1 {
            items.append(URLQueryItem(name: "minRating", value: String(filters.minRating)))
        }
        if filters.types.count < ToiletType.allCases.count {
            let types = filters.types.map(\.rawValue).sorted().joined(separator: ",")
            items.append(URLQueryItem(name: "types", value: types))
        }
        if let toiletStyle = filters.toiletStyle {
            items.append(URLQueryItem(name: "toiletStyle", value: toiletStyle.rawValue))
        }
        if !filters.venueTypes.isEmpty {
            let venues = filters.venueTypes.map(\.rawValue).sorted().joined(separator: ",")
            items.append(URLQueryItem(name: "venueTypes", value: venues))
        }
        return items
    }

    /// Server-side search. Replaces filtering a locally held copy of the whole
    /// dataset — the client only ever keeps the current viewport now.
    /// Backend route: GET /rest/v1/search
    func searchToilets(
        query: String,
        near location: CLLocationCoordinate2D?,
        filters: MapFeatureFilterRequest,
        limit: Int = 50
    ) async throws -> [ToiletDTO] {
        var components = URLComponents(
            url: restBaseURL.appending(path: "search"), resolvingAgainstBaseURL: false)
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmed))
        }
        if let location {
            // Search only sorts by distance, so ~110 m (three decimals) is enough and
            // keeps the user's exact position out of the request.
            items.append(URLQueryItem(name: "lat", value: String(format: "%.3f", location.latitude)))
            items.append(URLQueryItem(name: "lng", value: String(format: "%.3f", location.longitude)))
        }
        items.append(contentsOf: mapFilterQueryItems(filters))
        components?.queryItems = items

        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to search toilets")
        }
        return try jsonDecoder.decode([ToiletDTO].self, from: data)
    }

    /// Full detail for a single toilet (used on pin tap, since the map payload is slim).
    func fetchToilet(id: String) async throws -> ToiletDTO {
        // `hours=1`: zone and weekly days for the opening status.
        let url = restBaseURL.appending(path: "toilets/\(id)").appending(queryItems: [URLQueryItem(name: "hours", value: "1")])
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch toilet")
        }
        return try jsonDecoder.decode(ToiletDTO.self, from: data)
    }

    /// Full toilets created by a given user (for the "My toilets" list), independent
    /// of the slim/viewport-driven map data.
    func fetchToilets(createdBy userId: String) async throws -> [ToiletDTO] {
        var components = URLComponents(
            url: restBaseURL.appending(path: "toilets"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "created_by", value: "eq.\(userId)"), URLQueryItem(name: "hours", value: "1")]
        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch toilets")
        }
        return try jsonDecoder.decode([ToiletDTO].self, from: data)
    }

    func insertToilet(_ dto: ToiletDTO) async throws -> ToiletDTO {
        let url = restBaseURL.appending(path: "toilets")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try jsonEncoder.encode([dto])
        applyCommonHeaders(to: &request, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to save toilet")
        }
        let payload = try jsonDecoder.decode([ToiletDTO].self, from: data)
        guard let first = payload.first else { throw ApiError.invalidResponse }
        return first
    }

    func deleteToilet(id: String) async throws {
        var components = URLComponents(
            url: restBaseURL.appending(path: "toilets"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "id", value: "eq.\(id)")]
        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        applyCommonHeaders(to: &request, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to delete toilet")
        }
    }

    func updateAuthorDisplayName(userId: String, name: String?) async throws {
        var components = URLComponents(
            url: restBaseURL.appending(path: "toilets"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "created_by", value: "eq.\(userId)"), URLQueryItem(name: "hours", value: "1")]
        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        let payload: [String: Any] = ["created_by_name": name ?? NSNull()]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, contentType: "application/json")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ApiError.invalidResponse
        }
    }

    // MARK: - Helpers

    private func applyCommonHeaders(
        to request: inout URLRequest, needsAuth: Bool = true, contentType: String?
    ) {
        if needsAuth, let token = currentSession?.accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
    }

    private func parseError(from data: Data, defaultMsg: String) -> ApiError {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            // Older Workers send no `code`. A body whose `error` is not a sentence (the validator's
            // own failure, an object) still carries one.
            let code = json["code"] as? String
            if let errorStr = json["error"] as? String {
                return .message(errorStr, code: code)
            }
            if code != nil { return .message(defaultMsg, code: code) }
        }
        let str = String(data: data, encoding: .utf8) ?? defaultMsg
        return .message(str.isEmpty ? defaultMsg : str)
    }
}

private struct ReportDTO: Codable {
    let id, toiletId, reason, reporterId: String
    let createdAt: Date
    enum CodingKeys: String, CodingKey {
        case id
        case toiletId = "toilet_id"
        case reason
        case reporterId = "reporter_id"
        case createdAt = "created_at"
    }
}

extension CloudflareService {
    func fetchReviews(toiletId: String) async throws -> [ReviewDTO] {
        var components = URLComponents(
            url: restBaseURL.appending(path: "reviews"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "toilet_id", value: "eq.\(toiletId)")]
        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch reviews")
        }
        return try jsonDecoder.decode([ReviewDTO].self, from: data)
    }

    /// What the Worker said about a new review: its id, and whether moderation held it back.
    struct ReviewReceipt {
        let id: String
        let pendingReview: Bool
    }

    func submitReview(toiletId: String, rating: Int, comment: String?, userName: String?)
        async throws -> ReviewReceipt
    {
        struct Resp: Decodable {
            let id: String?
            let pendingReview: Bool?
            enum CodingKeys: String, CodingKey {
                case id
                case pendingReview = "pending_review"
            }
        }

        let url = restBaseURL.appending(path: "reviews")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let id = UUID().uuidString
        let payload: [String: Any] = [
            "id": id,
            "toilet_id": toiletId,
            "rating": rating,
            "comment": comment ?? NSNull(),
            "user_name": userName ?? NSNull(),
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to submit review")
        }
        // `{ success, id, pending_review? }`, with an id the Worker made (a second review of the same
        // toilet keeps the first one's). An answer without one still means the review went in; the
        // id this request carried stands in until the card reloads.
        let receipt = try? jsonDecoder.decode(Resp.self, from: data)
        return ReviewReceipt(id: receipt?.id ?? id, pendingReview: receipt?.pendingReview == true)
    }

    /// Submits proposed metadata changes for admin approval.
    /// Only non-nil fields in `changes` are sent as the diff.
    @discardableResult
    func submitEditProposal(toiletId: String, changes: ToiletEditChanges) async throws -> String {
        struct Wrapper: Encodable { let changes: ToiletEditChanges }
        struct Resp: Decodable { let id: String; let status: String }

        let url = restBaseURL.appending(path: "toilets/\(toiletId)/propose-edits")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try jsonEncoder.encode(Wrapper(changes: changes))
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to submit edit proposal")
        }
        return try jsonDecoder.decode(Resp.self, from: data).id
    }

    func updateToilet(id: String, dto: ToiletDTO) async throws -> ToiletDTO {
        // `hours=1`: the saved toilet comes back with its zone and weekly days.
        let url = restBaseURL.appending(path: "toilets/\(id)").appending(queryItems: [URLQueryItem(name: "hours", value: "1")])
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        let payload: [String: Any] = [
            "name": dto.name ?? NSNull(),
            "type": dto.type.rawValue,
            "rating": dto.rating,
            "note": dto.note ?? "",
            "price": dto.price ?? "Free",
            "open_from": dto.openFrom ?? NSNull(),
            "open_to": dto.openTo ?? NSNull(),
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to update toilet")
        }
        return try jsonDecoder.decode(ToiletDTO.self, from: data)
    }

    func fetchStats(userId: String) async throws -> UserStats {
        let url = restBaseURL.appending(path: "users/\(userId)/stats")
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: true, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch user stats")
        }
        return try jsonDecoder.decode(UserStats.self, from: data)
    }

    func reportReview(id: String, reason: String) async throws {
        let url = restBaseURL.appending(path: "reviews/\(id)/report")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try jsonEncoder.encode(["reason": reason.trimmingCharacters(in: .whitespacesAndNewlines)])
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 204 else {
            throw parseError(from: data, defaultMsg: "Failed to report review")
        }
    }

    func reportToilet(id: String, reason: String) async throws {
        try await postReport(["toilet_id": id, "reason": reason], defaultMsg: "Failed to report toilet")
    }

    /// Lets the moderators know about a user; sent when someone blocks them.
    func reportUser(id: String, reason: String) async throws {
        try await postReport(["reported_user_id": id, "reason": reason], defaultMsg: "Failed to report user")
    }

    /// Backend route: POST /rest/v1/reports (toilet_id or reported_user_id + reason).
    private func postReport(_ payload: [String: Any], defaultMsg: String) async throws {
        let url = restBaseURL.appending(path: "reports")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: defaultMsg)
        }
    }

    func verifyToilet(toiletId: String) async throws {
        let url = restBaseURL.appending(path: "verifications")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let payload: [String: Any] = ["toilet_id": toiletId]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        applyCommonHeaders(to: &request, needsAuth: true, contentType: "application/json")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to verify toilet")
        }
    }

    func fetchVerificationStatus(toiletId: String) async throws -> VerificationStatusDTO {
        let url = restBaseURL.appending(path: "toilets/\(toiletId)/verifications/count")
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: true, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch verification status")
        }
        return try jsonDecoder.decode(VerificationStatusDTO.self, from: data)
    }

    /// Fetches the public list of Tip Jar supporters (Wall of Fame).
    /// Backend route: GET /rest/v1/supporters?limit=N
    func fetchSupporters(limit: Int?) async throws -> [SupporterEntryDTO] {
        var components = URLComponents(
            url: restBaseURL.appending(path: "supporters"), resolvingAgainstBaseURL: false)
        if let limit {
            components?.queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        }
        guard let url = components?.url else { throw ApiError.invalidResponse }
        var request = URLRequest(url: url)
        applyCommonHeaders(to: &request, needsAuth: false, contentType: nil)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw parseError(from: data, defaultMsg: "Failed to fetch supporters")
        }
        return try jsonDecoder.decode([SupporterEntryDTO].self, from: data)
    }
}
