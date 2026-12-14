package cz.turbajzz.loocation.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Accessible
import androidx.compose.material.icons.filled.BabyChangingStation
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MoneyOff
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SearchOff
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Wc
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.telemetrydeck.sdk.TelemetryDeck
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.ToiletDTO
import cz.turbajzz.loocation.models.VenueType
import cz.turbajzz.loocation.ui.components.LooChip
import cz.turbajzz.loocation.ui.components.LooEmptyState
import cz.turbajzz.loocation.ui.components.ToiletTypeBadge
import cz.turbajzz.loocation.ui.components.icon
import cz.turbajzz.loocation.ui.components.localizedLabel
import cz.turbajzz.loocation.ui.theme.LooStarYellow
import cz.turbajzz.loocation.utils.Analytics
import cz.turbajzz.loocation.viewmodel.MapViewModel
import org.maplibre.android.geometry.LatLng
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchScreen(
    onNavigateBack: () -> Unit,
    onSelectToilet: (ToiletDTO) -> Unit,
    viewModel: MapViewModel = viewModel()
) {
    val uiState by viewModel.uiState.collectAsState()

    LaunchedEffect(Unit) {
        TelemetryDeck.signal(Analytics.SEARCH_STARTED)
    }

    // Search runs on the server; while this screen is open, filter chips re-query it.
    DisposableEffect(viewModel) {
        viewModel.onSearchOpened()
        onDispose { viewModel.onSearchClosed() }
    }

    LaunchedEffect(uiState.searchResults.size) {
        if (uiState.searchResults.isNotEmpty()) {
            TelemetryDeck.signal(
                Analytics.SEARCH_RESULTS_SHOWN,
                mapOf("resultCount" to uiState.searchResults.size.toString())
            )
        }
    }

    val focusRequester = remember { FocusRequester() }
    val keyboardController = LocalSoftwareKeyboardController.current

    // Opening Search means the user wants to type.
    LaunchedEffect(Unit) {
        focusRequester.requestFocus()
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .statusBarsPadding()
    ) {
        // Search header — back + text field on a single row
        Row(
            modifier = Modifier
                .padding(start = 4.dp, end = 16.dp, top = 8.dp, bottom = 8.dp)
                .fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onNavigateBack) {
                Icon(
                    Icons.AutoMirrored.Filled.ArrowBack,
                    contentDescription = stringResource(R.string.nav_back),
                    tint = MaterialTheme.colorScheme.onSurface
                )
            }

            Surface(
                modifier = Modifier
                    .weight(1f)
                    .height(56.dp),
                shape = CircleShape,
                color = MaterialTheme.colorScheme.surface,
                shadowElevation = 2.dp
            ) {
                TextField(
                    value = uiState.searchQuery,
                    onValueChange = { viewModel.setSearchQuery(it) },
                    modifier = Modifier
                        .fillMaxSize()
                        .focusRequester(focusRequester),
                    placeholder = {
                        Text(
                            stringResource(R.string.search_placeholder),
                            style = MaterialTheme.typography.bodyLarge,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    },
                    leadingIcon = {
                        Icon(
                            Icons.Default.Search,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                    trailingIcon = {
                        if (uiState.searchQuery.isNotEmpty()) {
                            IconButton(onClick = { viewModel.setSearchQuery("") }) {
                                Icon(
                                    Icons.Default.Close,
                                    contentDescription = stringResource(android.R.string.cancel),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    },
                    textStyle = MaterialTheme.typography.bodyLarge,
                    colors = TextFieldDefaults.colors(
                        focusedContainerColor = Color.Transparent,
                        unfocusedContainerColor = Color.Transparent,
                        focusedIndicatorColor = Color.Transparent,
                        unfocusedIndicatorColor = Color.Transparent,
                        disabledIndicatorColor = Color.Transparent
                    ),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { keyboardController?.hide() }),
                    singleLine = true
                )
            }
        }

        // Filter chip row
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            val isAll = !uiState.filterIsFreeOnly &&
                !uiState.filterAccessibleOnly &&
                !uiState.filterEurokeyOnly &&
                !uiState.filterBabyOnly &&
                !uiState.filterBidetOnly &&
                !uiState.filterSinkOnly &&
                !uiState.filterChangingPlacesOnly &&
                !uiState.filterOstomyFriendlyOnly &&
                !uiState.filterSympatheticOnly &&
                !uiState.filterOpenNowOnly &&
                uiState.filterMinimumRating <= 1 &&
                uiState.filterToiletStyle == null &&
                uiState.filterVenueTypes.isEmpty() &&
                uiState.filterSelectedTypes.size == cz.turbajzz.loocation.models.ToiletType.entries.size

            LooChip(
                label = stringResource(R.string.filter_all),
                selected = isAll,
                onClick = { viewModel.resetFilters() }
            )
            LooChip(
                label = stringResource(R.string.search_filter_free),
                selected = uiState.filterIsFreeOnly,
                onClick = { viewModel.toggleFreeOnly() },
                leadingIcon = Icons.Default.MoneyOff
            )
            LooChip(
                label = stringResource(R.string.access_wheelchair),
                selected = uiState.filterAccessibleOnly,
                onClick = { viewModel.toggleAccessibleOnly() },
                leadingIcon = Icons.Default.Accessible
            )
            LooChip(
                label = stringResource(R.string.access_baby),
                selected = uiState.filterBabyOnly,
                onClick = { viewModel.toggleBabyOnly() },
                leadingIcon = Icons.Default.BabyChangingStation
            )
            VenueType.entries.forEach { venue ->
                LooChip(
                    label = venue.localizedLabel(),
                    selected = venue in uiState.filterVenueTypes,
                    onClick = { viewModel.toggleVenueType(venue) },
                    leadingIcon = venue.icon
                )
            }
        }

        // Results
        when {
            uiState.searchResults.isEmpty() && uiState.isSearching -> {
                Box(
                    modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
                    contentAlignment = Alignment.Center
                ) {
                    CircularProgressIndicator(color = MaterialTheme.colorScheme.primary)
                }
            }
            uiState.searchResults.isEmpty() && uiState.searchQuery.isNotEmpty() -> {
                LooEmptyState(
                    icon = Icons.Default.SearchOff,
                    title = stringResource(R.string.search_no_results, uiState.searchQuery)
                )
            }
            uiState.searchResults.isEmpty() -> {
                LooEmptyState(
                    icon = Icons.Default.Wc,
                    title = stringResource(R.string.search_empty_title),
                    message = stringResource(R.string.search_empty_message)
                )
            }
            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    // The bottom inset keeps the last row clear of the floating nav bar.
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 104.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    items(uiState.searchResults, key = { it.id }) { toilet ->
                        SearchResultItem(
                            toilet = toilet,
                            userLocation = uiState.userLocation,
                            onClick = { onSelectToilet(toilet) }
                        )
                    }
                }
            }
        }
    }
}

@Composable
fun SearchResultItem(
    toilet: ToiletDTO,
    userLocation: LatLng?,
    onClick: () -> Unit
) {
    val distanceText = remember(userLocation, toilet) {
        if (userLocation == null) null
        else {
            val results = FloatArray(1)
            android.location.Location.distanceBetween(
                userLocation.latitude, userLocation.longitude,
                toilet.lat, toilet.lng,
                results
            )
            val distance = results[0]
            if (distance < 1000) "${distance.toInt()} m"
            else String.format(Locale.US, "%.1f km", distance / 1000f)
        }
    }

    val isFree = toilet.price == "0" || toilet.price?.lowercase() == "free"

    Card(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        Row(
            modifier = Modifier
                .padding(horizontal = 14.dp, vertical = 12.dp)
                .fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            ToiletTypeBadge(type = toilet.type, size = 44.dp, venue = toilet.venueType)

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = toilet.name,
                    style = MaterialTheme.typography.titleMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                val details = listOfNotNull(
                    toilet.venueType?.localizedLabel(),
                    toilet.type.localizedLabel(),
                    distanceText?.let { stringResource(R.string.search_away, it) }
                ).joinToString(" · ")
                Text(
                    text = details,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }

            Column(horizontalAlignment = Alignment.End) {
                if (toilet.avgRating != null) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            Icons.Default.Star,
                            contentDescription = null,
                            tint = LooStarYellow,
                            modifier = Modifier.size(16.dp)
                        )
                        Spacer(Modifier.width(4.dp))
                        Text(
                            text = String.format(Locale.US, "%.1f", toilet.avgRating),
                            style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                    }
                }
                Text(
                    text = if (isFree) stringResource(R.string.search_filter_free) else toilet.price ?: "—",
                    style = MaterialTheme.typography.labelLarge,
                    color = if (isFree) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}
