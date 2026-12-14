package cz.turbajzz.loocation.utils

import java.util.Locale

/** Privacy Policy and Terms on urinomapa.com; Czech devices get the Czech versions. */
object LegalLinks {
    private const val BASE_URL = "https://urinomapa.com"

    val privacyPolicy: String get() = localized("privacy")
    val terms: String get() = localized("terms")
    /** Attribution for the restroom data (OpenStreetMap ODbL, city open data). */
    val dataSources: String get() = if (isCzech) "$BASE_URL/cs/terms#zdroje-dat" else "$BASE_URL/terms#data-sources"

    private val isCzech: Boolean get() = Locale.getDefault().language == "cs"

    private fun localized(page: String): String =
        if (isCzech) "$BASE_URL/cs/$page" else "$BASE_URL/$page"
}
