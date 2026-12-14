package cz.turbajzz.loocation.ui

import android.location.Geocoder
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.StarOutline
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.models.VenueType
import cz.turbajzz.loocation.ui.components.icon
import cz.turbajzz.loocation.ui.components.localizedLabel
import cz.turbajzz.loocation.ui.map.AddToiletMapView
import cz.turbajzz.loocation.utils.CurrencyConfig
import cz.turbajzz.loocation.viewmodel.AddRestroomViewModel
import cz.turbajzz.loocation.viewmodel.AuthViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddRestroomScreen(
    authViewModel: AuthViewModel,
    onCancel: () -> Unit,
    onSaveSuccess: () -> Unit,
    initialUserLocation: LatLng? = null,
    isPro: Boolean = false,
    viewModel: AddRestroomViewModel = viewModel()
) {
    val authState by authViewModel.uiState.collectAsState()
    val user = authState.session?.user
    val uiState by viewModel.uiState.collectAsState()
    val scrollState = rememberScrollState()
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()

    // Search state
    var searchQuery by remember { mutableStateOf("") }
    var mapController by remember { mutableStateOf<MapLibreMap?>(null) }
    
    val snackbarHostState = remember { SnackbarHostState() }
    val moderationFailedMessage = stringResource(R.string.error_moderation_failed)
    val addressNotFoundMessage = stringResource(R.string.address_search_not_found)
    val addressSearchFailedMessage = stringResource(R.string.address_search_failed)

    LaunchedEffect(uiState.saveSuccess) {
        if (uiState.saveSuccess) {
            onSaveSuccess()
            viewModel.resetSaveState()
        }
    }

    LaunchedEffect(uiState.errorMessage) {
        uiState.errorMessage?.let {
            val message = if (it == "MODERATION_FAILED") {
                moderationFailedMessage
            } else {
                it
            }
            snackbarHostState.showSnackbar(
                message = message,
                duration = SnackbarDuration.Long
            )
            viewModel.resetSaveState()
        }
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            CenterAlignedTopAppBar(
                title = { Text(stringResource(R.string.add_title), fontWeight = FontWeight.ExtraBold) },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = Color.Transparent,
                    titleContentColor = MaterialTheme.colorScheme.onSurface
                ),
                navigationIcon = {
                    IconButton(onClick = onCancel) {
                        Icon(Icons.Default.Close, contentDescription = stringResource(R.string.action_cancel), tint = MaterialTheme.colorScheme.onSurface)
                    }
                },
                modifier = Modifier.statusBarsPadding()
            )
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize()
                .verticalScroll(scrollState)
                .padding(bottom = 100.dp) // Space for floating nav if visible
        ) {
            // Location Search Bar
            Surface(
                modifier = Modifier
                    .padding(horizontal = 16.dp)
                    .fillMaxWidth(),
                color = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(24.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(4.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    TextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        placeholder = { Text(stringResource(R.string.search_address_placeholder), color = MaterialTheme.colorScheme.onSurfaceVariant) },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                        colors = TextFieldDefaults.colors(
                            focusedContainerColor = Color.Transparent,
                            unfocusedContainerColor = Color.Transparent,
                            focusedIndicatorColor = Color.Transparent,
                            unfocusedIndicatorColor = Color.Transparent,
                            cursorColor = MaterialTheme.colorScheme.primary
                        )
                    )
                    IconButton(
                        onClick = {
                            if (searchQuery.isNotBlank()) {
                                coroutineScope.launch {
                                    try {
                                        val geocoder = Geocoder(context, Locale.getDefault())
                                        val applyResult: suspend (android.location.Address?) -> Unit = { addr ->
                                            if (addr != null) {
                                                val point = LatLng(addr.latitude, addr.longitude)
                                                viewModel.onLocationSelect(point)
                                                mapController?.animateCamera(
                                                    CameraUpdateFactory.newLatLngZoom(point, 17.0),
                                                    500
                                                )
                                            } else {
                                                snackbarHostState.showSnackbar(addressNotFoundMessage)
                                            }
                                        }
                                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                            geocoder.getFromLocationName(searchQuery, 1) { results ->
                                                // Geocoder callbacks are not guaranteed to run on the
                                                // main thread; MapLibre camera operations must.
                                                coroutineScope.launch { applyResult(results.firstOrNull()) }
                                            }
                                        } else {
                                            val results = withContext(Dispatchers.IO) {
                                                @Suppress("DEPRECATION")
                                                geocoder.getFromLocationName(searchQuery, 1)
                                            }
                                            applyResult(results?.firstOrNull())
                                        }
                                    } catch (_: Exception) {
                                        snackbarHostState.showSnackbar(addressSearchFailedMessage)
                                    }
                                }
                            }
                        }
                    ) {
                        Icon(
                            Icons.Default.Search,
                            contentDescription = "Search",
                            tint = MaterialTheme.colorScheme.primary
                        )
                    }
                }
            }

            Spacer(Modifier.height(8.dp))

            // Map Section (Squircle Design)
            Box(
                modifier = Modifier
                    .padding(horizontal = 16.dp)
                    .height(240.dp)
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(32.dp))
                    .background(MaterialTheme.colorScheme.surface)
            ) {
                // Only react to location changes, not text field changes
                val selectedLocation = uiState.selectedLocation

                AddToiletMapView(
                    modifier = Modifier.fillMaxSize(),
                    selectedLocation = selectedLocation,
                    initialCenter = initialUserLocation ?: LatLng(50.088, 14.42),
                    isPro = isPro,
                    onMapReady = { mapController = it },
                    onLocationSelect = { viewModel.onLocationSelect(it) }
                )
                
                Surface(
                    modifier = Modifier.align(Alignment.BottomCenter).padding(16.dp),
                    color = MaterialTheme.colorScheme.scrim.copy(alpha = 0.7f),
                    shape = RoundedCornerShape(20.dp)
                ) {
                    Text(
                        stringResource(R.string.add_instructions),
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                        style = MaterialTheme.typography.labelMedium,
                        color = Color.White
                    )
                }
            }

            if (uiState.selectedLocation == null) {
                Card(
                    modifier = Modifier.padding(horizontal = 16.dp).fillMaxWidth(),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.error.copy(alpha = 0.1f)),
                    shape = RoundedCornerShape(16.dp)
                ) {
                    Row(
                        modifier = Modifier.padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Default.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error)
                        Spacer(Modifier.width(12.dp))
                        Text(stringResource(R.string.add_location_required), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                    }
                }
            }

            // Form Content
            Column(
                modifier = Modifier.padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(24.dp)
            ) {
                Text(
                    stringResource(R.string.add_section_details),
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.primary
                )

                // Custom Soft TextField
                ModernTextField(
                    value = uiState.name,
                    onValueChange = { viewModel.onNameChange(it) },
                    label = stringResource(R.string.add_field_name),
                    placeholder = stringResource(R.string.add_field_name_placeholder)
                )

                // Type Selector (Modern Dropdown)
                var expanded by remember { mutableStateOf(false) }
                Box {
                    ModernTextField(
                        value = uiState.selectedType.localizedLabel(),
                        onValueChange = {},
                        label = stringResource(R.string.add_field_type),
                        readOnly = true,
                        trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = expanded) }
                    )
                    // The read-only TextField consumes taps, so the click handler must
                    // live above it rather than on its parent Column.
                    Box(
                        modifier = Modifier
                            .matchParentSize()
                            .clickable { expanded = true }
                    )
                    DropdownMenu(
                        expanded = expanded,
                        onDismissRequest = { expanded = false },
                        modifier = Modifier.background(MaterialTheme.colorScheme.surface).width(300.dp)
                    ) {
                        ToiletType.entries.forEach { type ->
                            DropdownMenuItem(
                                text = { Text(type.localizedLabel(), color = MaterialTheme.colorScheme.onSurface) },
                                leadingIcon = {
                                    Icon(type.icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                                },
                                onClick = {
                                    viewModel.onTypeChange(type)
                                    expanded = false
                                }
                            )
                        }
                    }
                }

                // Venue (optional): where the toilet is
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        stringResource(R.string.venue_section),
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                    Row(
                        modifier = Modifier.horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        FilterChip(
                            selected = uiState.venueType == null,
                            onClick = { viewModel.onVenueTypeChange(null) },
                            label = { Text(stringResource(R.string.venue_none)) }
                        )
                        VenueType.entries.forEach { venue ->
                            FilterChip(
                                selected = uiState.venueType == venue,
                                onClick = { viewModel.onVenueTypeChange(venue) },
                                label = { Text(venue.localizedLabel()) },
                                leadingIcon = { Icon(venue.icon, contentDescription = null, modifier = Modifier.size(18.dp)) }
                            )
                        }
                    }
                }

                // Rating Card
                Surface(
                    color = MaterialTheme.colorScheme.surfaceVariant,
                    shape = RoundedCornerShape(24.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier.padding(20.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(stringResource(R.string.add_field_rating), fontWeight = FontWeight.Medium)
                            if (uiState.rating == 0) {
                                Text(
                                    stringResource(R.string.add_rating_optional),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            repeat(5) { index ->
                                Icon(
                                    imageVector = if (index < uiState.rating) Icons.Default.Star else Icons.Default.StarOutline,
                                    contentDescription = null,
                                    tint = if (index < uiState.rating) cz.turbajzz.loocation.ui.theme.LooStarYellow else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.4f),
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clickable { viewModel.onRatingChange(index + 1) }
                                )
                            }
                        }
                    }
                }

                // Toggles Section
                Card(
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant),
                    shape = RoundedCornerShape(24.dp)
                ) {
                    Column(modifier = Modifier.padding(8.dp)) {
                        ToggleRow(
                            label = stringResource(R.string.search_filter_free),
                            checked = uiState.isFree,
                            onCheckedChange = { viewModel.onIsFreeChange(it) }
                        )
                        
                        if (!uiState.isFree) {
                                val spec = CurrencyConfig.specOf(uiState.currency)
                                Column(
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        Text(
                                            text = if (uiState.price <= 0.0) stringResource(R.string.price_free)
                                                   else formatAddPrice(uiState.price.toFloat(), uiState.currency),
                                            style = MaterialTheme.typography.bodyLarge,
                                            fontWeight = FontWeight.Bold,
                                            color = if (uiState.price <= 0.0) MaterialTheme.colorScheme.primary
                                                    else MaterialTheme.colorScheme.onSurface,
                                            modifier = Modifier.weight(1f)
                                        )

                                        var currencyExpanded by remember { mutableStateOf(false) }
                                        Box {
                                            Text(
                                                uiState.currency,
                                                fontWeight = FontWeight.Bold,
                                                color = MaterialTheme.colorScheme.primary,
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(8.dp))
                                                    .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.1f))
                                                    .clickable { currencyExpanded = true }
                                                    .padding(horizontal = 12.dp, vertical = 8.dp)
                                            )
                                            DropdownMenu(
                                                expanded = currencyExpanded,
                                                onDismissRequest = { currencyExpanded = false },
                                                modifier = Modifier.background(MaterialTheme.colorScheme.surface)
                                            ) {
                                                CurrencyConfig.availableCurrencies().forEach { s ->
                                                    DropdownMenuItem(
                                                        text = { Text(s.code, color = MaterialTheme.colorScheme.onSurface) },
                                                        onClick = {
                                                            viewModel.onCurrencyChange(s.code)
                                                            viewModel.onPriceChange(
                                                                CurrencyConfig.snap(uiState.price.toFloat(), s).toDouble()
                                                            )
                                                            currencyExpanded = false
                                                        }
                                                    )
                                                }
                                            }
                                        }
                                    }
                                    Slider(
                                        value = uiState.price.toFloat().coerceIn(0f, spec.maxPrice),
                                        onValueChange = {
                                            viewModel.onPriceChange(CurrencyConfig.snap(it, spec).toDouble())
                                        },
                                        valueRange = 0f..spec.maxPrice,
                                        steps = (spec.maxPrice / spec.step).toInt() - 1,
                                        modifier = Modifier.fillMaxWidth()
                                    )
                                }
                        }

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        ToggleRow(
                            label = stringResource(R.string.add_field_hours_known),
                            checked = uiState.hasOpeningHours,
                            onCheckedChange = { viewModel.onHasOpeningHoursChange(it) }
                        )

                        if (!uiState.hasOpeningHours) {
                            Text(
                                text = stringResource(R.string.add_field_hours_unknown_hint),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)
                            )
                        }

                        if (uiState.hasOpeningHours) {
                            Row(
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(16.dp)
                            ) {
                                TextField(
                                    value = uiState.openFrom,
                                    onValueChange = { viewModel.onOpenFromChange(it) },
                                    label = { Text(stringResource(R.string.add_field_hours_from)) },
                                    placeholder = { Text("08:00") },
                                    modifier = Modifier.weight(1f),
                                    colors = TextFieldDefaults.colors(
                                        focusedContainerColor = Color.Transparent,
                                        unfocusedContainerColor = Color.Transparent,
                                        disabledContainerColor = Color.Transparent,
                                        focusedIndicatorColor = MaterialTheme.colorScheme.primary,
                                    ),
                                    singleLine = true
                                )
                                TextField(
                                    value = uiState.openTo,
                                    onValueChange = { viewModel.onOpenToChange(it) },
                                    label = { Text(stringResource(R.string.add_field_hours_to)) },
                                    placeholder = { Text("22:00") },
                                    modifier = Modifier.weight(1f),
                                    colors = TextFieldDefaults.colors(
                                        focusedContainerColor = Color.Transparent,
                                        unfocusedContainerColor = Color.Transparent,
                                        disabledContainerColor = Color.Transparent,
                                        focusedIndicatorColor = MaterialTheme.colorScheme.primary,
                                    ),
                                    singleLine = true
                                )
                            }

                            ToggleRow(
                                label = stringResource(R.string.weekend_hours_different),
                                checked = uiState.hasDifferentWeekendHours,
                                onCheckedChange = { viewModel.onHasDifferentWeekendHoursChange(it) }
                            )

                            if (uiState.hasDifferentWeekendHours) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(16.dp)
                                ) {
                                    TextField(
                                        value = uiState.openFromWeekend,
                                        onValueChange = { viewModel.onOpenFromWeekendChange(it) },
                                        label = { Text(stringResource(R.string.add_field_hours_from) + " (*)") },
                                        placeholder = { Text("08:00") },
                                        modifier = Modifier.weight(1f),
                                        colors = TextFieldDefaults.colors(
                                            focusedContainerColor = Color.Transparent,
                                            unfocusedContainerColor = Color.Transparent,
                                            disabledContainerColor = Color.Transparent,
                                            focusedIndicatorColor = MaterialTheme.colorScheme.primary,
                                        ),
                                        singleLine = true
                                    )
                                    TextField(
                                        value = uiState.openToWeekend,
                                        onValueChange = { viewModel.onOpenToWeekendChange(it) },
                                        label = { Text(stringResource(R.string.add_field_hours_to) + " (*)") },
                                        placeholder = { Text("22:00") },
                                        modifier = Modifier.weight(1f),
                                        colors = TextFieldDefaults.colors(
                                            focusedContainerColor = Color.Transparent,
                                            unfocusedContainerColor = Color.Transparent,
                                            disabledContainerColor = Color.Transparent,
                                            focusedIndicatorColor = MaterialTheme.colorScheme.primary,
                                        ),
                                        singleLine = true
                                    )
                                }
                            }
                        }

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        ToggleRow(
                            label = stringResource(R.string.add_field_women),
                            checked = uiState.isWomenFriendly,
                            onCheckedChange = { viewModel.onWomenFriendlyChange(it) },
                            description = stringResource(R.string.add_field_women_desc)
                        )

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        ToggleRow(
                            label = stringResource(R.string.add_field_handicap),
                            checked = uiState.isHandicapFriendly,
                            onCheckedChange = { viewModel.onHandicapFriendlyChange(it) },
                            description = stringResource(R.string.add_field_handicap_desc)
                        )

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        // Features & Amenities
                        Text(
                            stringResource(R.string.features_and_amenities),
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.padding(16.dp)
                        )

                        // Restroom Style
                        Text(
                            stringResource(R.string.toilet_style),
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.padding(horizontal = 16.dp)
                        )
                        
                        Row(
                            modifier = Modifier
                                .padding(horizontal = 16.dp, vertical = 8.dp)
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            cz.turbajzz.loocation.models.ToiletStyle.entries.forEach { style ->
                                FilterChip(
                                    selected = uiState.toiletStyle == style,
                                    onClick = { viewModel.onToiletStyleChange(style) },
                                    label = { Text(when(style) {
                                        cz.turbajzz.loocation.models.ToiletStyle.SEATED -> stringResource(R.string.style_seated)
                                        cz.turbajzz.loocation.models.ToiletStyle.SQUAT -> stringResource(R.string.style_squat)
                                        cz.turbajzz.loocation.models.ToiletStyle.BOTH -> stringResource(R.string.style_both)
                                    }) }
                                )
                            }
                        }

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        // Amenities
                        Text(
                            stringResource(R.string.amenities),
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp)
                        )
                        
                        Row(
                            modifier = Modifier
                                .padding(horizontal = 16.dp, vertical = 8.dp)
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            FilterChip(
                                selected = uiState.hasBidet,
                                onClick = { viewModel.onHasBidetChange(!uiState.hasBidet) },
                                label = { Text(stringResource(R.string.amenity_bidet)) }
                            )
                            FilterChip(
                                selected = uiState.hasSink,
                                onClick = { viewModel.onHasSinkChange(!uiState.hasSink) },
                                label = { Text(stringResource(R.string.amenity_sink)) }
                            )
                        }

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        Text(
                            stringResource(R.string.accessibility),
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp)
                        )
                        
                        Row(
                            modifier = Modifier
                                .padding(horizontal = 16.dp, vertical = 8.dp)
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            FilterChip(
                                selected = uiState.wheelchair,
                                onClick = { viewModel.onWheelchairChange(!uiState.wheelchair) },
                                label = { Text(stringResource(R.string.access_wheelchair)) }
                            )
                            FilterChip(
                                selected = uiState.eurokey,
                                onClick = { viewModel.onEurokeyChange(!uiState.eurokey) },
                                label = { Text(stringResource(R.string.access_eurokey)) }
                            )
                            FilterChip(
                                selected = uiState.babyChanging,
                                onClick = { viewModel.onBabyChangingChange(!uiState.babyChanging) },
                                label = { Text(stringResource(R.string.access_baby)) }
                            )
                        }

                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)

                        Text(
                            stringResource(R.string.medical_special),
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp)
                        )

                        Row(
                            modifier = Modifier
                                .padding(horizontal = 16.dp, vertical = 8.dp)
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            FilterChip(
                                selected = uiState.changingPlaces,
                                onClick = { viewModel.onChangingPlacesChange(!uiState.changingPlaces) },
                                label = { Text(stringResource(R.string.feature_changing_places)) }
                            )
                            FilterChip(
                                selected = uiState.ostomyFriendly,
                                onClick = { viewModel.onOstomyFriendlyChange(!uiState.ostomyFriendly) },
                                label = { Text(stringResource(R.string.feature_ostomy)) }
                            )
                            FilterChip(
                                selected = uiState.sympathetic,
                                onClick = { viewModel.onSympatheticChange(!uiState.sympathetic) },
                                label = { Text(stringResource(R.string.feature_sympathetic)) }
                            )
                        }
                    }
                }

                ModernTextField(
                    value = uiState.note,
                    onValueChange = { viewModel.onNoteChange(it) },
                    label = stringResource(R.string.add_field_note),
                    placeholder = stringResource(R.string.add_field_note_placeholder),
                    minLines = 4
                )

                Button(
                    onClick = { 
                        user?.let { 
                            viewModel.saveRestroom(
                                userId = it.id, 
                                userName = it.userMetadata?.name ?: it.email?.split("@")?.firstOrNull()
                            ) 
                        }
                    },
                    enabled = uiState.selectedLocation != null && !uiState.isSaving,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(64.dp),
                    shape = RoundedCornerShape(32.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.primary,
                        disabledContainerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.2f)
                    )
                ) {
                    if (uiState.isSaving) {
                        CircularProgressIndicator(color = MaterialTheme.colorScheme.onPrimary, modifier = Modifier.size(22.dp), strokeWidth = 2.dp)
                    } else {
                        Text(stringResource(R.string.add_button_save), fontWeight = FontWeight.ExtraBold, style = MaterialTheme.typography.titleMedium)
                    }
                }

                cz.turbajzz.loocation.ui.components.LegalLinksText(
                    template = R.string.ugc_eula_footer,
                    style = MaterialTheme.typography.labelSmall,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().padding(top = 12.dp)
                )
            }
        }
    }
}

@Composable
fun ModernTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    readOnly: Boolean = false,
    trailingIcon: @Composable (() -> Unit)? = null,
    minLines: Int = 1
) {
    Column(modifier = modifier.fillMaxWidth()) {
        Text(
            text = label, 
            style = MaterialTheme.typography.labelMedium, 
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 8.dp, bottom = 8.dp)
        )
        TextField(
            value = value,
            onValueChange = onValueChange,
            placeholder = { Text(placeholder, color = MaterialTheme.colorScheme.onSurfaceVariant) },
            readOnly = readOnly,
            trailingIcon = trailingIcon,
            minLines = minLines,
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)),
            colors = TextFieldDefaults.colors(
                focusedContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                unfocusedContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent,
                disabledIndicatorColor = Color.Transparent,
                cursorColor = MaterialTheme.colorScheme.primary
            ),
            shape = RoundedCornerShape(24.dp)
        )
    }
}

@Composable
fun ToggleRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    description: String? = null
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(label, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
            if (description != null) {
                Text(description, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange
        )
    }
}

private fun formatAddPrice(value: Float, code: String): String =
    if (code == "JPY") "%.0f %s".format(value, code)
    else "%.2f %s".format(value, code)
