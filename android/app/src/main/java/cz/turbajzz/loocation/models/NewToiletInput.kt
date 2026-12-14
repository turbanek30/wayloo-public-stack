package cz.turbajzz.loocation.models

import java.util.Date
import kotlinx.serialization.Serializable
import cz.turbajzz.loocation.network.DateSerializer

@Serializable
data class NewToiletInput(
    var title: String = "",
    var type: ToiletType = ToiletType.PUBLIC,
    var rating: Int = 4,
    var note: String = "",
    var price: Double = 0.0,
    var selectedCurrency: String = "CZK",
    var latitude: Double? = null,
    var longitude: Double? = null,
    var hasOpeningHours: Boolean = false,
    @Serializable(with = DateSerializer::class) var openFrom: Date = Date(),
    @Serializable(with = DateSerializer::class) var openTo: Date = Date(),
    var hasDifferentWeekendHours: Boolean = false,
    @Serializable(with = DateSerializer::class) var openFromWeekend: Date = Date(),
    @Serializable(with = DateSerializer::class) var openToWeekend: Date = Date(),
    var toiletStyle: ToiletStyle = ToiletStyle.SEATED,
    var hasBidet: Boolean = false,
    var hasSink: Boolean = false,
    var wheelchair: Boolean = false,
    var eurokey: Boolean = false,
    var babyChanging: Boolean = false,
    var changingPlaces: Boolean = false,
    var ostomyFriendly: Boolean = false,
    var sympathetic: Boolean = false
)
