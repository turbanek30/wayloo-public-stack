package cz.turbajzz.loocation.models

data class MapFilter(
    var selectedTypes: Set<ToiletType> = emptySet(),
    var freeOnly: Boolean = false,
    var openNowOnly: Boolean = false,
    var minRating: Int = 0
) {
    val isActive: Boolean
        get() = selectedTypes.isNotEmpty() || freeOnly || openNowOnly || minRating > 0

    fun reset() {
        selectedTypes = emptySet()
        freeOnly = false
        openNowOnly = false
        minRating = 0
    }
}
