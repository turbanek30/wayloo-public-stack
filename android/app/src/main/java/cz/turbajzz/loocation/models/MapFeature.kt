package cz.turbajzz.loocation.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

// MARK: - Bounded map payload (GET /rest/v1/map/features)

@Serializable
data class MapBoundsDTO(
    val minLat: Double,
    val maxLat: Double,
    val minLng: Double,
    val maxLng: Double
)

@Serializable
data class MapFeatureDTO(
    val kind: String,
    val id: String,
    val lat: Double,
    val lng: Double,
    val count: Int = 1,
    val toilet: ToiletDTO? = null
) {
    fun toDomain(): MapFeature? = when (kind) {
        "pin" -> toilet?.let { MapFeature.Pin(it) }
        "cluster" -> MapFeature.Cluster(id = id, lat = lat, lng = lng, count = maxOf(2, count))
        else -> null
    }
}

@Serializable
data class MapFeaturesResponseDTO(
    val features: List<MapFeatureDTO> = emptyList(),
    @SerialName("feature_count") val featureCount: Int = 0,
    @SerialName("source_count") val sourceCount: Int = 0,
    @SerialName("max_features") val maxFeatures: Int = 0,
    // Rectangle the server actually queried after snapping to its grid. Recording this
    // (rather than the bbox we asked for) as the loaded area means small pans resolve to
    // the same request URL and hit the edge cache. Absent on older Workers.
    @SerialName("snapped_bounds") val snappedBounds: MapBoundsDTO? = null
)

@Serializable
data class NearestToiletResponseDTO(val toilet: ToiletDTO)

/** What the map draws: single toilets, or server-side clusters of several. */
sealed class MapFeature {
    abstract val id: String
    abstract val lat: Double
    abstract val lng: Double

    data class Pin(val toilet: ToiletDTO) : MapFeature() {
        override val id: String get() = "pin:${toilet.id}"
        override val lat: Double get() = toilet.lat
        override val lng: Double get() = toilet.lng
    }

    data class Cluster(
        override val id: String,
        override val lat: Double,
        override val lng: Double,
        val count: Int
    ) : MapFeature()
}

/**
 * The active filters in the form the Worker expects (`parseMapFilters` in
 * backend/src/services/map-features.ts). Shared by /map/features, /map/nearest and
 * /search, so "free" or "open now" mean the same thing on the map and in search.
 */
data class MapFilterRequest(
    val freeOnly: Boolean = false,
    val openNowOnly: Boolean = false,
    val minRating: Int = 1,
    val types: Set<ToiletType> = ToiletType.entries.toSet(),
    // Empty = no venue filter.
    val venueTypes: Set<VenueType> = emptySet(),
    val toiletStyle: ToiletStyle? = null,
    val wheelchairOnly: Boolean = false,
    val eurokeyOnly: Boolean = false,
    val babyChangingOnly: Boolean = false,
    val bidetOnly: Boolean = false,
    val sinkOnly: Boolean = false,
    val changingPlacesOnly: Boolean = false,
    val ostomyFriendlyOnly: Boolean = false,
    val sympatheticOnly: Boolean = false
) {
    fun toQueryMap(now: LocalDateTime = LocalDateTime.now()): Map<String, String> {
        val params = linkedMapOf<String, String>()
        // The Worker only reads the clock for "open now". Sending it unconditionally
        // would give every map request a URL that changes each minute and defeat the
        // edge cache.
        if (openNowOnly) {
            params["localTime"] = now.format(LOCAL_TIME_FORMAT)
            val weekend = now.dayOfWeek == DayOfWeek.SATURDAY || now.dayOfWeek == DayOfWeek.SUNDAY
            params["weekend"] = if (weekend) "1" else "0"
        }
        listOf(
            "freeOnly" to freeOnly,
            "openNowOnly" to openNowOnly,
            "wheelchairOnly" to wheelchairOnly,
            "eurokeyOnly" to eurokeyOnly,
            "babyChangingOnly" to babyChangingOnly,
            "bidetOnly" to bidetOnly,
            "sinkOnly" to sinkOnly,
            "changingPlacesOnly" to changingPlacesOnly,
            "ostomyFriendlyOnly" to ostomyFriendlyOnly,
            "sympatheticOnly" to sympatheticOnly
        ).forEach { (name, enabled) -> if (enabled) params[name] = "1" }

        if (minRating > 1) params["minRating"] = minRating.toString()
        if (types.size < ToiletType.entries.size) {
            params["types"] = types.map { it.id }.sorted().joinToString(",")
        }
        toiletStyle?.let { params["toiletStyle"] = it.id }
        if (venueTypes.isNotEmpty()) {
            params["venueTypes"] = venueTypes.map { it.id }.sorted().joinToString(",")
        }
        return params
    }

    /**
     * Client-side mirror of the Worker's SQL filters (`appendMapFilters`). Keep the two
     * in step — in particular `minRating` compares the submitter's `rating`, not the
     * review average, because that is the only rating the map payload carries. "Open
     * now" hides only toilets whose schedule says closed right now; unknown hours stay
     * visible (see [passesOpenNowFilter]).
     */
    fun matches(toilet: ToiletDTO, now: Instant = Instant.now()): Boolean {
        if (freeOnly && !toilet.isFree()) return false
        if (openNowOnly && !toilet.passesOpenNowFilter(now)) return false
        if (minRating > 1 && (toilet.rating ?: 0) < minRating) return false
        if (!types.contains(toilet.type)) return false
        if (toiletStyle != null && toilet.toiletStyle?.matchesFilter(toiletStyle) != true) return false
        if (venueTypes.isNotEmpty() && toilet.venueType !in venueTypes) return false
        if (wheelchairOnly && !toilet.wheelchair) return false
        if (eurokeyOnly && !toilet.eurokey) return false
        if (babyChangingOnly && !toilet.babyChanging) return false
        if (bidetOnly && !toilet.hasBidet) return false
        if (sinkOnly && !toilet.hasSink) return false
        if (changingPlacesOnly && !toilet.changingPlaces) return false
        if (ostomyFriendlyOnly && !toilet.ostomyFriendly) return false
        if (sympatheticOnly && !toilet.sympathetic) return false
        return true
    }

    private companion object {
        // java.time always formats ASCII digits, so "open now" also works on devices set
        // to 12-hour time or a locale with other numerals.
        val LOCAL_TIME_FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")
    }
}

/** Same rule as the Worker's `freeOnly` SQL filter. */
fun ToiletDTO.isFree(): Boolean {
    priceValue?.let { return it <= 0 }
    val p = price?.trim()?.lowercase() ?: return true
    return p.isEmpty() || p in setOf("free", "0", "0.0", "0 czk", "zdarma") || p.contains("zdarma")
}
