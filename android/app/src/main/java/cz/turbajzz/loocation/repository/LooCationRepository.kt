package cz.turbajzz.loocation.repository

import cz.turbajzz.loocation.models.*
import cz.turbajzz.loocation.network.LooCationApi
import cz.turbajzz.loocation.network.RetrofitClient
import cz.turbajzz.loocation.network.requireSuccess
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.util.*

/** One /map/features response, with blocked toilets and users already removed. */
data class MapFeaturesResult(
    val features: List<MapFeature>,
    val snappedBounds: MapBoundsDTO?
)

class LooCationRepository(private val api: LooCationApi = RetrofitClient.api) {

    // Toilets this user added (or edited) in this app session, with the time it
    // happened. The map payload is cached at the edge for minutes (hours when zoomed
    // out), so a fresh submission is missing from it until the cache expires; the map
    // overlays these meanwhile. Shared because Add and Map have separate ViewModels.
    private val recentOwnToilets = java.util.concurrent.ConcurrentHashMap<String, Pair<ToiletDTO, Long>>()

    // MARK: - Auth

    suspend fun signIn(email: String, password: String): AuthSession = withContext(Dispatchers.IO) {
        val session = api.signIn(LoginRequest(email, password))
        RetrofitClient.setAuthToken(session.accessToken)
        session
    }

    suspend fun signInWithGoogle(idToken: String, fullName: String?): AuthSession = withContext(Dispatchers.IO) {
        val payload = mutableMapOf("identityToken" to idToken)
        fullName?.let { payload["fullName"] = it }
        val session = api.signInWithGoogle(payload)
        RetrofitClient.setAuthToken(session.accessToken)
        session
    }

    suspend fun signUp(email: String, password: String, metadata: Map<String, String>): AuthSession? = withContext(Dispatchers.IO) {
        val payload = buildJsonObject {
            put("email", email)
            put("password", password)
            put("data", buildJsonObject {
                metadata.forEach { (k, v) -> put(k, v) }
            })
        }
        val session = api.signUp(payload)
        session?.let { RetrofitClient.setAuthToken(it.accessToken) }
        session
    }

    suspend fun signOut() = withContext(Dispatchers.IO) {
        api.signOut()
        RetrofitClient.setAuthToken(null)
    }

    suspend fun updateProfile(name: String): AuthUser = withContext(Dispatchers.IO) {
        val payload = buildJsonObject {
            put("data", buildJsonObject {
                put("name", name)
            })
        }
        api.updateProfile(payload)
    }

    suspend fun recoverPassword(email: String) = withContext(Dispatchers.IO) {
        api.recoverPassword(mapOf("email" to email))
    }

    // MARK: - Toilets

    /**
     * Pins and server-side clusters for [bounds]. The Worker snaps the box to its
     * cluster grid and caches the response, and never returns more than [maxFeatures]
     * objects however far the map is zoomed out.
     */
    suspend fun fetchMapFeatures(
        bounds: MapBoundsDTO,
        zoom: Double,
        filters: MapFilterRequest,
        maxFeatures: Int = MAP_MAX_FEATURES
    ): MapFeaturesResult = withContext(Dispatchers.IO) {
        val params = linkedMapOf(
            "minLat" to bounds.minLat.toString(),
            "maxLat" to bounds.maxLat.toString(),
            "minLng" to bounds.minLng.toString(),
            "maxLng" to bounds.maxLng.toString(),
            "zoom" to zoom.toString(),
            "maxFeatures" to maxFeatures.toString(),
            // Zone, weekly schedule and hours text per pin, for the open/closed state.
            // The Worker leaves them out unless asked (older builds never ask).
            "hours" to "1"
        )
        params.putAll(filters.toQueryMap())
        val response = api.fetchMapFeatures(params)
        val blocked = BlockedContent.load()
        MapFeaturesResult(
            features = response.features.mapNotNull { it.toDomain() }.filter { feature ->
                feature !is MapFeature.Pin || !blocked.hides(feature.toilet)
            },
            snappedBounds = response.snappedBounds
        )
    }

    /** Nearest toilet matching [filters], or null when there is none anywhere. */
    suspend fun fetchNearestToilet(
        lat: Double,
        lng: Double,
        filters: MapFilterRequest
    ): ToiletDTO? = withContext(Dispatchers.IO) {
        val params = linkedMapOf("lat" to lat.toString(), "lng" to lng.toString(), "hours" to "1")
        params.putAll(filters.toQueryMap())
        try {
            api.fetchNearestToilet(params).toilet.takeUnless { BlockedContent.load().hides(it) }
        } catch (e: retrofit2.HttpException) {
            if (e.code() == 404) null else throw e
        }
    }

    /** Full detail for one toilet (pin tap), since the map payload is slim. */
    suspend fun fetchToilet(id: String): ToiletDTO = withContext(Dispatchers.IO) {
        api.fetchToilet(id, hours = "1")
    }

    /**
     * Searches on the server; see LooCationApi.searchToilets. With a location the
     * results come nearest first, so an empty [query] lists the closest toilets.
     */
    suspend fun searchToilets(
        query: String,
        lat: Double? = null,
        lng: Double? = null,
        filters: MapFilterRequest = MapFilterRequest(),
        limit: Int = 50
    ): List<ToiletDTO> = withContext(Dispatchers.IO) {
        val params = linkedMapOf("limit" to limit.toString(), "hours" to "1")
        query.trim().takeIf { it.isNotEmpty() }?.let { params["q"] = it }
        if (lat != null && lng != null) {
            // Search only sorts by distance, so ~100 m precision is enough and keeps the
            // user's exact position out of the request.
            params["lat"] = roundedCoordinate(lat)
            params["lng"] = roundedCoordinate(lng)
        }
        params.putAll(filters.toQueryMap())
        val blocked = BlockedContent.load()
        api.searchToilets(params).filter { !blocked.hides(it) }
    }

    /** The user's own submissions from the last [OWN_PIN_OVERLAY_MS]; see [recentOwnToilets]. */
    fun recentOwnToilets(): List<ToiletDTO> {
        val cutoff = System.currentTimeMillis() - OWN_PIN_OVERLAY_MS
        recentOwnToilets.entries.removeIf { it.value.second < cutoff }
        return recentOwnToilets.values.map { it.first }
    }

    private fun rememberOwnToilet(toilet: ToiletDTO) {
        recentOwnToilets[toilet.id] = toilet to System.currentTimeMillis()
    }

    private fun updateRememberedOwnToilet(toilet: ToiletDTO) {
        recentOwnToilets.computeIfPresent(toilet.id) { _, (_, addedAt) -> toilet to addedAt }
    }

    /** Full toilets created by [userId] for the "My toilets" list. */
    suspend fun fetchOwnToilets(userId: String): List<ToiletDTO> = withContext(Dispatchers.IO) {
        val blockedToilets = cz.turbajzz.loocation.utils.PreferenceManager.getBlockedToiletIds()
        api.fetchOwnToilets("eq.$userId").filter { !blockedToilets.contains(it.id) }
    }

    suspend fun insertToilet(toilet: ToiletDTO): ToiletDTO = withContext(Dispatchers.IO) {
        val saved = api.insertToilet(listOf(toilet)).firstOrNull() ?: toilet
        rememberOwnToilet(saved)
        saved
    }

    suspend fun deleteToilet(id: String) = withContext(Dispatchers.IO) {
        api.deleteToilet("eq.$id").requireSuccess()
        recentOwnToilets.remove(id)
    }

    suspend fun updateAuthorDisplayName(userId: String, name: String?) = withContext(Dispatchers.IO) {
        val payload = buildJsonObject {
            put("created_by_name", name)
        }
        api.updateAuthorDisplayName("eq.$userId", payload)
    }

    suspend fun updateToilet(id: String, toilet: ToiletDTO) = withContext(Dispatchers.IO) {
        val payload = buildJsonObject {
            put("name", toilet.name)
            put("type", toilet.type.id)
            put("rating", toilet.rating)
            put("note", toilet.note)
            put("price", toilet.price ?: "Free")
            put("open_from", toilet.openFrom)
            put("open_to", toilet.openTo)
            put("toilet_style", toilet.toiletStyle?.id)
            put("has_bidet", if (toilet.hasBidet) 1 else 0)
            put("has_sink", if (toilet.hasSink) 1 else 0)
            put("wheelchair", if (toilet.wheelchair) 1 else 0)
            put("eurokey", if (toilet.eurokey) 1 else 0)
            put("baby_changing", if (toilet.babyChanging) 1 else 0)
            put("changing_places", if (toilet.changingPlaces) 1 else 0)
            put("ostomy_friendly", if (toilet.ostomyFriendly) 1 else 0)
            put("sympathetic", if (toilet.sympathetic) 1 else 0)
            put("open_from_weekend", toilet.openFromWeekend)
            put("open_to_weekend", toilet.openToWeekend)
        }
        updateRememberedOwnToilet(api.updateToilet(id, payload))
    }

    suspend fun updateToilet(id: String, changes: JsonObject): ToiletDTO = withContext(Dispatchers.IO) {
        val updated = api.updateToilet(id, changes)
        updateRememberedOwnToilet(updated)
        updated
    }

    // MARK: - Reviews

    suspend fun fetchReviews(toiletId: String): List<ReviewDTO> = withContext(Dispatchers.IO) {

        val reviews = api.fetchReviews("eq.$toiletId")
        val blockedUsers = cz.turbajzz.loocation.utils.PreferenceManager.getBlockedUserIds()
        reviews.filter { !blockedUsers.contains(it.userId) }
    }

    suspend fun submitReview(toiletId: String, rating: Int, comment: String?, userName: String?) = withContext(Dispatchers.IO) {
        val payload = buildJsonObject {
            put("id", UUID.randomUUID().toString())
            put("toilet_id", toiletId)
            put("rating", rating)
            put("comment", comment)
            put("user_name", userName)
        }
        api.submitReview(payload).requireSuccess()
    }

    // MARK: - Stats & Other

    suspend fun deleteAccount() = withContext(Dispatchers.IO) {
        api.deleteAccount().requireSuccess()
        RetrofitClient.setAuthToken(null)
    }

    suspend fun fetchStats(userId: String): UserStats = withContext(Dispatchers.IO) {
        api.fetchStats(userId)
    }

    suspend fun reportToilet(id: String, reason: String) = withContext(Dispatchers.IO) {
        api.report(mapOf("toilet_id" to id, "reason" to reason)).requireSuccess()
        cz.turbajzz.loocation.utils.PreferenceManager.blockToilet(id)
    }

    /** Reports a review. Unlike a pin report it never counts towards hiding the pin. */
    suspend fun reportReview(reviewId: String, reason: String) = withContext(Dispatchers.IO) {
        api.reportReview(reviewId, mapOf("reason" to reason.trim())).requireSuccess()
    }

    /** Tells the moderators about a user; sent when someone blocks that user. */
    suspend fun reportUser(userId: String, reason: String) = withContext(Dispatchers.IO) {
        api.report(mapOf("reported_user_id" to userId, "reason" to reason)).requireSuccess()
    }

    suspend fun verifyToilet(toiletId: String) = withContext(Dispatchers.IO) {
        api.verifyToilet(mapOf("toilet_id" to toiletId)).requireSuccess()
    }

    suspend fun fetchVerificationStatus(toiletId: String): VerificationStatusDTO = withContext(Dispatchers.IO) {
        api.fetchVerificationStatus(toiletId)
    }

    fun blockUser(userId: String) {
        cz.turbajzz.loocation.utils.PreferenceManager.blockUser(userId)
    }

    suspend fun proposeEdit(toiletId: String, changes: kotlinx.serialization.json.JsonObject) = withContext(Dispatchers.IO) {
        api.proposeEdit(toiletId, changes)
    }

    companion object {
        // MapKit and MapLibre both stay responsive below a few hundred visible
        // objects. The Worker turns the remaining points into clusters, so this hides
        // no locations. Same value as iOS.
        const val MAP_MAX_FEATURES = 320
        const val OWN_PIN_OVERLAY_MS = 15 * 60 * 1000L

        /** Three decimals ≈ 110 m. Locale.ROOT keeps the dot on Czech devices. */
        fun roundedCoordinate(value: Double): String = String.format(Locale.ROOT, "%.3f", value)
    }
}

/** Snapshot of the toilets and authors the user has hidden or blocked. */
private class BlockedContent(
    private val userIds: Set<String>,
    private val toiletIds: Set<String>
) {
    fun hides(toilet: ToiletDTO): Boolean =
        toiletIds.contains(toilet.id) || (toilet.createdBy != null && userIds.contains(toilet.createdBy))

    companion object {
        fun load() = BlockedContent(
            userIds = cz.turbajzz.loocation.utils.PreferenceManager.getBlockedUserIds(),
            toiletIds = cz.turbajzz.loocation.utils.PreferenceManager.getBlockedToiletIds()
        )
    }
}
