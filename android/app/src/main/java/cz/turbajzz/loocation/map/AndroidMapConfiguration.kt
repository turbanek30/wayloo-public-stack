package cz.turbajzz.loocation.map

import cz.turbajzz.loocation.BuildConfig
import cz.turbajzz.loocation.utils.ProVisibility

object AndroidMapConfiguration {
    private const val FREE_STYLE_URI = "https://tiles.openfreemap.org/styles/liberty"

    fun hasProStyleConfigured(): Boolean {
        return BuildConfig.MAPTILER_KEY.trim().isNotEmpty()
    }

    fun styleUri(isPro: Boolean, darkTheme: Boolean): String {
        if (!ProVisibility.ENABLED) return FREE_STYLE_URI
        if (!isPro) return FREE_STYLE_URI

        val mapTilerKey = BuildConfig.MAPTILER_KEY.trim()
        if (mapTilerKey.isEmpty()) return FREE_STYLE_URI

        val styleId = if (darkTheme) "streets-v2-dark" else "streets-v2"
        return "https://api.maptiler.com/maps/$styleId/style.json?key=$mapTilerKey"
    }

    /** Only the MapTiler style has a dark variant; the free style is light in both themes. */
    fun usesDarkStyle(isPro: Boolean, darkTheme: Boolean): Boolean =
        darkTheme && styleUri(isPro, darkTheme) != FREE_STYLE_URI
}
