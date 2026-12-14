package cz.turbajzz.loocation.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Where a toilet is (`venue_type` in the API), independent of [ToiletType]; most
 * toilets have none. Kept out of `type` on purpose: [ToiletDTO.type] has no default,
 * so a `type` value an installed build does not know fails the whole response.
 * [ToiletDTO] reads this from a raw string, so an unknown venue just becomes null.
 */
@Serializable
enum class VenueType(val id: String) {
    @SerialName("library") LIBRARY("library"),
    @SerialName("park") PARK("park"),
    @SerialName("rest_area") REST_AREA("rest_area");

    companion object {
        fun fromId(value: String?): VenueType? = entries.find { it.id == value }
    }
}
