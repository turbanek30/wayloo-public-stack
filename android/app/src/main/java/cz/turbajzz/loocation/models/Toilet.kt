package cz.turbajzz.loocation.models

import cz.turbajzz.loocation.network.DateSerializer
import kotlinx.serialization.Serializable
import java.util.Date

@Serializable
data class Toilet(
    val id: String,
    val name: String,
    val type: ToiletType,
    val rating: Int,
    val note: String,
    val legacyPrice: String? = null,
    val priceValue: Double? = null,
    val currencyCode: String? = null,
    val latitude: Double,
    val longitude: Double,
    @Serializable(with = DateSerializer::class) val createdAt: Date,
    val createdBy: String,
    val authorName: String? = null,
    val avgRating: Double,
    val reviewCount: Int,
    val openFrom: String? = null,
    val openTo: String? = null,
    val toiletStyle: ToiletStyle = ToiletStyle.SEATED,
    val hasBidet: Boolean = false,
    val hasSink: Boolean = false,
    val wheelchair: Boolean = false,
    val eurokey: Boolean = false,
    val babyChanging: Boolean = false,
    val changingPlaces: Boolean = false,
    val ostomyFriendly: Boolean = false,
    val sympathetic: Boolean = false,
    val openFromWeekend: String? = null,
    val openToWeekend: String? = null,
    val venueType: VenueType? = null,
    val openingHours: String? = null
)
