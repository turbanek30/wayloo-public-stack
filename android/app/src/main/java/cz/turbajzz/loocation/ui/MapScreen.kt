package cz.turbajzz.loocation.ui

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Accessible
import androidx.compose.material.icons.filled.BabyChangingStation
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MoneyOff
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material.icons.filled.NearMe
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.DownloadForOffline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.viewmodel.compose.viewModel
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.telemetrydeck.sdk.TelemetryDeck
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.map.AndroidMapConfiguration
import cz.turbajzz.loocation.models.NavigationState
import cz.turbajzz.loocation.ui.map.ToiletsMapView
import cz.turbajzz.loocation.utils.Analytics
import cz.turbajzz.loocation.viewmodel.AuthViewModel
import cz.turbajzz.loocation.viewmodel.MapEvent
import cz.turbajzz.loocation.viewmodel.MapViewModel
import cz.turbajzz.loocation.viewmodel.NavigationViewModel
import kotlinx.coroutines.launch
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap

// ===================== MAP SCREEN =====================

@Composable
fun MapScreen(
    onSearchClick: () -> Unit,
    onNavigateToProfile: () -> Unit,
    viewModel: MapViewModel = viewModel(),
    authViewModel: AuthViewModel = viewModel(),
    isPro: Boolean = false,
    onShowPaywall: () -> Unit = {}
) {
    val uiState by viewModel.uiState.collectAsState()
    val context = LocalContext.current
    var showFilterSheet by remember { mutableStateOf(false) }
    var showPaywall by remember { mutableStateOf(false) }
    var showOfflineMaps by remember { mutableStateOf(false) }

    val navigationViewModel: NavigationViewModel = viewModel()
    val navUiState by navigationViewModel.navUiState.collectAsState()
    val navState = navUiState.state
    val isNavigating = navState is NavigationState.Navigating

    val fusedLocationClient = remember { LocationServices.getFusedLocationProviderClient(context) }
    var locationPermissionGranted by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
        )
    }

    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { permissions ->
        locationPermissionGranted =
            permissions[Manifest.permission.ACCESS_FINE_LOCATION] == true ||
            permissions[Manifest.permission.ACCESS_COARSE_LOCATION] == true
    }
    val requestLocationPermission: () -> Unit = {
        permissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
    }

    // Periodic location updates — lifecycle-aware, enhanced accuracy during navigation
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(isNavigating, lifecycleOwner, locationPermissionGranted) {
        val priority = if (isNavigating) Priority.PRIORITY_HIGH_ACCURACY else Priority.PRIORITY_BALANCED_POWER_ACCURACY
        val interval = if (isNavigating) 3_000L else 10_000L
        val minInterval = if (isNavigating) 1_500L else 5_000L

        val locationRequest = LocationRequest.Builder(priority, interval)
            .setMinUpdateIntervalMillis(minInterval)
            .build()
        val locationCallback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                result.lastLocation?.let { location ->
                    viewModel.updateUserLocation(location.latitude, location.longitude)
                    if (isNavigating) {
                        navigationViewModel.updateLocation(location)
                    }
                }
            }
        }

        fun startUpdates() {
            if (locationPermissionGranted) {
                fusedLocationClient.requestLocationUpdates(locationRequest, locationCallback, context.mainLooper)
            }
        }
        fun stopUpdates() {
            fusedLocationClient.removeLocationUpdates(locationCallback)
        }

        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> startUpdates()
                Lifecycle.Event.ON_PAUSE -> stopUpdates()
                else -> {}
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)

        // Start immediately if already resumed
        if (lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
            startUpdates()
        }

        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            stopUpdates()
        }
    }

    // The status bar sits on the map, not on the app theme: a light map needs dark
    // icons even in dark mode. Hand control back to the theme when leaving the map.
    val view = LocalView.current
    val darkTheme = isSystemInDarkTheme()
    val mapIsDark = AndroidMapConfiguration.usesDarkStyle(isPro, darkTheme)
    DisposableEffect(view, mapIsDark, darkTheme) {
        val window = (view.context as? Activity)?.window
        val controller = window?.let { WindowCompat.getInsetsController(it, view) }
        controller?.isAppearanceLightStatusBars = !mapIsDark
        onDispose { controller?.isAppearanceLightStatusBars = !darkTheme }
    }

    var mapController by remember { mutableStateOf<MapLibreMap?>(null) }
    var pendingMapMove by remember { mutableStateOf<LatLng?>(null) }

    // A GPS fix may arrive before MapLibre finishes initialising. Keep that first
    // requested move and apply it as soon as the map controller becomes available.
    LaunchedEffect(mapController, pendingMapMove) {
        val target = pendingMapMove ?: return@LaunchedEffect
        mapController?.animateCamera(CameraUpdateFactory.newLatLngZoom(target, 16.0), 1_000)
        if (mapController != null) pendingMapMove = null
    }

    // Listen for Map Events
    LaunchedEffect(Unit) {
        viewModel.events.collect { event ->
            when (event) {
                is MapEvent.MoveToLocation -> {
                    val map = mapController
                    if (map != null) {
                        map.animateCamera(
                            CameraUpdateFactory.newLatLngZoom(event.geoPoint, 16.0),
                            1000
                        )
                    } else {
                        pendingMapMove = event.geoPoint
                    }
                    viewModel.updateZoomLevel(16.0)
                }
            }
        }
    }

    // Fit camera to route when navigation starts
    val routeCoordinates = navUiState.routeCoordinates
    LaunchedEffect(routeCoordinates) {
        if (routeCoordinates.size >= 2) {
            val boundsBuilder = LatLngBounds.Builder()
            routeCoordinates.forEach { boundsBuilder.include(it) }
            mapController?.animateCamera(
                CameraUpdateFactory.newLatLngBounds(boundsBuilder.build(), 40, 80, 40, 200),
                1000
            )
        }
    }

    // Analytics on arrival
    LaunchedEffect(navState) {
        // Analytics.NAVIGATION_COMPLETED is fired in NavigationViewModel.updateLocation()
    }

    val snackbarHostState = remember { SnackbarHostState() }
    val coroutineScope = rememberCoroutineScope()
    val locationNeededMessage = stringResource(R.string.map_location_needed)

    LaunchedEffect(uiState.errorMessage) {
        uiState.errorMessage?.let {
            snackbarHostState.showSnackbar(it)
            viewModel.clearError()
        }
    }

    Scaffold(
        snackbarHost = {
            // Lifted above the Nearest button; the floating nav bar would cover it otherwise.
            SnackbarHost(
                snackbarHostState,
                modifier = Modifier
                    .navigationBarsPadding()
                    .padding(bottom = BottomBarClearance + 60.dp)
            )
        },
        containerColor = Color.Transparent,
        contentWindowInsets = WindowInsets(0)
    ) { padding ->
        Box(modifier = Modifier.fillMaxSize().padding(padding)) {
            // Map
            ToiletsMapView(
                modifier = Modifier.fillMaxSize(),
                features = uiState.mapFeatures,
                userLocation = uiState.userLocation,
                routeCoordinates = routeCoordinates,
                isPro = isPro,
                initialCenter = uiState.mapCenter,
                initialZoom = uiState.currentZoom,
                onMapReady = { map ->
                    mapController = map
                    val center = map.cameraPosition.target ?: uiState.mapCenter
                    viewModel.updateViewport(
                        center = center,
                        zoom = map.cameraPosition.zoom,
                        bounds = map.projection.visibleRegion.latLngBounds
                    )
                },
                onCameraIdle = { center, zoom, bounds ->
                    viewModel.updateViewport(center, zoom, bounds)
                },
                onToiletSelected = viewModel::selectToiletById
            )

            // Search bar + quick filters (hidden during navigation)
            if (navState is NavigationState.Idle) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .statusBarsPadding()
                        .padding(top = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    MapSearchBar(
                        isLoading = uiState.isLoading,
                        activeFilterCount = uiState.activeFilterCount,
                        hasActiveFilters = uiState.hasActiveFilters,
                        onSearchClick = onSearchClick,
                        onFilterClick = { showFilterSheet = true },
                        modifier = Modifier.padding(horizontal = 16.dp)
                    )
                    QuickFilterRow(
                        freeOnly = uiState.filterIsFreeOnly,
                        openNow = uiState.filterOpenNowOnly,
                        wheelchair = uiState.filterAccessibleOnly,
                        babyChanging = uiState.filterBabyOnly,
                        onToggleFree = viewModel::toggleFreeOnly,
                        onToggleOpenNow = viewModel::toggleOpenNowOnly,
                        onToggleWheelchair = viewModel::toggleAccessibleOnly,
                        onToggleBaby = viewModel::toggleBabyOnly
                    )
                    if (!uiState.isLoading && uiState.mapFeatures.isEmpty() && uiState.errorMessage == null) {
                        Surface(
                            modifier = Modifier
                                .align(Alignment.CenterHorizontally)
                                .padding(horizontal = 32.dp),
                            color = MaterialTheme.colorScheme.inverseSurface,
                            contentColor = MaterialTheme.colorScheme.inverseOnSurface,
                            shape = CircleShape,
                            shadowElevation = 4.dp
                        ) {
                            Text(
                                stringResource(R.string.map_no_results),
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                                style = MaterialTheme.typography.bodyMedium
                            )
                        }
                    }
                }
            }

            // Map controls (bottom right) — hidden during navigation
            if (navState is NavigationState.Idle) {
                Column(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .navigationBarsPadding()
                        .padding(end = 16.dp, bottom = BottomBarClearance + 68.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    MapFab(
                        icon = Icons.Outlined.DownloadForOffline,
                        contentDescription = stringResource(R.string.offline_maps_title),
                        onClick = { if (isPro) showOfflineMaps = true else showPaywall = true },
                        locked = !isPro
                    )
                    MapFab(
                        icon = Icons.Default.MyLocation,
                        contentDescription = stringResource(R.string.map_my_location),
                        onClick = {
                            when {
                                !locationPermissionGranted -> requestLocationPermission()
                                uiState.userLocation == null -> coroutineScope.launch {
                                    snackbarHostState.showSnackbar(locationNeededMessage)
                                }
                                else -> viewModel.centerOnUser()
                            }
                        },
                        tint = MaterialTheme.colorScheme.primary
                    )
                }
            }

            // Navigation state overlays & Nearest button
            when (navState) {
                is NavigationState.Loading -> {
                    // Loading route indicator
                    Surface(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = BottomBarClearance)
                            .padding(horizontal = 24.dp),
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surface,
                        shadowElevation = 8.dp
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 20.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(20.dp),
                                strokeWidth = 2.dp,
                                color = MaterialTheme.colorScheme.primary
                            )
                            Text(
                                stringResource(R.string.nav_finding_route),
                                style = MaterialTheme.typography.bodyMedium
                            )
                            Spacer(Modifier.width(8.dp))
                            IconButton(
                                onClick = { navigationViewModel.stopNavigation() },
                                modifier = Modifier.size(28.dp)
                            ) {
                                Icon(Icons.Default.Close, contentDescription = null, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }

                is NavigationState.Navigating -> {
                    // Navigation panel
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = BottomBarClearance)
                            .padding(horizontal = 16.dp)
                    ) {
                        NavigationPanel(
                            currentStep = navUiState.currentStep,
                            nextStep = navUiState.nextStep,
                            distanceToNextStep = navUiState.distanceToNextStep,
                            distanceToDestination = navUiState.distanceToDestination,
                            currentStepIndex = navUiState.currentStepIndex,
                            totalSteps = navUiState.totalSteps,
                            remainingDuration = navUiState.remainingDuration,
                            onStop = { navigationViewModel.stopNavigation() }
                        )
                    }
                }

                is NavigationState.Arrived -> {
                    // Arrival banner
                    Surface(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = BottomBarClearance)
                            .padding(horizontal = 16.dp)
                            .fillMaxWidth(),
                        shape = MaterialTheme.shapes.large,
                        color = MaterialTheme.colorScheme.tertiaryContainer,
                        contentColor = MaterialTheme.colorScheme.onTertiaryContainer,
                        shadowElevation = 8.dp
                    ) {
                        Row(
                            modifier = Modifier.padding(start = 20.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Icon(Icons.Default.CheckCircle, contentDescription = null, tint = MaterialTheme.colorScheme.tertiary)
                            Text(
                                stringResource(R.string.nav_arrived),
                                style = MaterialTheme.typography.titleMedium,
                                modifier = Modifier.weight(1f)
                            )
                            Button(
                                onClick = { navigationViewModel.stopNavigation() },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = MaterialTheme.colorScheme.tertiary,
                                    contentColor = MaterialTheme.colorScheme.onTertiary
                                )
                            ) {
                                Text(stringResource(R.string.nav_done), style = MaterialTheme.typography.labelLarge)
                            }
                        }
                    }
                }

                is NavigationState.Error -> {
                    // Error banner
                    Surface(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = BottomBarClearance)
                            .padding(horizontal = 16.dp)
                            .fillMaxWidth(),
                        shape = MaterialTheme.shapes.large,
                        color = MaterialTheme.colorScheme.errorContainer,
                        contentColor = MaterialTheme.colorScheme.onErrorContainer,
                        shadowElevation = 8.dp
                    ) {
                        Row(
                            modifier = Modifier.padding(start = 20.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Icon(Icons.Default.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error)
                            Text(
                                (navState as NavigationState.Error).message,
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.weight(1f),
                                maxLines = 2
                            )
                            TextButton(onClick = { navigationViewModel.stopNavigation() }) {
                                Text(stringResource(android.R.string.ok))
                            }
                        }
                    }
                }

                is NavigationState.Idle -> {
                    ExtendedFloatingActionButton(
                        onClick = {
                            when {
                                !locationPermissionGranted -> {
                                    requestLocationPermission()
                                    // Also covers "don't ask again", where no dialog appears.
                                    coroutineScope.launch {
                                        snackbarHostState.showSnackbar(locationNeededMessage)
                                    }
                                }
                                uiState.userLocation == null -> coroutineScope.launch {
                                    snackbarHostState.showSnackbar(locationNeededMessage)
                                }
                                else -> viewModel.findNearest()
                            }
                        },
                        icon = { Icon(Icons.Default.NearMe, contentDescription = null) },
                        text = {
                            Text(
                                stringResource(R.string.map_nearest),
                                style = MaterialTheme.typography.titleMedium
                            )
                        },
                        shape = CircleShape,
                        containerColor = MaterialTheme.colorScheme.primary,
                        contentColor = MaterialTheme.colorScheme.onPrimary,
                        elevation = FloatingActionButtonDefaults.elevation(
                            defaultElevation = 6.dp,
                            pressedElevation = 8.dp
                        ),
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = BottomBarClearance)
                    )
                }
            }

            // Bottom Sheet
            uiState.selectedToilet?.let { selectedToilet ->
                // The map holds only the visible viewport (and clusters), so check the
                // filters directly rather than looking the toilet up among the pins.
                val matchesCurrentFilters = uiState.filterRequest.matches(selectedToilet)
                ToiletDetailSheet(
                    toilet = selectedToilet,
                    authViewModel = authViewModel,
                    userLocation = uiState.userLocation,
                    hasActiveFilters = uiState.hasActiveFilters,
                    matchesCurrentFilters = matchesCurrentFilters,
                    isPro = isPro,
                    onHideToilet = { viewModel.hideToilet(it) },
                    onShowPaywall = { showPaywall = true },
                    onNavigateToProfile = onNavigateToProfile,
                    onStartInAppNavigation = { toilet ->
                        viewModel.selectToilet(null) // dismiss sheet
                        val userLoc = uiState.userLocation ?: return@ToiletDetailSheet
                        navigationViewModel.startNavigation(
                            origin = userLoc,
                            destination = LatLng(toilet.lat, toilet.lng)
                        )
                    },
                    onDismiss = { viewModel.selectToilet(null) }
                )
            }

            if (showPaywall) {
                cz.turbajzz.loocation.ui.PaywallScreen(onDismiss = { showPaywall = false })
            }

            // Offline Maps Sheet
            if (showOfflineMaps) {
                OfflineMapsScreen(
                    isPro = isPro,
                    onDismiss = { showOfflineMaps = false }
                )
            }

            // Filter Sheet
            if (showFilterSheet) {
                FilterSheet(
                    viewModel = viewModel,
                    isPro = isPro,
                    onShowPaywall = {
                        showFilterSheet = false
                        showPaywall = true
                    },
                    onDismiss = { showFilterSheet = false }
                )
            }
        }
    }
}

/** Space the floating nav bar takes at the bottom of the screen, plus a gap. */
private val BottomBarClearance = 88.dp

/** Tap target that opens the Search screen, with the filter button at its end. */
@Composable
private fun MapSearchBar(
    isLoading: Boolean,
    activeFilterCount: Int,
    hasActiveFilters: Boolean,
    onSearchClick: () -> Unit,
    onFilterClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        onClick = onSearchClick,
        modifier = modifier
            .fillMaxWidth()
            .height(56.dp),
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surface,
        shadowElevation = 6.dp
    ) {
        Row(
            modifier = Modifier.padding(start = 20.dp, end = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(
                Icons.Default.Search,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.width(14.dp))
            Text(
                stringResource(R.string.map_search_hint),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                modifier = Modifier.weight(1f)
            )
            if (isLoading) {
                val loadingDescription = stringResource(R.string.map_loading)
                CircularProgressIndicator(
                    modifier = Modifier
                        .padding(horizontal = 8.dp)
                        .size(18.dp)
                        .semantics { contentDescription = loadingDescription },
                    strokeWidth = 2.dp,
                    color = MaterialTheme.colorScheme.primary
                )
            }
            IconButton(onClick = onFilterClick) {
                BadgedBox(
                    badge = {
                        when {
                            activeFilterCount > 0 -> Badge(
                                containerColor = MaterialTheme.colorScheme.primary,
                                contentColor = MaterialTheme.colorScheme.onPrimary
                            ) { Text(activeFilterCount.toString()) }
                            // Only My Needs is on: no count to show, but the map is filtered.
                            hasActiveFilters -> Badge(containerColor = MaterialTheme.colorScheme.primary)
                        }
                    }
                ) {
                    Icon(
                        Icons.Default.Tune,
                        contentDescription = stringResource(R.string.map_filter),
                        tint = if (hasActiveFilters) MaterialTheme.colorScheme.primary
                            else MaterialTheme.colorScheme.onSurface
                    )
                }
            }
        }
    }
}

/** The filters people reach for most, one tap away above the map. */
@Composable
private fun QuickFilterRow(
    freeOnly: Boolean,
    openNow: Boolean,
    wheelchair: Boolean,
    babyChanging: Boolean,
    onToggleFree: () -> Unit,
    onToggleOpenNow: () -> Unit,
    onToggleWheelchair: () -> Unit,
    onToggleBaby: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        MapQuickChip(stringResource(R.string.search_filter_free), Icons.Default.MoneyOff, freeOnly, onToggleFree)
        MapQuickChip(stringResource(R.string.filters_open_now), Icons.Default.Schedule, openNow, onToggleOpenNow)
        MapQuickChip(stringResource(R.string.access_wheelchair), Icons.Default.Accessible, wheelchair, onToggleWheelchair)
        MapQuickChip(stringResource(R.string.access_baby), Icons.Default.BabyChangingStation, babyChanging, onToggleBaby)
    }
}

@Composable
private fun MapQuickChip(
    label: String,
    icon: ImageVector,
    selected: Boolean,
    onClick: () -> Unit
) {
    ElevatedFilterChip(
        selected = selected,
        onClick = onClick,
        label = { Text(label, style = MaterialTheme.typography.labelLarge) },
        leadingIcon = { Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp)) },
        shape = CircleShape,
        colors = FilterChipDefaults.elevatedFilterChipColors(
            containerColor = MaterialTheme.colorScheme.surface,
            labelColor = MaterialTheme.colorScheme.onSurface,
            iconColor = MaterialTheme.colorScheme.onSurfaceVariant,
            selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
            selectedLabelColor = MaterialTheme.colorScheme.onPrimaryContainer,
            selectedLeadingIconColor = MaterialTheme.colorScheme.onPrimaryContainer
        ),
        elevation = FilterChipDefaults.elevatedFilterChipElevation(elevation = 3.dp)
    )
}

@Composable
private fun MapFab(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    locked: Boolean = false,
    tint: Color = MaterialTheme.colorScheme.onSurface
) {
    Surface(
        onClick = onClick,
        modifier = Modifier.size(48.dp),
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surface,
        shadowElevation = 6.dp
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                imageVector = icon,
                contentDescription = contentDescription,
                tint = if (locked) tint.copy(alpha = 0.4f) else tint,
                modifier = Modifier.size(24.dp)
            )
        }
    }
}
