package cz.turbajzz.loocation.map

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import org.maplibre.android.offline.OfflineManager
import org.maplibre.android.offline.OfflineRegion
import org.maplibre.android.offline.OfflineRegionError
import org.maplibre.android.offline.OfflineRegionStatus
import org.maplibre.android.offline.OfflineTilePyramidRegionDefinition
import org.maplibre.android.geometry.LatLngBounds
import kotlin.coroutines.resume

data class OfflineRegionInfo(
    val region: OfflineRegion,
    val name: String
)

object OfflineMapManager {

    private val _downloadProgress = MutableStateFlow<Map<Long, Float>>(emptyMap())
    val downloadProgress: StateFlow<Map<Long, Float>> = _downloadProgress.asStateFlow()

    private val _downloadedRegions = MutableStateFlow<List<OfflineRegionInfo>>(emptyList())
    val downloadedRegions: StateFlow<List<OfflineRegionInfo>> = _downloadedRegions.asStateFlow()

    suspend fun refreshDownloadedRegions(context: Context) {
        val manager = OfflineManager.getInstance(context)
        val regions = suspendCancellableCoroutine<Array<OfflineRegion>> { cont ->
            manager.listOfflineRegions(object : OfflineManager.ListOfflineRegionsCallback {
                override fun onList(offlineRegions: Array<OfflineRegion>?) {
                    cont.resume(offlineRegions ?: emptyArray())
                }
                override fun onError(error: String) {
                    cont.resume(emptyArray())
                }
            })
        }
        _downloadedRegions.value = regions.map { region ->
            val name = region.metadata?.toString(Charsets.UTF_8) ?: "Region ${region.id}"
            OfflineRegionInfo(region, name)
        }
    }

    fun downloadRegion(
        context: Context,
        name: String,
        bounds: LatLngBounds,
        styleUrl: String,
        maxZoom: Double,
        onProgress: (Float) -> Unit,
        onComplete: () -> Unit,
        onError: (String) -> Unit
    ) {
        val manager = OfflineManager.getInstance(context)
        val pixelRatio = context.resources.displayMetrics.density
        val definition = OfflineTilePyramidRegionDefinition(
            styleUrl,
            bounds,
            2.0,
            maxZoom,
            pixelRatio
        )
        val metadata = name.toByteArray(Charsets.UTF_8)

        manager.createOfflineRegion(definition, metadata, object : OfflineManager.CreateOfflineRegionCallback {
            override fun onCreate(offlineRegion: OfflineRegion) {
                offlineRegion.setObserver(object : OfflineRegion.OfflineRegionObserver {
                    override fun onStatusChanged(status: OfflineRegionStatus) {
                        val progress = if (status.requiredResourceCount > 0) {
                            status.completedResourceCount.toFloat() / status.requiredResourceCount.toFloat()
                        } else 0f
                        _downloadProgress.value = _downloadProgress.value + (offlineRegion.id to progress)
                        onProgress(progress)
                        if (status.isComplete) {
                            offlineRegion.setDownloadState(OfflineRegion.STATE_INACTIVE)
                            _downloadProgress.value = _downloadProgress.value - offlineRegion.id
                            refreshAndComplete(context, onComplete)
                        }
                    }
                    override fun onError(error: OfflineRegionError) {
                        offlineRegion.setDownloadState(OfflineRegion.STATE_INACTIVE)
                        _downloadProgress.value = _downloadProgress.value - offlineRegion.id
                        onError(error.message ?: "Download failed")
                    }
                    override fun mapboxTileCountLimitExceeded(limit: Long) {
                        offlineRegion.setDownloadState(OfflineRegion.STATE_INACTIVE)
                        onError("Tile count limit exceeded")
                    }
                })
                offlineRegion.setDownloadState(OfflineRegion.STATE_ACTIVE)
            }
            override fun onError(error: String) {
                onError(error)
            }
        })
    }

    fun deleteRegion(
        context: Context,
        region: OfflineRegion,
        onComplete: () -> Unit,
        onError: (String) -> Unit
    ) {
        region.delete(object : OfflineRegion.OfflineRegionDeleteCallback {
            override fun onDelete() {
                refreshAndComplete(context, onComplete)
            }
            override fun onError(error: String) {
                onError(error)
            }
        })
    }

    fun getTotalSizeBytes(context: Context, callback: (Long) -> Unit) {
        val manager = OfflineManager.getInstance(context)
        manager.listOfflineRegions(object : OfflineManager.ListOfflineRegionsCallback {
            override fun onList(offlineRegions: Array<OfflineRegion>?) {
                if (offlineRegions.isNullOrEmpty()) {
                    callback(0L)
                    return
                }
                var remaining = offlineRegions.size
                var totalBytes = 0L
                offlineRegions.forEach { region ->
                    region.getStatus(object : OfflineRegion.OfflineRegionStatusCallback {
                        override fun onStatus(status: OfflineRegionStatus?) {
                            synchronized(this) {
                                totalBytes += status?.completedResourceSize ?: 0L
                                remaining--
                                if (remaining == 0) callback(totalBytes)
                            }
                        }
                        override fun onError(error: String?) {
                            synchronized(this) {
                                remaining--
                                if (remaining == 0) callback(totalBytes)
                            }
                        }
                    })
                }
            }
            override fun onError(error: String) {
                callback(0L)
            }
        })
    }

    private fun refreshAndComplete(context: Context, onComplete: () -> Unit) {
        val manager = OfflineManager.getInstance(context)
        manager.listOfflineRegions(object : OfflineManager.ListOfflineRegionsCallback {
            override fun onList(offlineRegions: Array<OfflineRegion>?) {
                _downloadedRegions.value = (offlineRegions ?: emptyArray()).map { region ->
                    val name = region.metadata?.toString(Charsets.UTF_8) ?: "Region ${region.id}"
                    OfflineRegionInfo(region, name)
                }
                onComplete()
            }
            override fun onError(error: String) {
                onComplete()
            }
        })
    }
}
