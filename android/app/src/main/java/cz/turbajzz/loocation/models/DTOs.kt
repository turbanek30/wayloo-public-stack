package cz.turbajzz.loocation.models

import cz.turbajzz.loocation.network.DateSerializer
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.nullable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import java.util.Date

/**
 * One row of a toilet's weekly schedule (`opening_week`). Every field is nullable so a
 * malformed row cannot fail the whole map or search response; `OpeningHoursSchedule`
 * treats a row it cannot validate as "hours unknown".
 */
@Serializable
data class OpeningHoursDayDTO(
    // ISO weekday: Monday = 1 ... Sunday = 7.
    val weekday: Int? = null,
    @SerialName("is_closed") val isClosed: Int? = null,
    @SerialName("open_from") val openFrom: String? = null,
    @SerialName("open_to") val openTo: String? = null,
    val timezone: String? = null,
    val scope: String? = null,
    val qualifier: String? = null
)

/**
 * Decodes `opening_week` row by row. A row of the wrong shape (a wrong-typed field, not
 * an object) becomes an empty row, and a value that is not an array becomes null; either
 * way the schedule reads as unknown instead of the whole response failing to decode.
 */
object OpeningWeekSerializer : KSerializer<List<OpeningHoursDayDTO>?> {
    private val delegate = ListSerializer(OpeningHoursDayDTO.serializer()).nullable
    override val descriptor: SerialDescriptor = delegate.descriptor

    override fun serialize(encoder: Encoder, value: List<OpeningHoursDayDTO>?) =
        delegate.serialize(encoder, value)

    override fun deserialize(decoder: Decoder): List<OpeningHoursDayDTO>? {
        if (decoder !is JsonDecoder) return delegate.deserialize(decoder)
        val rows = decoder.decodeJsonElement() as? JsonArray ?: return null
        return rows.map { row ->
            try {
                decoder.json.decodeFromJsonElement(OpeningHoursDayDTO.serializer(), row)
            } catch (_: IllegalArgumentException) {
                OpeningHoursDayDTO()
            }
        }
    }
}

@Serializable
data class ToiletDTO(
    val id: String,
    val name: String,
    val type: ToiletType,
    val rating: Int? = null,
    val note: String? = null,
    val price: String? = null,
    @SerialName("price_value") val priceValue: Double? = null,
    @SerialName("currency_code") val currencyCode: String? = null,
    val lat: Double,
    val lng: Double,
    @SerialName("created_at") @Serializable(with = DateSerializer::class) val createdAt: Date? = null,
    @SerialName("created_by") val createdBy: String? = null,
    @SerialName("created_by_name") val createdByName: String? = null,
    @SerialName("avg_rating") val avgRating: Double? = null,
    @SerialName("review_count") val reviewCount: Int? = null,
    @SerialName("open_from") val openFrom: String? = null,
    @SerialName("open_to") val openTo: String? = null,
    @SerialName("opening_hours") val openingHours: String? = null,
    @SerialName("toilet_style") val toiletStyle: ToiletStyle? = null,
    @SerialName("has_bidet") val hasBidetInt: Int? = null,
    @SerialName("has_sink") val hasSinkInt: Int? = null,
    @SerialName("wheelchair") val wheelchairInt: Int? = null,
    @SerialName("eurokey") val eurokeyInt: Int? = null,
    @SerialName("baby_changing") val babyChangingInt: Int? = null,
    @SerialName("changing_places") val changingPlacesInt: Int? = null,
    @SerialName("ostomy_friendly") val ostomyFriendlyInt: Int? = null,
    @SerialName("sympathetic") val sympatheticInt: Int? = null,
    @SerialName("open_from_weekend") val openFromWeekend: String? = null,
    @SerialName("open_to_weekend") val openToWeekend: String? = null,
    // Raw string: a venue this build does not know must not fail the response.
    // Null is the default, so it is left out of the POST body when unset.
    @SerialName("venue_type") val venueTypeId: String? = null,
    // IANA zone of the toilet and its weekly schedule. Both are additive and null on
    // older Workers; the open-now rule treats a missing zone or schedule as unknown.
    // Null defaults keep them out of POST bodies (encodeDefaults is off).
    @SerialName("timezone") val timezone: String? = null,
    @SerialName("opening_week") @Serializable(with = OpeningWeekSerializer::class)
    val openingWeek: List<OpeningHoursDayDTO>? = null
) {
    val venueType: VenueType? get() = VenueType.fromId(venueTypeId)
    val hasBidet: Boolean get() = hasBidetInt == 1
    val hasSink: Boolean get() = hasSinkInt == 1
    val wheelchair: Boolean get() = wheelchairInt == 1
    val eurokey: Boolean get() = eurokeyInt == 1
    val babyChanging: Boolean get() = babyChangingInt == 1
    val changingPlaces: Boolean get() = changingPlacesInt == 1
    val ostomyFriendly: Boolean get() = ostomyFriendlyInt == 1
    val sympathetic: Boolean get() = sympatheticInt == 1

    fun toDomain(): Toilet {
        return Toilet(
            id = id,
            name = name,
            type = type,
            rating = rating ?: 0,
            note = note ?: "",
            legacyPrice = price,
            priceValue = priceValue,
            currencyCode = currencyCode,
            latitude = lat,
            longitude = lng,
            createdAt = createdAt ?: Date(),
            createdBy = createdBy ?: "",
            authorName = createdByName,
            avgRating = avgRating ?: (rating?.toDouble() ?: 0.0),
            reviewCount = reviewCount ?: 1,
            openFrom = openFrom,
            openTo = openTo,
            openingHours = openingHours,
            toiletStyle = toiletStyle ?: ToiletStyle.SEATED,
            hasBidet = hasBidet,
            hasSink = hasSink,
            wheelchair = wheelchair,
            eurokey = eurokey,
            babyChanging = babyChanging,
            changingPlaces = changingPlaces,
            ostomyFriendly = ostomyFriendly,
            sympathetic = sympathetic,
            openFromWeekend = openFromWeekend,
            openToWeekend = openToWeekend,
            venueType = venueType
        )
    }

    val isHandicapped: Boolean
        get() = wheelchair || 
                note?.contains("wheelchair", ignoreCase = true) == true ||
                note?.contains("vozík", ignoreCase = true) == true ||
                note?.contains("handicap", ignoreCase = true) == true ||
                note?.contains("dostupn", ignoreCase = true) == true ||
                note?.contains("bezbariér", ignoreCase = true) == true ||
                note?.contains("[Handicapped-accessible]", ignoreCase = true) == true

    val displayNote: String?
        get() {
            val text = if (!openingHours.isNullOrBlank() && openFrom == null && openTo == null)
                note?.substringBefore("\nListed opening hours: ") else note
            return text?.replace("Wheelchair accessible.", "", ignoreCase = true)
                ?.replace("[Handicapped-accessible]", "", ignoreCase = true)
                ?.trim()
        }
}

@Serializable
data class ReviewDTO(
    val id: String,
    @SerialName("toilet_id") val toiletId: String,
    @SerialName("user_id") val userId: String,
    @SerialName("user_name") val userName: String?,
    val rating: Int,
    val comment: String?,
    @SerialName("created_at") @Serializable(with = DateSerializer::class) val createdAt: Date?
)

@Serializable
data class UserStats(
    @SerialName("toilets_added") val toiletsAdded: Int = 0,
    @SerialName("reviews_written") val reviewsWritten: Int = 0,
    @SerialName("verified_count") val verifiedCount: Int? = null
)

@Serializable
data class VerificationStatusDTO(
    val count: Int,
    @SerialName("verified_by_me") val verifiedByMe: Boolean
)
