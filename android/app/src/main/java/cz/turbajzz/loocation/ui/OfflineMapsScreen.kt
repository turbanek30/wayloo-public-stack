package cz.turbajzz.loocation.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.map.AndroidMapConfiguration
import cz.turbajzz.loocation.map.OfflineMapManager
import cz.turbajzz.loocation.map.OfflineRegionInfo
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds

data class PredefinedRegion(
    val name: String,
    val bounds: LatLngBounds,
    val maxZoom: Double = 14.0
)

private val PREDEFINED_REGIONS = listOf(
    PredefinedRegion("Czech Republic", LatLngBounds.from(51.06, 18.87, 48.55, 12.09)),
    PredefinedRegion("Slovakia", LatLngBounds.from(49.61, 22.57, 47.73, 16.83)),
    PredefinedRegion("Austria", LatLngBounds.from(49.02, 17.16, 46.37, 9.53)),
    PredefinedRegion("Germany", LatLngBounds.from(55.06, 15.04, 47.27, 5.87)),
    PredefinedRegion("Poland", LatLngBounds.from(54.84, 24.15, 49.00, 14.12)),
    PredefinedRegion("Prague", LatLngBounds.from(50.18, 14.71, 49.94, 14.22), 16.0),
    PredefinedRegion("Vienna", LatLngBounds.from(48.32, 16.58, 48.12, 16.18), 16.0),
    PredefinedRegion("Berlin", LatLngBounds.from(52.68, 13.76, 52.34, 13.09), 16.0),
    PredefinedRegion("Warsaw", LatLngBounds.from(52.37, 21.27, 52.10, 20.85), 16.0),
    PredefinedRegion("Bratislava", LatLngBounds.from(48.24, 17.22, 48.07, 16.99), 16.0),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OfflineMapsScreen(isPro: Boolean, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val downloadedRegions by OfflineMapManager.downloadedRegions.collectAsState()
    val downloadProgress by OfflineMapManager.downloadProgress.collectAsState()
    var searchQuery by remember { mutableStateOf("") }
    var totalSizeText by remember { mutableStateOf("") }
    val isDark = androidx.compose.foundation.isSystemInDarkTheme()
    val styleUrl = remember(isPro, isDark) { AndroidMapConfiguration.styleUri(isPro, isDark) }

    LaunchedEffect(Unit) {
        OfflineMapManager.refreshDownloadedRegions(context)
    }

    LaunchedEffect(downloadedRegions) {
        OfflineMapManager.getTotalSizeBytes(context) { bytes ->
            totalSizeText = formatBytes(bytes)
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        dragHandle = { BottomSheetDefaults.DragHandle() }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 40.dp)
        ) {
            Text(
                stringResource(R.string.offline_maps_title),
                style = MaterialTheme.typography.headlineMedium,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
            )

            if (totalSizeText.isNotEmpty()) {
                Text(
                    stringResource(R.string.offline_maps_total_size, totalSizeText),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 8.dp)
                )
            }

            Spacer(Modifier.height(8.dp))

            OutlinedTextField(
                value = searchQuery,
                onValueChange = { searchQuery = it },
                placeholder = { Text(stringResource(R.string.offline_maps_search)) },
                singleLine = true,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp),
                shape = MaterialTheme.shapes.medium
            )

            Spacer(Modifier.height(12.dp))

            val filteredRegions = remember(searchQuery) {
                PREDEFINED_REGIONS.filter {
                    searchQuery.isBlank() || it.name.contains(searchQuery, ignoreCase = true)
                }
            }

            LazyColumn(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.weight(1f, fill = false)
            ) {
                items(filteredRegions) { region ->
                    val matchingRegion = downloadedRegions.firstOrNull { it.name == region.name }
                    val isDownloaded = matchingRegion != null

                    RegionRow(
                        name = region.name,
                        isDownloaded = isDownloaded,
                        downloadingInfo = matchingRegion,
                        downloadProgress = downloadProgress,
                        onDownload = {
                            OfflineMapManager.downloadRegion(
                                context = context,
                                name = region.name,
                                bounds = region.bounds,
                                styleUrl = styleUrl,
                                maxZoom = region.maxZoom,
                                onProgress = {},
                                onComplete = {},
                                onError = {}
                            )
                        },
                        onDelete = { info ->
                            OfflineMapManager.deleteRegion(context, info.region, onComplete = {}, onError = {})
                        }
                    )
                }
            }
        }
    }
}

@Composable
private fun RegionRow(
    name: String,
    isDownloaded: Boolean,
    downloadingInfo: OfflineRegionInfo?,
    downloadProgress: Map<Long, Float>,
    onDownload: () -> Unit,
    onDelete: (OfflineRegionInfo) -> Unit
) {
    val inProgress = downloadingInfo != null && downloadProgress.containsKey(downloadingInfo.region.id)
    val progress = if (inProgress) downloadProgress[downloadingInfo!!.region.id] ?: 0f else 0f

    Surface(
        shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surfaceVariant,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    name,
                    style = MaterialTheme.typography.titleMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.weight(1f)
                )
                if (isDownloaded && downloadingInfo != null && !inProgress) {
                    IconButton(
                        onClick = { onDelete(downloadingInfo) },
                        modifier = Modifier.size(36.dp)
                    ) {
                        Icon(
                            Icons.Default.Delete,
                            contentDescription = stringResource(R.string.offline_maps_delete),
                            tint = MaterialTheme.colorScheme.error,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                } else if (inProgress) {
                    Text(
                        stringResource(R.string.offline_maps_downloading),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary
                    )
                } else {
                    IconButton(
                        onClick = onDownload,
                        modifier = Modifier.size(36.dp)
                    ) {
                        Icon(
                            Icons.Default.Download,
                            contentDescription = stringResource(R.string.offline_maps_download),
                            tint = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }
            }
            if (isDownloaded && !inProgress) {
                Text(
                    stringResource(R.string.offline_maps_downloaded),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary.copy(alpha = 0.7f)
                )
            }
            if (inProgress) {
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(
                    progress = { progress },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

private fun formatBytes(bytes: Long): String {
    return when {
        bytes < 1024 -> "$bytes B"
        bytes < 1024 * 1024 -> "${"%.1f".format(bytes / 1024.0)} KB"
        bytes < 1024 * 1024 * 1024 -> "${"%.1f".format(bytes / (1024.0 * 1024))} MB"
        else -> "${"%.2f".format(bytes / (1024.0 * 1024 * 1024))} GB"
    }
}
