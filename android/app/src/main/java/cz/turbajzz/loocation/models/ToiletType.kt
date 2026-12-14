package cz.turbajzz.loocation.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class ToiletType(val id: String, val label: String, val emoji: String) {
    @SerialName("public") PUBLIC("public", "Public", "🚻"),
    @SerialName("cafe") CAFE("cafe", "Cafe", "☕"),
    @SerialName("mall") MALL("mall", "Shopping mall", "🏬"),
    @SerialName("restaurant") RESTAURANT("restaurant", "Restaurant", "🍽️"),
    @SerialName("parking") PARKING("parking", "Parking", "🅿️"),
    @SerialName("hotel") HOTEL("hotel", "Hotel", "🏨"),
    @SerialName("fastfood") FASTFOOD("fastfood", "Fast Food", "🍔"),
    @SerialName("other") OTHER("other", "Other", "❓");

    companion object {
        fun fromString(value: String): ToiletType = entries.find { it.id == value } ?: OTHER
    }
}
