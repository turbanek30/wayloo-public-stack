package cz.turbajzz.loocation.models

import org.maplibre.android.geometry.LatLng

data class NavigationRoute(
    val coordinates: List<LatLng>,
    val totalDistance: Double,    // meters
    val totalDuration: Double,   // seconds
    val steps: List<NavigationStep>
)

data class NavigationStep(
    val instruction: String,
    val distance: Double,        // meters
    val duration: Double,        // seconds
    val coordinate: LatLng,
    val maneuverType: String,
    val maneuverModifier: String?
)

enum class NavigationProfile(val osrmProfile: String, val averageSpeed: Double) {
    WALKING("foot", 1.4),   // ~5 km/h
    DRIVING("car", 11.0)    // ~40 km/h
}

sealed class NavigationState {
    object Idle : NavigationState()
    object Loading : NavigationState()
    data class Navigating(val route: NavigationRoute) : NavigationState()
    object Arrived : NavigationState()
    data class Error(val message: String) : NavigationState()
}
