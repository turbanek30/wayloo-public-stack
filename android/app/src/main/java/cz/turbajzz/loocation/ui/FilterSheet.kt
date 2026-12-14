package cz.turbajzz.loocation.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Accessible
import androidx.compose.material.icons.filled.BabyChangingStation
import androidx.compose.material.icons.filled.Bed
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MedicalServices
import androidx.compose.material.icons.filled.MoneyOff
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Shower
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.VolunteerActivism
import androidx.compose.material.icons.filled.Wash
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.ToiletStyle
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.models.VenueType
import cz.turbajzz.loocation.ui.components.LooChip
import cz.turbajzz.loocation.ui.components.LooListDivider
import cz.turbajzz.loocation.ui.components.LooListGroup
import cz.turbajzz.loocation.ui.components.LooSectionHeader
import cz.turbajzz.loocation.ui.components.LooSwitchRow
import cz.turbajzz.loocation.ui.components.icon
import cz.turbajzz.loocation.ui.components.localizedLabel
import cz.turbajzz.loocation.viewmodel.MapViewModel
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun FilterSheet(
    viewModel: MapViewModel,
    isPro: Boolean = false,
    onShowPaywall: () -> Unit = {},
    onDismiss: () -> Unit
) {
    val uiState by viewModel.uiState.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val lockedHint = stringResource(R.string.pro_locked_hint)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = MaterialTheme.colorScheme.surface
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 24.dp, end = 12.dp, bottom = 4.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                stringResource(R.string.filters_title),
                style = MaterialTheme.typography.titleLarge,
                color = MaterialTheme.colorScheme.onSurface
            )
            TextButton(
                onClick = { viewModel.resetFilters() },
                enabled = uiState.activeFilterCount > 0
            ) {
                Text(stringResource(R.string.filters_reset))
            }
        }

        // The list is taller than most screens, so it scrolls; the Done button stays put.
        Column(
            modifier = Modifier
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(top = 8.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp)
        ) {
            LooListGroup {
                LooSwitchRow(
                    title = stringResource(R.string.filters_free_only),
                    subtitle = stringResource(R.string.filters_free_only_desc),
                    icon = Icons.Default.MoneyOff,
                    checked = uiState.filterIsFreeOnly,
                    onCheckedChange = { viewModel.toggleFreeOnly() }
                )
                LooListDivider()
                LooSwitchRow(
                    title = stringResource(R.string.filters_open_now),
                    subtitle = stringResource(R.string.filters_open_now_desc),
                    icon = Icons.Default.Schedule,
                    checked = uiState.filterOpenNowOnly,
                    onCheckedChange = { viewModel.toggleOpenNowOnly() }
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LooSectionHeader(stringResource(R.string.filters_type))
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    ToiletType.entries.forEach { type ->
                        LooChip(
                            label = type.localizedLabel(),
                            selected = uiState.filterSelectedTypes.contains(type),
                            onClick = { viewModel.toggleToiletType(type) },
                            leadingIcon = type.icon
                        )
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LooSectionHeader(stringResource(R.string.venue_section))
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    VenueType.entries.forEach { venue ->
                        LooChip(
                            label = venue.localizedLabel(),
                            selected = venue in uiState.filterVenueTypes,
                            onClick = { viewModel.toggleVenueType(venue) },
                            leadingIcon = venue.icon
                        )
                    }
                }
                Text(
                    stringResource(R.string.venue_filter_hint),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LockableHeader(
                    text = stringResource(R.string.toilet_style),
                    locked = !isPro,
                    lockedHint = lockedHint
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    LooChip(
                        label = stringResource(R.string.filter_all),
                        selected = uiState.filterToiletStyle == null,
                        onClick = { viewModel.setToiletStyle(null) }
                    )
                    ToiletStyle.entries.forEach { style ->
                        val label = when (style) {
                            ToiletStyle.SEATED -> stringResource(R.string.style_seated)
                            ToiletStyle.SQUAT -> stringResource(R.string.style_squat)
                            ToiletStyle.BOTH -> stringResource(R.string.style_both)
                        }
                        LooChip(
                            label = label,
                            selected = uiState.filterToiletStyle == style,
                            onClick = {
                                if (!isPro) onShowPaywall()
                                else viewModel.setToiletStyle(style)
                            }
                        )
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LooSectionHeader(stringResource(R.string.features_and_amenities))
                LooListGroup {
                    LooSwitchRow(
                        title = stringResource(R.string.access_wheelchair),
                        subtitle = stringResource(R.string.filters_wheelchair_desc),
                        icon = Icons.Default.Accessible,
                        checked = uiState.filterAccessibleOnly,
                        onCheckedChange = { viewModel.toggleAccessibleOnly() }
                    )
                    LooListDivider()
                    LooSwitchRow(
                        title = stringResource(R.string.access_eurokey),
                        subtitle = stringResource(R.string.filters_eurokey_desc),
                        icon = Icons.Default.Key,
                        checked = uiState.filterEurokeyOnly,
                        onCheckedChange = { viewModel.toggleEurokeyOnly() }
                    )
                    LooListDivider()
                    LooSwitchRow(
                        title = stringResource(R.string.access_baby),
                        subtitle = stringResource(R.string.filters_baby_desc),
                        icon = Icons.Default.BabyChangingStation,
                        checked = uiState.filterBabyOnly,
                        onCheckedChange = { viewModel.toggleBabyOnly() }
                    )
                    LooListDivider()
                    LooSwitchRow(
                        title = stringResource(R.string.amenity_bidet),
                        subtitle = stringResource(R.string.filters_bidet_desc),
                        icon = Icons.Default.Shower,
                        checked = uiState.filterBidetOnly,
                        onCheckedChange = { viewModel.toggleBidetOnly() }
                    )
                    LooListDivider()
                    LooSwitchRow(
                        title = stringResource(R.string.amenity_sink),
                        subtitle = stringResource(R.string.filters_sink_desc),
                        icon = Icons.Default.Wash,
                        checked = uiState.filterSinkOnly,
                        onCheckedChange = { viewModel.toggleSinkOnly() }
                    )
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LooSectionHeader(stringResource(R.string.filters_medical_section))
                LooListGroup {
                    LooSwitchRow(
                        title = stringResource(R.string.feature_changing_places),
                        subtitle = stringResource(R.string.filters_changing_places_desc),
                        icon = Icons.Default.Bed,
                        checked = uiState.filterChangingPlacesOnly,
                        onCheckedChange = { viewModel.toggleChangingPlacesOnly() }
                    )
                    LooListDivider()
                    LooSwitchRow(
                        title = stringResource(R.string.feature_ostomy),
                        subtitle = stringResource(R.string.filters_ostomy_desc),
                        icon = Icons.Default.MedicalServices,
                        checked = uiState.filterOstomyFriendlyOnly,
                        onCheckedChange = { viewModel.toggleOstomyFriendlyOnly() }
                    )
                    LooListDivider()
                    LooSwitchRow(
                        title = stringResource(R.string.feature_sympathetic),
                        subtitle = stringResource(R.string.filters_sympathetic_desc),
                        icon = Icons.Default.VolunteerActivism,
                        checked = uiState.filterSympatheticOnly,
                        onCheckedChange = {
                            if (!isPro) onShowPaywall()
                            else viewModel.toggleSympatheticOnly()
                        },
                        locked = !isPro,
                        lockedDescription = lockedHint
                    )
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LockableHeader(
                    text = stringResource(R.string.filters_min_rating),
                    locked = !isPro,
                    lockedHint = lockedHint
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    (1..5).forEach { rating ->
                        LooChip(
                            label = when (rating) {
                                1 -> stringResource(R.string.filters_any)
                                5 -> "5"
                                else -> "$rating+"
                            },
                            selected = uiState.filterMinimumRating == rating,
                            onClick = {
                                if (rating > 1 && !isPro) onShowPaywall()
                                else viewModel.setMinimumRating(rating)
                            },
                            leadingIcon = if (rating > 1) Icons.Default.Star else null
                        )
                    }
                }
            }
        }

        Button(
            onClick = {
                scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() }
            },
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 12.dp)
                .height(52.dp),
            shape = CircleShape
        ) {
            Text(stringResource(R.string.nav_done), style = MaterialTheme.typography.titleMedium)
        }
    }
}

@Composable
private fun LockableHeader(text: String, locked: Boolean, lockedHint: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        LooSectionHeader(text)
        if (locked) {
            Icon(
                Icons.Default.Lock,
                contentDescription = lockedHint,
                tint = MaterialTheme.colorScheme.secondary,
                modifier = Modifier.size(14.dp)
            )
        }
    }
}
