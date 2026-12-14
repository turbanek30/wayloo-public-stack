package cz.turbajzz.loocation.viewmodel

import android.location.Location
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.telemetrydeck.sdk.TelemetryDeck
import cz.turbajzz.loocation.models.NavigationProfile
import cz.turbajzz.loocation.models.NavigationRoute
import cz.turbajzz.loocation.models.NavigationState
import cz.turbajzz.loocation.models.NavigationStep
import cz.turbajzz.loocation.utils.Analytics
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import java.util.Locale
import okhttp3.Request
import org.json.JSONObject
import org.maplibre.android.geometry.LatLng
import java.util.concurrent.TimeUnit

class NavigationViewModel : ViewModel() {

    private val profile = NavigationProfile.WALKING

    private val client = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .build()

    private val _state = MutableStateFlow<NavigationState>(NavigationState.Idle)
    val state: StateFlow<NavigationState> = _state

    private val _currentStepIndex = MutableStateFlow(0)
    val currentStepIndex: StateFlow<Int> = _currentStepIndex

    private val _distanceToNextStep = MutableStateFlow(0.0)
    val distanceToNextStep: StateFlow<Double> = _distanceToNextStep

    private val _distanceToDestination = MutableStateFlow(0.0)
    val distanceToDestination: StateFlow<Double> = _distanceToDestination

    private var destination: LatLng? = null
    private var lastRerouteTimeMs: Long = 0L
    private val rerouteCooldownMs: Long = 15_000L

    // Consolidated navigation UI state — single collection point for MapScreen
    data class NavigationUiState(
        val state: NavigationState = NavigationState.Idle,
        val routeCoordinates: List<LatLng> = emptyList(),
        val currentStep: NavigationStep? = null,
        val nextStep: NavigationStep? = null,
        val distanceToNextStep: Double = 0.0,
        val distanceToDestination: Double = 0.0,
        val currentStepIndex: Int = 0,
        val totalSteps: Int = 0,
        val remainingDuration: Double = 0.0
    )

    private val _navUiState = MutableStateFlow(NavigationUiState())
    val navUiState: StateFlow<NavigationUiState> = _navUiState

    private fun emitUiState() {
        val s = _state.value
        val route = (s as? NavigationState.Navigating)?.route
        val idx = _currentStepIndex.value
        _navUiState.value = NavigationUiState(
            state = s,
            routeCoordinates = route?.coordinates ?: emptyList(),
            currentStep = route?.steps?.getOrNull(idx),
            nextStep = route?.steps?.getOrNull(idx + 1),
            distanceToNextStep = _distanceToNextStep.value,
            distanceToDestination = _distanceToDestination.value,
            currentStepIndex = idx,
            totalSteps = route?.steps?.size ?: 0,
            remainingDuration = route?.steps?.drop(idx)?.sumOf { it.duration } ?: 0.0
        )
    }

    // --- Public API ---

    fun startNavigation(origin: LatLng, destination: LatLng) {
        this.destination = destination
        _state.value = NavigationState.Loading

        viewModelScope.launch {
            try {
                val route = fetchRoute(origin, destination)
                _currentStepIndex.value = 0
                _distanceToDestination.value = route.totalDistance
                _state.value = NavigationState.Navigating(route)
                emitUiState()
            } catch (e: Exception) {
                _state.value = NavigationState.Error(e.message ?: "Unknown error")
                emitUiState()
            }
        }
    }

    fun stopNavigation() {
        _state.value = NavigationState.Idle
        _currentStepIndex.value = 0
        _distanceToNextStep.value = 0.0
        _distanceToDestination.value = 0.0
        destination = null
        lastRerouteTimeMs = 0L
        emitUiState()
    }

    fun updateLocation(location: Location) {
        val currentState = _state.value
        if (currentState !is NavigationState.Navigating) return
        val route = currentState.route
        val dest = destination ?: return

        // Check arrival (within 20m)
        val distToDest = floatArrayOf(0f).also {
            Location.distanceBetween(location.latitude, location.longitude, dest.latitude, dest.longitude, it)
        }[0].toDouble()
        _distanceToDestination.value = distToDest

        if (distToDest < 20) {
            TelemetryDeck.signal(Analytics.NAVIGATION_COMPLETED)
            _state.value = NavigationState.Arrived
            emitUiState()
            return
        }

        // Advance step if within 15m of next step coordinate
        val idx = _currentStepIndex.value
        if (idx < route.steps.size - 1) {
            val nextStepCoord = route.steps[idx + 1].coordinate
            val distToNext = floatArrayOf(0f).also {
                Location.distanceBetween(
                    location.latitude, location.longitude,
                    nextStepCoord.latitude, nextStepCoord.longitude, it
                )
            }[0].toDouble()
            _distanceToNextStep.value = distToNext

            if (distToNext < 15) {
                _currentStepIndex.value = idx + 1
            }
        }

        // Off-route detection (>30m from any route point → reroute with cooldown)
        val minDist = minimumDistanceToRoute(location, route.coordinates)
        if (minDist > 30) {
            val now = System.currentTimeMillis()
            if (now - lastRerouteTimeMs >= rerouteCooldownMs) {
                lastRerouteTimeMs = now
                startNavigation(
                    origin = LatLng(location.latitude, location.longitude),
                    destination = dest
                )
                return // startNavigation already calls emitUiState
            }
        }
        emitUiState()
    }

    // --- OSRM API ---

    private suspend fun fetchRoute(origin: LatLng, destination: LatLng): NavigationRoute {
        val coords = "${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}"
        val routingBaseUrl = when (profile) {
            // This public OSRM instance is built with the foot profile. The final
            // "driving" segment is OSRM's API path name, not the routing mode.
            NavigationProfile.WALKING ->
                "https://routing.openstreetmap.de/routed-foot/route/v1/driving"
            NavigationProfile.DRIVING ->
                "https://router.project-osrm.org/route/v1/driving"
        }
        val url = "$routingBaseUrl/$coords?overview=full&geometries=geojson&steps=true"

        val responseBody = withContext(Dispatchers.IO) {
            // The public OSRM/FOSSGIS servers ask callers to identify their app.
            val request = Request.Builder()
                .url(url)
                .header("User-Agent", "WayLoo/${cz.turbajzz.loocation.BuildConfig.VERSION_NAME} (Android; support@urinomapa.com)")
                .build()
            client.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw Exception("Route request failed: ${response.code}")
                response.body?.string() ?: throw Exception("Empty response")
            }
        }

        return parseOSRMResponse(responseBody)
    }

    private fun parseOSRMResponse(body: String): NavigationRoute {
        val json = JSONObject(body)
        if (json.optString("code") != "Ok") throw Exception("No route found")

        val routes = json.getJSONArray("routes")
        if (routes.length() == 0) throw Exception("No route found")
        val firstRoute = routes.getJSONObject(0)

        val totalDistance = firstRoute.optDouble("distance", 0.0)
        val totalDuration = totalDistance / profile.averageSpeed

        // Parse geometry (GeoJSON coordinates: [[lng, lat], ...])
        val geometry = firstRoute.getJSONObject("geometry")
        val coordArray = geometry.getJSONArray("coordinates")
        val coordinates = mutableListOf<LatLng>()
        for (i in 0 until coordArray.length()) {
            val pair = coordArray.getJSONArray(i)
            coordinates.add(LatLng(pair.getDouble(1), pair.getDouble(0)))
        }

        // Parse steps from legs
        val steps = mutableListOf<NavigationStep>()
        val legs = firstRoute.getJSONArray("legs")
        for (l in 0 until legs.length()) {
            val legSteps = legs.getJSONObject(l).getJSONArray("steps")
            for (s in 0 until legSteps.length()) {
                val step = legSteps.getJSONObject(s)
                val dist = step.optDouble("distance", 0.0)
                val dur = dist / profile.averageSpeed

                val maneuver = step.optJSONObject("maneuver") ?: JSONObject()
                val loc = maneuver.optJSONArray("location")
                val coord = if (loc != null && loc.length() >= 2) {
                    LatLng(loc.getDouble(1), loc.getDouble(0))
                } else {
                    LatLng(0.0, 0.0)
                }
                val maneuverType = maneuver.optString("type", "")
                val maneuverModifier = maneuver.optString("modifier", "").ifEmpty { null }

                val instruction = buildInstruction(step, maneuverType, maneuverModifier)

                steps.add(
                    NavigationStep(
                        instruction = instruction,
                        distance = dist,
                        duration = dur,
                        coordinate = coord,
                        maneuverType = maneuverType,
                        maneuverModifier = maneuverModifier
                    )
                )
            }
        }

        return NavigationRoute(
            coordinates = coordinates,
            totalDistance = totalDistance,
            totalDuration = totalDuration,
            steps = steps
        )
    }

    // --- Instruction Builder ---

    private fun buildInstruction(step: JSONObject, type: String, modifier: String?): String {
        val name = step.optString("name", "")
        val dir = directionLabel(modifier)

        return when (type) {
            "depart" -> if (name.isEmpty()) "Start" else "Start — $name"
            "arrive" -> "You have arrived"
            "turn" -> {
                if (name.isEmpty()) "Turn $dir" else "Turn $dir → $name"
            }
            "continue", "new name" -> {
                if (name.isEmpty()) "Continue straight" else "Continue on $name"
            }
            "roundabout", "rotary" -> {
                if (name.isEmpty()) "Enter roundabout" else "Exit roundabout → $name"
            }
            "merge" -> {
                if (name.isEmpty()) "Merge $dir" else "Merge $dir onto $name"
            }
            "fork" -> {
                if (name.isEmpty()) "Take the $dir fork" else "Take the $dir fork onto $name"
            }
            else -> {
                if (name.isEmpty()) "Go $dir" else "Go $dir — $name"
            }
        }
    }

    private fun directionLabel(modifier: String?): String = when (modifier) {
        "left" -> "left"
        "right" -> "right"
        "slight left" -> "slight left"
        "slight right" -> "slight right"
        "sharp left" -> "sharp left"
        "sharp right" -> "sharp right"
        "straight" -> "straight"
        "uturn" -> "U-turn"
        else -> "straight"
    }

    override fun onCleared() {
        super.onCleared()
        client.dispatcher.executorService.shutdown()
        client.connectionPool.evictAll()
    }

    // --- Geometry Helpers ---

    private fun minimumDistanceToRoute(location: Location, coordinates: List<LatLng>): Float {
        if (coordinates.isEmpty()) return Float.MAX_VALUE
        val results = FloatArray(1)

        // Coarse pass: check every 5th point
        val step = 5
        var minDist = Float.MAX_VALUE
        var bestIndex = 0
        for (i in coordinates.indices step step) {
            Location.distanceBetween(
                location.latitude, location.longitude,
                coordinates[i].latitude, coordinates[i].longitude, results
            )
            if (results[0] < minDist) {
                minDist = results[0]
                bestIndex = i
            }
        }

        // Early exit if clearly on-route or clearly off-route
        if (minDist < 15f) return minDist
        if (minDist > 60f) return minDist

        // Fine pass: check neighbors around best index
        val fineStart = (bestIndex - step).coerceAtLeast(0)
        val fineEnd = (bestIndex + step).coerceAtMost(coordinates.lastIndex)
        for (i in fineStart..fineEnd) {
            Location.distanceBetween(
                location.latitude, location.longitude,
                coordinates[i].latitude, coordinates[i].longitude, results
            )
            if (results[0] < minDist) minDist = results[0]
        }

        return minDist
    }

    companion object {
        fun formatDistance(meters: Double): String {
            return if (meters < 1000) {
                "${meters.toInt()} m"
            } else {
                String.format(Locale.US, "%.1f km", meters / 1000)
            }
        }

        fun formatDuration(seconds: Double): String {
            val mins = (seconds / 60).toInt()
            return if (mins < 60) {
                "$mins min"
            } else {
                val hours = mins / 60
                val remainMins = mins % 60
                "$hours h $remainMins min"
            }
        }
    }
}
