package cz.turbajzz.loocation.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cz.turbajzz.loocation.models.MapBoundsDTO
import cz.turbajzz.loocation.models.MapFeature
import cz.turbajzz.loocation.models.MapFilterRequest
import cz.turbajzz.loocation.models.MyNeedsProfile
import cz.turbajzz.loocation.models.ToiletDTO
import cz.turbajzz.loocation.models.ToiletStyle
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.models.VenueType
import cz.turbajzz.loocation.repository.LooCationRepository
import cz.turbajzz.loocation.utils.PreferenceManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

data class MapUiState(
    // What the map draws: pins plus server-side clusters for the current viewport only.
    val mapFeatures: List<MapFeature> = emptyList(),
    val isLoading: Boolean = false,
    val selectedToilet: ToiletDTO? = null,
    val userLocation: LatLng? = null,
    val errorMessage: String? = null,
    val filterIsFreeOnly: Boolean = false,
    val filterOpenNowOnly: Boolean = false,
    val filterMinimumRating: Int = 1,
    val filterSelectedTypes: Set<ToiletType> = ToiletType.entries.toSet(),
    val filterToiletStyle: ToiletStyle? = null,
    // Empty = every place; otherwise only toilets at one of these venues.
    val filterVenueTypes: Set<VenueType> = emptySet(),
    val filterAccessibleOnly: Boolean = false,
    val filterEurokeyOnly: Boolean = false,
    val filterBabyOnly: Boolean = false,
    val filterBidetOnly: Boolean = false,
    val filterSinkOnly: Boolean = false,
    val filterChangingPlacesOnly: Boolean = false,
    val filterOstomyFriendlyOnly: Boolean = false,
    val filterSympatheticOnly: Boolean = false,
    val searchQuery: String = "",
    // Search results come from the server, separate from the map working set.
    val searchResults: List<ToiletDTO> = emptyList(),
    val isSearching: Boolean = false,
    val mapCenter: LatLng = LatLng(50.088, 14.42),
    val currentZoom: Double = 14.0,
    val myNeedsProfile: MyNeedsProfile = PreferenceManager.getMyNeedsProfile()
) {
    val hasActiveFilters: Boolean get() =
        filterIsFreeOnly || filterOpenNowOnly ||
        filterMinimumRating > 1 ||
        filterSelectedTypes.size < ToiletType.entries.size ||
        filterToiletStyle != null ||
        filterVenueTypes.isNotEmpty() ||
        filterAccessibleOnly || filterEurokeyOnly ||
        filterBabyOnly || filterBidetOnly || filterSinkOnly ||
        filterChangingPlacesOnly || filterOstomyFriendlyOnly ||
        filterSympatheticOnly || myNeedsProfile.isActive

    /** Filters switched on in the filter sheet — what Reset clears. Excludes My Needs. */
    val activeFilterCount: Int get() = listOf(
        filterIsFreeOnly, filterOpenNowOnly,
        filterMinimumRating > 1,
        filterSelectedTypes.size < ToiletType.entries.size,
        filterToiletStyle != null,
        filterVenueTypes.isNotEmpty(),
        filterAccessibleOnly, filterEurokeyOnly,
        filterBabyOnly, filterBidetOnly, filterSinkOnly,
        filterChangingPlacesOnly, filterOstomyFriendlyOnly,
        filterSympatheticOnly
    ).count { it }

    /** The active filters, with the My Needs profile folded in, as sent to the Worker. */
    val filterRequest: MapFilterRequest get() {
        val needs = myNeedsProfile.takeIf { it.isActive }
        return MapFilterRequest(
            freeOnly = filterIsFreeOnly || needs?.needsFreeOnly == true,
            openNowOnly = filterOpenNowOnly,
            minRating = filterMinimumRating,
            types = filterSelectedTypes,
            venueTypes = filterVenueTypes,
            toiletStyle = filterToiletStyle,
            wheelchairOnly = filterAccessibleOnly || needs?.needsWheelchair == true,
            eurokeyOnly = filterEurokeyOnly,
            babyChangingOnly = filterBabyOnly || needs?.needsBabyChanging == true,
            bidetOnly = filterBidetOnly,
            sinkOnly = filterSinkOnly,
            changingPlacesOnly = filterChangingPlacesOnly || needs?.needsChangingPlaces == true,
            ostomyFriendlyOnly = filterOstomyFriendlyOnly || needs?.needsOstomyFriendly == true,
            sympatheticOnly = filterSympatheticOnly || needs?.needsSympathetic == true
        )
    }
}

sealed class MapEvent {
    data class MoveToLocation(val geoPoint: LatLng) : MapEvent()
}

class MapViewModel(private val repository: LooCationRepository = cz.turbajzz.loocation.network.RetrofitClient.repository) : ViewModel() {

    private val _uiState = MutableStateFlow(MapUiState())
    val uiState: StateFlow<MapUiState> = _uiState.asStateFlow()

    private val _events = MutableSharedFlow<MapEvent>()
    val events: SharedFlow<MapEvent> = _events.asSharedFlow()

    // Viewport loading. Mirrors iOS DataStore.fetchVisibleToilets.
    private var lastViewport: ViewportBounds? = null
    private var lastViewportZoom = 14.0
    private var loaded: MapRequest? = null
    private var pending: MapRequest? = null
    private var viewportLoadJob: Job? = null
    private var retryJob: Job? = null
    private var retryAttempt = 0
    // Map loads run on every pan, so a failing Worker would otherwise show the same
    // error again and again. Report once per failure streak; a success resets it.
    private var hasReportedMapFailure = false

    private var searchJob: Job? = null
    private var isSearchOpen = false
    private var hasCenteredOnInitialUserLocation = false

    init {
        // The map requests its first viewport itself (onMapReady); only filter changes
        // need wiring here. Skip the initial value so start-up doesn't load twice.
        _uiState.map { it.filterRequest }
            .distinctUntilChanged()
            .drop(1)
            .onEach { filters ->
                // Drop pins that no longer match at once; clusters update with the response.
                _uiState.update { state ->
                    state.copy(mapFeatures = state.mapFeatures.filter { it.matches(filters) })
                }
                refreshMap()
                if (isSearchOpen) runSearch()
            }
            .launchIn(viewModelScope)
    }

    // MARK: - Map loading

    fun updateViewport(center: LatLng, zoom: Double, bounds: LatLngBounds) {
        _uiState.update { it.copy(mapCenter = center, currentZoom = zoom) }
        val visible = ViewportBounds.of(
            bounds.latitudeSouth, bounds.latitudeNorth,
            bounds.longitudeWest, bounds.longitudeEast
        ) ?: return
        lastViewport = visible
        lastViewportZoom = zoom
        loadViewport(visible, zoom, force = false)
    }

    /** Reloads the visible area, e.g. after the user added a toilet or asked to refresh. */
    fun refreshMap() {
        val viewport = lastViewport ?: return
        loadViewport(viewport, lastViewportZoom, force = true)
    }

    private fun loadViewport(visible: ViewportBounds, zoom: Double, force: Boolean) {
        val zoomBucket = floor(zoom * 2) / 2
        val filters = _uiState.value.filterRequest

        if (!force && loaded?.covers(visible, zoomBucket, filters) == true) return
        // A request that already covers this viewport is on its way — let it land.
        // Replacing it would, on a slow connection, show no pins until panning stopped.
        if (!force && pending?.covers(visible, zoomBucket, filters) == true) return

        // Fetch a 1.5×-wide/high envelope so small pans need no request at all.
        val request = MapRequest(visible.expanded(0.25), zoomBucket, filters)
        // Anything still downloading is for a viewport, zoom or filter set that is no
        // longer shown; cancel it rather than decode a response that gets discarded.
        viewportLoadJob?.cancel()
        // This request supersedes any scheduled retry; it schedules its own if it fails.
        retryJob?.cancel()
        retryJob = null
        pending = request
        if (_uiState.value.mapFeatures.isEmpty()) _uiState.update { it.copy(isLoading = true) }

        viewportLoadJob = viewModelScope.launch {
            try {
                val result = repository.fetchMapFeatures(request.bounds.toDto(), zoomBucket, filters)
                // Prefer the rectangle the server actually served: it is grid-aligned, so
                // neighbouring pans resolve to the same request and hit the edge cache.
                val served = result.snappedBounds?.let {
                    ViewportBounds.of(it.minLat, it.maxLat, it.minLng, it.maxLng)
                } ?: request.bounds
                loaded = request.copy(bounds = served)
                hasReportedMapFailure = false
                retryAttempt = 0
                _uiState.update {
                    it.copy(
                        mapFeatures = overlayRecentOwnPins(result.features, request),
                        isLoading = false
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                ensureActive()
                // Deliberately do NOT record the area as loaded: a failed request must
                // stay retryable, or the `loaded` guard blocks every pan inside it.
                loaded = null
                val report = !hasReportedMapFailure
                hasReportedMapFailure = true
                // Keep what is on screen rather than blanking the map on a Worker error.
                _uiState.update { state ->
                    state.copy(
                        isLoading = false,
                        mapFeatures = state.mapFeatures.filter { it.matches(filters) },
                        errorMessage = if (report) e.localizedMessage else state.errorMessage
                    )
                }
                scheduleRetry()
            } finally {
                if (pending === request) pending = null
            }
        }
    }

    /**
     * Retries a failed viewport load on its own, with backoff capped at a minute.
     * Without it the map stays empty until the user happens to pan — and during a
     * partial outage (D1 over quota lets the odd query through) a retry often works.
     */
    private fun scheduleRetry() {
        retryJob?.cancel()
        val delaySeconds = RETRY_DELAYS_SECONDS[min(retryAttempt, RETRY_DELAYS_SECONDS.lastIndex)]
        retryAttempt += 1
        retryJob = viewModelScope.launch {
            delay(delaySeconds * 1000)
            retryJob = null
            // The user panned meanwhile and a request is on its way; it retries itself.
            if (pending != null) return@launch
            refreshMap()
        }
    }

    /**
     * A toilet the user has just added is missing from the cached map payload, so the
     * new pin would vanish on the next pan. Overlay recent own submissions until the
     * cache catches up.
     */
    private fun overlayRecentOwnPins(features: List<MapFeature>, request: MapRequest): List<MapFeature> {
        val recent = repository.recentOwnToilets().filter {
            request.bounds.contains(it.lat, it.lng) && request.filters.matches(it)
        }
        if (recent.isEmpty()) return features

        val result = features.toMutableList()
        val indexById = HashMap<String, Int>()
        result.forEachIndexed { index, feature ->
            if (feature is MapFeature.Pin) indexById[feature.toilet.id] = index
        }
        for (toilet in recent) {
            val index = indexById[toilet.id]
            if (index != null) result[index] = MapFeature.Pin(toilet) else result.add(MapFeature.Pin(toilet))
        }
        return result
    }

    private fun MapFeature.matches(filters: MapFilterRequest): Boolean =
        this !is MapFeature.Pin || filters.matches(toilet)

    fun clearError() {
        _uiState.update { it.copy(errorMessage = null) }
    }

    // MARK: - Selection

    fun selectToilet(toilet: ToiletDTO?) {
        _uiState.update { it.copy(selectedToilet = toilet) }
    }

    fun selectToiletById(id: String) {
        val toilet = _uiState.value.mapFeatures.firstNotNullOfOrNull { feature ->
            (feature as? MapFeature.Pin)?.toilet?.takeIf { it.id == id }
        } ?: return
        showToiletDetail(toilet)
    }

    /** Selects [toilet] at once, then swaps in full detail (the map payload is slim). */
    private fun showToiletDetail(toilet: ToiletDTO) {
        selectToilet(toilet)
        viewModelScope.launch {
            try {
                val full = repository.fetchToilet(toilet.id)
                _uiState.update { state ->
                    if (state.selectedToilet?.id == toilet.id) state.copy(selectedToilet = full) else state
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep the slim selection if the detail fetch fails.
            }
        }
    }

    // MARK: - Filters

    fun toggleFreeOnly() {
        _uiState.update { it.copy(filterIsFreeOnly = !it.filterIsFreeOnly) }
    }

    fun toggleOpenNowOnly() {
        _uiState.update { it.copy(filterOpenNowOnly = !it.filterOpenNowOnly) }
    }

    fun toggleAccessibleOnly() {
        _uiState.update { it.copy(filterAccessibleOnly = !it.filterAccessibleOnly) }
    }

    fun toggleEurokeyOnly() {
        _uiState.update { it.copy(filterEurokeyOnly = !it.filterEurokeyOnly) }
    }

    fun toggleBabyOnly() {
        _uiState.update { it.copy(filterBabyOnly = !it.filterBabyOnly) }
    }

    fun toggleBidetOnly() {
        _uiState.update { it.copy(filterBidetOnly = !it.filterBidetOnly) }
    }

    fun toggleSinkOnly() {
        _uiState.update { it.copy(filterSinkOnly = !it.filterSinkOnly) }
    }

    fun toggleChangingPlacesOnly() {
        _uiState.update { it.copy(filterChangingPlacesOnly = !it.filterChangingPlacesOnly) }
    }

    fun toggleOstomyFriendlyOnly() {
        _uiState.update { it.copy(filterOstomyFriendlyOnly = !it.filterOstomyFriendlyOnly) }
    }

    fun toggleSympatheticOnly() {
        _uiState.update { it.copy(filterSympatheticOnly = !it.filterSympatheticOnly) }
    }

    fun setMinimumRating(rating: Int) {
        _uiState.update { it.copy(filterMinimumRating = rating) }
    }

    fun setToiletStyle(style: ToiletStyle?) {
        _uiState.update { it.copy(filterToiletStyle = style) }
    }

    fun toggleVenueType(venue: VenueType) {
        _uiState.update { state ->
            val venues = if (venue in state.filterVenueTypes) {
                state.filterVenueTypes - venue
            } else {
                state.filterVenueTypes + venue
            }
            state.copy(filterVenueTypes = venues)
        }
    }

    fun toggleToiletType(type: ToiletType) {
        _uiState.update { state ->
            val newTypes = if (state.filterSelectedTypes.contains(type)) {
                state.filterSelectedTypes - type
            } else {
                state.filterSelectedTypes + type
            }
            state.copy(filterSelectedTypes = newTypes)
        }
    }

    fun resetFilters() {
        _uiState.update {
            it.copy(
                filterIsFreeOnly = false,
                filterOpenNowOnly = false,
                filterAccessibleOnly = false,
                filterEurokeyOnly = false,
                filterBabyOnly = false,
                filterBidetOnly = false,
                filterSinkOnly = false,
                filterChangingPlacesOnly = false,
                filterOstomyFriendlyOnly = false,
                filterSympatheticOnly = false,
                filterMinimumRating = 1,
                filterSelectedTypes = ToiletType.entries.toSet(),
                filterToiletStyle = null,
                filterVenueTypes = emptySet()
            )
        }
    }

    fun reloadPreferences() {
        _uiState.update { it.copy(myNeedsProfile = PreferenceManager.getMyNeedsProfile()) }
    }

    // MARK: - Location & camera

    fun updateUserLocation(lat: Double, lng: Double) {
        val current = _uiState.value.userLocation
        if (current != null) {
            val results = FloatArray(1)
            android.location.Location.distanceBetween(
                current.latitude, current.longitude, lat, lng, results
            )
            if (results[0] < 10f) return // suppress GPS jitter
        }
        val location = LatLng(lat, lng)
        val shouldCenterMap = !hasCenteredOnInitialUserLocation
        hasCenteredOnInitialUserLocation = true
        _uiState.update {
            it.copy(
                userLocation = location,
                mapCenter = if (shouldCenterMap) location else it.mapCenter,
                currentZoom = if (shouldCenterMap) 16.0 else it.currentZoom
            )
        }
        if (shouldCenterMap) {
            viewModelScope.launch { _events.emit(MapEvent.MoveToLocation(location)) }
        }
    }

    fun updateZoomLevel(zoom: Double) {
        _uiState.update { it.copy(currentZoom = zoom) }
    }

    fun updateMapCenter(lat: Double, lng: Double) {
        _uiState.update { it.copy(mapCenter = LatLng(lat, lng)) }
    }

    fun centerOnUser() {
        uiState.value.userLocation?.let { location ->
            _uiState.update { it.copy(mapCenter = location, currentZoom = 16.0) }
            viewModelScope.launch {
                _events.emit(MapEvent.MoveToLocation(location))
            }
        }
    }

    fun centerOnToilet(toilet: ToiletDTO) {
        val location = LatLng(toilet.lat, toilet.lng)
        _uiState.update { it.copy(mapCenter = location, currentZoom = 16.0) }
        viewModelScope.launch {
            _events.emit(MapEvent.MoveToLocation(location))
        }
    }

    fun openToiletFromSearch(toilet: ToiletDTO) {
        val location = LatLng(toilet.lat, toilet.lng)
        _uiState.update { it.copy(mapCenter = location, currentZoom = 16.0) }
        // Search results are slim like the map payload; load full detail for the sheet.
        showToiletDetail(toilet)
    }

    /**
     * Asks the server for the nearest matching toilet anywhere, not just among the
     * pins loaded for the current viewport — those can miss a closer one just off
     * screen, or hold only clusters when zoomed out.
     */
    fun findNearest() {
        val userLoc = _uiState.value.userLocation ?: return
        val filters = _uiState.value.filterRequest
        viewModelScope.launch {
            val nearest = try {
                repository.fetchNearestToilet(userLoc.latitude, userLoc.longitude, filters)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Offline or Worker error: fall back to the pins already on the map.
                nearestLoadedPin(userLoc)
            } ?: return@launch

            showToiletDetail(nearest)
            _events.emit(MapEvent.MoveToLocation(LatLng(nearest.lat, nearest.lng)))
        }
    }

    private fun nearestLoadedPin(from: LatLng): ToiletDTO? {
        val distance = FloatArray(1)
        return _uiState.value.mapFeatures
            .mapNotNull { (it as? MapFeature.Pin)?.toilet }
            .minByOrNull { toilet ->
                android.location.Location.distanceBetween(
                    from.latitude, from.longitude, toilet.lat, toilet.lng, distance
                )
                distance[0]
            }
    }

    // MARK: - Search

    /** The Search screen appeared: list the nearest matches until the user types. */
    fun onSearchOpened() {
        isSearchOpen = true
        val state = _uiState.value
        // Without a location or a query the server can only list toilets by name, which
        // isn't useful and still scans the whole table.
        if (state.searchResults.isEmpty() && (state.userLocation != null || state.searchQuery.isNotBlank())) {
            runSearch(debounceMs = 0)
        }
    }

    fun onSearchClosed() {
        isSearchOpen = false
        searchJob?.cancel()
        _uiState.update { it.copy(isSearching = false) }
    }

    fun setSearchQuery(query: String) {
        _uiState.update { it.copy(searchQuery = query) }
        runSearch()
    }

    /**
     * Searches on the server with the active filters: the map only holds the current
     * viewport, so filtering it locally would miss every city the user hasn't panned to.
     */
    private fun runSearch(debounceMs: Long = 300) {
        searchJob?.cancel()
        searchJob = viewModelScope.launch {
            // Debounce: one request when typing settles, not one per keystroke.
            delay(debounceMs)
            _uiState.update { it.copy(isSearching = true) }
            val state = _uiState.value
            val results = try {
                repository.searchToilets(
                    query = state.searchQuery,
                    lat = state.userLocation?.latitude,
                    lng = state.userLocation?.longitude,
                    filters = state.filterRequest
                )
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                emptyList()
            }
            _uiState.update { it.copy(searchResults = results, isSearching = false) }
        }
    }

    fun hideToilet(toiletId: String) {
        PreferenceManager.blockToilet(toiletId)
        _uiState.update { state ->
            state.copy(
                selectedToilet = null,
                mapFeatures = state.mapFeatures.filterNot {
                    it is MapFeature.Pin && it.toilet.id == toiletId
                },
                searchResults = state.searchResults.filterNot { it.id == toiletId }
            )
        }
    }

    /** One map load: the area asked for, at which zoom bucket, with which filters. */
    private data class MapRequest(
        val bounds: ViewportBounds,
        val zoomBucket: Double,
        val filters: MapFilterRequest
    ) {
        fun covers(visible: ViewportBounds, zoomBucket: Double, filters: MapFilterRequest): Boolean =
            this.zoomBucket == zoomBucket && this.filters == filters && bounds.contains(visible)
    }

    private data class ViewportBounds(
        val minLat: Double,
        val maxLat: Double,
        val minLng: Double,
        val maxLng: Double
    ) {
        fun contains(other: ViewportBounds): Boolean =
            minLat <= other.minLat && maxLat >= other.maxLat &&
                minLng <= other.minLng && maxLng >= other.maxLng

        fun contains(lat: Double, lng: Double): Boolean =
            lat in minLat..maxLat && lng in minLng..maxLng

        fun expanded(fraction: Double): ViewportBounds {
            val latPadding = (maxLat - minLat) * fraction
            val lngPadding = (maxLng - minLng) * fraction
            return of(
                minLat - latPadding, maxLat + latPadding,
                minLng - lngPadding, maxLng + lngPadding
            ) ?: this
        }

        fun toDto() = MapBoundsDTO(minLat = minLat, maxLat = maxLat, minLng = minLng, maxLng = maxLng)

        companion object {
            fun of(rawMinLat: Double, rawMaxLat: Double, rawMinLng: Double, rawMaxLng: Double): ViewportBounds? {
                val minLat = max(-90.0, rawMinLat)
                val maxLat = min(90.0, rawMaxLat)
                if (minLat >= maxLat) return null

                // A viewport straddling the antimeridian arrives either wrapped (west >
                // east, e.g. 179 … -179) or unwrapped (170 … 190 once the map has been
                // panned across it). Shift an unwrapped range back into [-180, 180]
                // first; if it still crosses, widen to the full longitude range — the
                // latitude bounds keep the result set small.
                var lower = rawMinLng
                var upper = rawMaxLng
                if (lower > upper || upper - lower >= 360) {
                    lower = -180.0
                    upper = 180.0
                } else {
                    val wraps = floor((lower + 180) / 360)
                    lower -= wraps * 360
                    upper -= wraps * 360
                    if (upper > 180) {
                        lower = -180.0
                        upper = 180.0
                    }
                }
                if (lower >= upper) return null
                return ViewportBounds(minLat, maxLat, lower, upper)
            }
        }
    }

    private companion object {
        val RETRY_DELAYS_SECONDS = longArrayOf(2, 5, 15, 30, 60)
    }
}
