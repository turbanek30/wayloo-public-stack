package cz.turbajzz.loocation.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class ToiletStyle(val id: String) {
    @SerialName("seated") SEATED("seated"),
    @SerialName("squat") SQUAT("squat"),
    @SerialName("both") BOTH("both");

    /**
     * Whether a toilet of this style passes the map's style [filter]. A [BOTH] toilet has a
     * seated AND a squat toilet, so it matches the [SEATED] and the [SQUAT] filter; the
     * [BOTH] filter keeps strict equality (only places that really have both). Mirror of
     * `appendMapFilters` in backend/src/services/map-features.ts — keep the two in step.
     */
    fun matchesFilter(filter: ToiletStyle): Boolean = this == filter || this == BOTH

    companion object {
        fun fromString(value: String?): ToiletStyle? = entries.find { it.id == value }
    }
}
