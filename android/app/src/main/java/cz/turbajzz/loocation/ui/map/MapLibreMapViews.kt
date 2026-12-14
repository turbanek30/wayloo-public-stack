package cz.turbajzz.loocation.ui.map

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.RectF
import android.os.Bundle
import android.view.MotionEvent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.material3.Icon
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.VectorGroup
import androidx.compose.ui.graphics.vector.VectorPath
import androidx.compose.ui.graphics.vector.toPath
import androidx.core.graphics.createBitmap
import androidx.core.graphics.toColorInt
import androidx.core.graphics.withSave
import cz.turbajzz.loocation.ui.components.icon
import kotlin.math.roundToInt
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import cz.turbajzz.loocation.map.AndroidMapConfiguration
import cz.turbajzz.loocation.models.MapFeature
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.models.VenueType
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.PropertyFactory.iconAllowOverlap
import org.maplibre.android.style.layers.PropertyFactory.iconIgnorePlacement
import org.maplibre.android.style.layers.PropertyFactory.iconImage
import org.maplibre.android.style.layers.PropertyFactory.iconSize
import org.maplibre.android.style.layers.PropertyFactory.circleColor
import org.maplibre.android.style.layers.PropertyFactory.circleRadius
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeColor
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeWidth
import org.maplibre.android.style.layers.PropertyFactory.textAllowOverlap
import org.maplibre.android.style.layers.PropertyFactory.textColor
import org.maplibre.android.style.layers.PropertyFactory.textField
import org.maplibre.android.style.layers.PropertyFactory.textFont
import org.maplibre.android.style.layers.PropertyFactory.textIgnorePlacement
import org.maplibre.android.style.layers.PropertyFactory.textSize
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.PropertyFactory.lineCap
import org.maplibre.android.style.layers.PropertyFactory.lineColor
import org.maplibre.android.style.layers.PropertyFactory.lineJoin
import org.maplibre.android.style.layers.PropertyFactory.lineOpacity
import org.maplibre.android.style.layers.PropertyFactory.lineWidth
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.LineString
import org.maplibre.geojson.Point


private const val MIN_ZOOM = 3.0
private const val MAX_ZOOM = 21.0

private const val TOILETS_SOURCE_ID = "toilets-source"
private const val CLUSTER_LAYER_ID = "clusters"

private const val TOILET_LAYER_ID = "toilet-icons"
private const val USER_LOCATION_SOURCE_ID = "user-location-source"
private const val USER_LOCATION_LAYER_ID = "user-location"
private const val USER_LOCATION_RING_LAYER_ID = "user-location-ring"

private const val ADD_MARKER_SOURCE_ID = "add-marker-source"
private const val ADD_MARKER_LAYER_ID = "add-marker-layer"
private const val ADD_MARKER_LABEL_LAYER_ID = "add-marker-label-layer"

private const val ROUTE_SOURCE_ID = "navigation-route-source"
private const val ROUTE_CASING_LAYER_ID = "navigation-route-casing"
private const val ROUTE_LAYER_ID = "navigation-route"

// Clusters come from the server (`/map/features`) and carry their size in
// `point_count`, the same property MapLibre's own clustering would set.
private val clusterFilter = Expression.has("point_count")
private val singlePointFilter = Expression.not(clusterFilter)

@Composable
fun ToiletsMapView(
    modifier: Modifier = Modifier,
    features: List<MapFeature>,
    userLocation: LatLng?,
    routeCoordinates: List<LatLng> = emptyList(),
    isPro: Boolean = false,
    initialCenter: LatLng,
    initialZoom: Double,
    onMapReady: (MapLibreMap) -> Unit,
    onCameraIdle: (LatLng, Double, LatLngBounds) -> Unit,
    onToiletSelected: (String) -> Unit,
) {
    val mapView = rememberMapViewWithLifecycle()
    val mapRef = remember { mutableStateOf<MapLibreMap?>(null) }
    val density = LocalDensity.current.density
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val darkTheme = isSystemInDarkTheme()
    val styleUri = AndroidMapConfiguration.styleUri(isPro = isPro, darkTheme = darkTheme)
    // The style callback runs later; it must apply the data current by then.
    val latestFeatures by rememberUpdatedState(features)
    val latestUserLocation by rememberUpdatedState(userLocation)
    val latestRoute by rememberUpdatedState(routeCoordinates)
    val applied = remember { AppliedMapData() }

    LaunchedEffect(mapView, context) {
        mapView.getMapAsync { map ->
            if (mapRef.value != null) return@getMapAsync
            map.uiSettings.isCompassEnabled = false
            map.uiSettings.isLogoEnabled = false
            map.uiSettings.isAttributionEnabled = true
            map.setMinZoomPreference(MIN_ZOOM)
            map.setMaxZoomPreference(MAX_ZOOM)
            map.cameraPosition = CameraPosition.Builder()
                .target(initialCenter)
                .zoom(initialZoom)
                .build()

            var cameraIdleJob: Job? = null
            map.addOnCameraIdleListener {
                val target = map.cameraPosition.target ?: initialCenter
                val zoom = map.cameraPosition.zoom
                val bounds = map.projection.visibleRegion.latLngBounds
                cameraIdleJob?.cancel()
                cameraIdleJob = lifecycleOwner.lifecycleScope.launch {
                    delay(150)
                    onCameraIdle(target, zoom, bounds)
                }
            }

            map.addOnMapClickListener { latLng ->
                handleToiletsMapClick(map, latLng, density, onToiletSelected)
            }

            mapRef.value = map
            onMapReady(map)
        }
    }

    LaunchedEffect(mapRef.value, styleUri, context) {
        val map = mapRef.value ?: return@LaunchedEffect
        map.setStyle(Style.Builder().fromUri(styleUri)) { style ->
            if (style.getLayer("building-3d") != null) {
                style.removeLayer("building-3d")
            }
            registerToiletMarkerImages(style, context)
            ensureToiletLayers(style)
            ensureUserLocationLayers(style)
            ensureRouteLayers(style)
            applied.features = latestFeatures
            applied.userLocation = latestUserLocation
            applied.route = latestRoute
            updateToiletSource(style, latestFeatures)
            updateUserLocationSource(style, latestUserLocation)
            updateRouteSource(style, latestRoute)
        }
    }

    // Push data changes into the loaded style without calling getMapAsync again. This
    // runs on every recomposition of the map screen, so only touch a source when its
    // data actually changed rather than re-uploading the same GeoJSON each time.
    AndroidView(
        modifier = modifier,
        factory = { mapView },
        update = {
            val map = mapRef.value ?: return@AndroidView
            val style = map.style?.takeIf { it.isFullyLoaded } ?: return@AndroidView
            if (applied.features !== features) {
                applied.features = features
                updateToiletSource(style, features)
            }
            if (applied.userLocation != userLocation) {
                applied.userLocation = userLocation
                updateUserLocationSource(style, userLocation)
            }
            if (applied.route !== routeCoordinates) {
                applied.route = routeCoordinates
                updateRouteSource(style, routeCoordinates)
            }
        }
    )
}

/** What the current style's sources were last filled with. */
private class AppliedMapData {
    var features: List<MapFeature>? = null
    var userLocation: LatLng? = null
    var route: List<LatLng>? = null
}

@Composable
fun AddToiletMapView(
    modifier: Modifier = Modifier,
    selectedLocation: LatLng?,
    initialCenter: LatLng,
    isPro: Boolean = false,
    onMapReady: (MapLibreMap) -> Unit,
    onLocationSelect: (LatLng) -> Unit,
) {
    val mapView = rememberMapViewWithLifecycle()
    val mapRef = remember { mutableStateOf<MapLibreMap?>(null) }
    val darkTheme = isSystemInDarkTheme()
    val styleUri = AndroidMapConfiguration.styleUri(isPro = isPro, darkTheme = darkTheme)

    LaunchedEffect(mapView) {
        mapView.getMapAsync { map ->
            if (mapRef.value != null) return@getMapAsync
            map.uiSettings.isCompassEnabled = false
            map.uiSettings.isLogoEnabled = false
            map.uiSettings.isAttributionEnabled = true
            map.setMinZoomPreference(MIN_ZOOM)
            map.setMaxZoomPreference(MAX_ZOOM)
            map.cameraPosition = CameraPosition.Builder()
                .target(initialCenter)
                .zoom(16.0)
                .build()

            map.addOnMapClickListener { latLng ->
                map.animateCamera(CameraUpdateFactory.newLatLng(latLng), 300)
                true
            }

            map.addOnCameraIdleListener {
                onLocationSelect(map.cameraPosition.target ?: return@addOnCameraIdleListener)
            }

            mapRef.value = map
            onMapReady(map)
            onLocationSelect(initialCenter)
        }
    }

    LaunchedEffect(mapRef.value, styleUri) {
        val map = mapRef.value ?: return@LaunchedEffect
        map.setStyle(Style.Builder().fromUri(styleUri)) { style ->
            if (style.getLayer("building-3d") != null) {
                style.removeLayer("building-3d")
            }
        }
    }

    Box(modifier = modifier) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = {
                mapView.apply {
                    // This map sits inside a vertically scrollable form. Keep the form
                    // from taking over a drag after the first map gesture.
                    setOnTouchListener { view, event ->
                        when (event.actionMasked) {
                            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE ->
                                view.parent?.requestDisallowInterceptTouchEvent(true)
                            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                                view.parent?.requestDisallowInterceptTouchEvent(false)
                        }
                        false
                    }
                }
            }
        )
        Icon(
            imageVector = Icons.Default.LocationOn,
            contentDescription = null,
            tint = androidx.compose.ui.graphics.Color(0xFF00BFA5),
            modifier = Modifier
                .align(androidx.compose.ui.Alignment.Center)
                .size(48.dp)
                .offset(y = (-24).dp)
        )
    }
}

@Composable
private fun rememberMapViewWithLifecycle(): MapView {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val mapView = remember {
        MapLibre.getInstance(context.applicationContext)
        MapView(context).also { it.onCreate(Bundle()) }
    }

    DisposableEffect(lifecycle, mapView) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> mapView.onStart()
                Lifecycle.Event.ON_RESUME -> mapView.onResume()
                Lifecycle.Event.ON_PAUSE -> mapView.onPause()
                Lifecycle.Event.ON_STOP -> mapView.onStop()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            mapView.onDestroy()
        }
    }

    return mapView
}

private fun handleToiletsMapClick(
    map: MapLibreMap,
    latLng: LatLng,
    density: Float,
    onToiletSelected: (String) -> Unit,
): Boolean {
    val screenPoint = map.projection.toScreenLocation(latLng)
    val point = PointF(screenPoint.x.toFloat(), screenPoint.y.toFloat())

    val clusterFeatures = map.queryRenderedFeatures(point, CLUSTER_LAYER_ID)
    if (clusterFeatures.isNotEmpty()) {
        map.animateCamera(
            CameraUpdateFactory.newLatLngZoom(latLng, map.cameraPosition.zoom + 2),
            500
        )
        return true
    }

    // Use a tolerance rect of ~20dp so tapping near the circle edge still registers
    val tolerancePx = 20f * density
    val rect = RectF(
        point.x - tolerancePx,
        point.y - tolerancePx,
        point.x + tolerancePx,
        point.y + tolerancePx
    )
    val toiletFeatures = map.queryRenderedFeatures(rect, TOILET_LAYER_ID)
    val toiletId = toiletFeatures.firstNotNullOfOrNull { feature: Feature ->
        if (feature.hasProperty("toilet_id")) feature.getStringProperty("toilet_id") else null
    }

    if (toiletId != null) {
        onToiletSelected(toiletId)
        return true
    }

    return false
}

private const val TEAL_COLOR = "#00BFA5"
// Available on both the free OpenFreeMap style and the MapTiler (Pro) styles.
private val CLUSTER_TEXT_FONT = arrayOf("Noto Sans Bold")
private const val CLUSTER_IMAGE_ID = "cluster-icon"

private fun ensureToiletLayers(style: Style) {
    if (style.getSource(TOILETS_SOURCE_ID) == null) {
        // No client-side clustering: `/map/features` is already clustered on the
        // server, as on iOS.
        style.addSource(
            GeoJsonSource(
                TOILETS_SOURCE_ID,
                FeatureCollection.fromFeatures(emptyArray())
            )
        )
    }

    // Cluster layer – SymbolLayer with teal circle bitmap (matches iOS)
    if (style.getLayer(CLUSTER_LAYER_ID) == null) {
        style.addLayer(
            SymbolLayer(CLUSTER_LAYER_ID, TOILETS_SOURCE_ID)
                .withFilter(clusterFilter)
                .withProperties(
                    iconImage(CLUSTER_IMAGE_ID),
                    iconSize(1.0f),
                    iconAllowOverlap(true),
                    iconIgnorePlacement(true),
                    textField(Expression.toString(Expression.get("point_count"))),
                    // Must be a font the style's glyph server has. MapLibre's default
                    // stack (Open Sans / Arial Unicode MS) 404s on OpenFreeMap, and a
                    // failed glyph load drops the whole source — pins included.
                    textFont(CLUSTER_TEXT_FONT),
                    textColor(Color.WHITE),
                    textSize(13f),
                    textAllowOverlap(true),
                    textIgnorePlacement(true)
                )
        )
    }

    if (style.getLayer(TOILET_LAYER_ID) == null) {
        style.addLayer(
            SymbolLayer(TOILET_LAYER_ID, TOILETS_SOURCE_ID)
                .withFilter(singlePointFilter)
                .withProperties(
                    iconImage(Expression.get("icon_name")),
                    iconSize(1.0f),
                    iconAllowOverlap(true),
                    iconIgnorePlacement(true)
                )
        )
    }
}

private fun ensureUserLocationLayers(style: Style) {
    if (style.getSource(USER_LOCATION_SOURCE_ID) == null) {
        style.addSource(
            GeoJsonSource(
                USER_LOCATION_SOURCE_ID,
                FeatureCollection.fromFeatures(emptyArray())
            )
        )
    }

    if (style.getLayer(USER_LOCATION_RING_LAYER_ID) == null) {
        style.addLayer(
            CircleLayer(USER_LOCATION_RING_LAYER_ID, USER_LOCATION_SOURCE_ID)
                .withProperties(
                    circleColor("#A5D8FF"),
                    circleRadius(13f)
                )
        )
    }

    if (style.getLayer(USER_LOCATION_LAYER_ID) == null) {
        style.addLayer(
            CircleLayer(USER_LOCATION_LAYER_ID, USER_LOCATION_SOURCE_ID)
                .withProperties(
                    circleColor("#1E88E5"),
                    circleStrokeColor(Color.WHITE),
                    circleStrokeWidth(3f),
                    circleRadius(8f)
                )
        )
    }
}

private fun ensureAddMarkerLayers(style: Style) {
    if (style.getSource(ADD_MARKER_SOURCE_ID) == null) {
        style.addSource(
            GeoJsonSource(
                ADD_MARKER_SOURCE_ID,
                FeatureCollection.fromFeatures(emptyArray())
            )
        )
    }

    if (style.getLayer(ADD_MARKER_LAYER_ID) == null) {
        style.addLayer(
            CircleLayer(ADD_MARKER_LAYER_ID, ADD_MARKER_SOURCE_ID)
                .withProperties(
                    circleColor(TEAL_COLOR),
                    circleStrokeColor(Color.WHITE),
                    circleStrokeWidth(3f),
                    circleRadius(16f)
                )
        )
    }

    if (style.getLayer(ADD_MARKER_LABEL_LAYER_ID) == null) {
        style.addLayer(
            SymbolLayer(ADD_MARKER_LABEL_LAYER_ID, ADD_MARKER_SOURCE_ID)
                .withProperties(
                    textField("+"),
                    textColor(Color.WHITE),
                    textSize(14f),
                    textAllowOverlap(true),
                    textIgnorePlacement(true)
                )
        )
    }
}

private fun updateToiletSource(style: Style, mapFeatures: List<MapFeature>) {
    val source = style.getSourceAs<GeoJsonSource>(TOILETS_SOURCE_ID) ?: return
    val features = mapFeatures.map { feature ->
        Feature.fromGeometry(Point.fromLngLat(feature.lng, feature.lat)).apply {
            when (feature) {
                is MapFeature.Pin -> {
                    val toilet = feature.toilet
                    addStringProperty("toilet_id", toilet.id)
                    addStringProperty("name", toilet.name)
                    addStringProperty("category", toilet.type.id)
                    addStringProperty(
                        "icon_name",
                        toilet.venueType?.let(::mapMarkerImageNameForVenue)
                            ?: mapMarkerImageNameForType(toilet.type.id)
                    )
                }
                is MapFeature.Cluster -> {
                    addStringProperty("cluster_id", feature.id)
                    addNumberProperty("point_count", feature.count)
                }
            }
        }
    }
    source.setGeoJson(FeatureCollection.fromFeatures(features))
}

private fun mapMarkerImageNameForType(typeId: String): String =
    "toilet-marker-${ToiletType.fromString(typeId).id}"

private fun mapMarkerImageNameForVenue(venue: VenueType): String =
    "toilet-marker-venue-${venue.id}"

private fun registerToiletMarkerImages(style: Style, context: Context) {
    // MapLibre reads the bitmap's density (the device's), so dp-sized bitmaps
    // come out the same physical size everywhere.
    val density = context.resources.displayMetrics.density
    ToiletType.entries.forEach { type ->
        val imageName = mapMarkerImageNameForType(type.id)
        if (style.getImage(imageName) == null) {
            style.addImage(imageName, createToiletMarkerBitmap(type.icon, density))
        }
    }
    VenueType.entries.forEach { venue ->
        val imageName = mapMarkerImageNameForVenue(venue)
        if (style.getImage(imageName) == null) {
            style.addImage(imageName, createToiletMarkerBitmap(venue.icon, density))
        }
    }
    if (style.getImage(CLUSTER_IMAGE_ID) == null) {
        style.addImage(CLUSTER_IMAGE_ID, createClusterBitmap(density))
    }
}

/**
 * Cluster bubble: a translucent teal halo around a solid teal disc with a white rim.
 * Drawn in dp, so it is the same size on every screen density; the count is a text
 * label on top of it.
 */
private fun createClusterBitmap(density: Float): Bitmap {
    val size = (46 * density).roundToInt()
    val bitmap = createBitmap(size, size)
    val canvas = Canvas(bitmap)
    val center = size / 2f
    val teal = TEAL_COLOR.toColorInt()

    val halo = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = teal
        alpha = 70
    }
    canvas.drawCircle(center, center, center, halo)

    val discRadius = 17 * density
    val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    canvas.drawCircle(center, center, discRadius, rim)
    val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = teal }
    canvas.drawCircle(center, center, discRadius - 2 * density, fill)

    return bitmap
}

/**
 * Toilet marker: teal disc with a white rim and a soft shadow, carrying the same
 * Material icon the app shows for the place type (matches the iOS teal circle +
 * white SF Symbol).
 */
private fun createToiletMarkerBitmap(icon: ImageVector, density: Float): Bitmap {
    val diameter = 32 * density
    val shadowPadding = 4 * density
    val size = (diameter + shadowPadding * 2).roundToInt()
    val bitmap = createBitmap(size, size)
    val canvas = Canvas(bitmap)
    val center = size / 2f
    val radius = diameter / 2f

    // White rim, with the drop shadow drawn from the same circle.
    val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        setShadowLayer(2.5f * density, 0f, 1f * density, 0x40000000)
    }
    canvas.drawCircle(center, center, radius, rim)

    val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = TEAL_COLOR.toColorInt() }
    canvas.drawCircle(center, center, radius - 2 * density, fill)

    drawVectorIcon(canvas, icon, center, center, 18 * density, Color.WHITE)

    return bitmap
}

/** Draws a Compose [ImageVector] (e.g. a Material icon) onto a plain Android canvas. */
private fun drawVectorIcon(
    canvas: Canvas,
    vector: ImageVector,
    centerX: Float,
    centerY: Float,
    sizePx: Float,
    color: Int
) {
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        this.color = color
        style = Paint.Style.FILL
    }
    canvas.withSave {
        translate(centerX - sizePx / 2f, centerY - sizePx / 2f)
        scale(sizePx / vector.viewportWidth, sizePx / vector.viewportHeight)
        drawVectorGroup(this, vector.root, paint)
    }
}

private fun drawVectorGroup(canvas: Canvas, group: VectorGroup, paint: Paint) {
    canvas.withSave {
        translate(group.translationX + group.pivotX, group.translationY + group.pivotY)
        rotate(group.rotation)
        scale(group.scaleX, group.scaleY)
        translate(-group.pivotX, -group.pivotY)
        for (node in group) {
            when (node) {
                is VectorGroup -> drawVectorGroup(this, node, paint)
                is VectorPath -> {
                    if (node.fill == null) continue
                    val path = node.pathData.toPath().asAndroidPath().apply {
                        fillType = if (node.pathFillType == PathFillType.EvenOdd) {
                            android.graphics.Path.FillType.EVEN_ODD
                        } else {
                            android.graphics.Path.FillType.WINDING
                        }
                    }
                    val alpha = paint.alpha
                    paint.alpha = (alpha * node.fillAlpha).roundToInt()
                    drawPath(path, paint)
                    paint.alpha = alpha
                }
            }
        }
    }
}

private fun ensureRouteLayers(style: Style) {
    if (style.getSource(ROUTE_SOURCE_ID) == null) {
        style.addSource(
            GeoJsonSource(ROUTE_SOURCE_ID, FeatureCollection.fromFeatures(emptyArray()))
        )
    }

    // Casing layer (wider, semi-transparent) — below clusters so route renders under markers
    if (style.getLayer(ROUTE_CASING_LAYER_ID) == null) {
        val casingLayer = LineLayer(ROUTE_CASING_LAYER_ID, ROUTE_SOURCE_ID)
            .withProperties(
                lineWidth(8f),
                lineColor("#1E88E5".toColorInt()),
                lineOpacity(0.4f),
                lineCap("round"),
                lineJoin("round")
            )
        val clusterLayer = style.getLayer(CLUSTER_LAYER_ID)
        if (clusterLayer != null) {
            style.addLayerBelow(casingLayer, CLUSTER_LAYER_ID)
        } else {
            style.addLayer(casingLayer)
        }
    }

    // Route layer (thinner, solid)
    if (style.getLayer(ROUTE_LAYER_ID) == null) {
        val routeLayer = LineLayer(ROUTE_LAYER_ID, ROUTE_SOURCE_ID)
            .withProperties(
                lineWidth(5f),
                lineColor("#1E88E5".toColorInt()),
                lineCap("round"),
                lineJoin("round")
            )
        val casingLayer = style.getLayer(ROUTE_CASING_LAYER_ID)
        if (casingLayer != null) {
            style.addLayerAbove(routeLayer, ROUTE_CASING_LAYER_ID)
        } else {
            style.addLayer(routeLayer)
        }
    }
}

private fun updateRouteSource(style: Style, coordinates: List<LatLng>) {
    val source = style.getSourceAs<GeoJsonSource>(ROUTE_SOURCE_ID) ?: return
    if (coordinates.size < 2) {
        source.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
        return
    }
    val points = coordinates.map { Point.fromLngLat(it.longitude, it.latitude) }
    val lineString = LineString.fromLngLats(points)
    source.setGeoJson(FeatureCollection.fromFeature(Feature.fromGeometry(lineString)))
}

private fun updateUserLocationSource(style: Style, userLocation: LatLng?) {
    val source = style.getSourceAs<GeoJsonSource>(USER_LOCATION_SOURCE_ID) ?: return
    val collection = if (userLocation == null) {
        FeatureCollection.fromFeatures(emptyArray())
    } else {
        FeatureCollection.fromFeature(
            Feature.fromGeometry(Point.fromLngLat(userLocation.longitude, userLocation.latitude))
        )
    }
    source.setGeoJson(collection)
}

private fun updateAddMarkerSource(style: Style, selectedLocation: LatLng?) {
    val source = style.getSourceAs<GeoJsonSource>(ADD_MARKER_SOURCE_ID) ?: return
    val collection = if (selectedLocation == null) {
        FeatureCollection.fromFeatures(emptyArray())
    } else {
        FeatureCollection.fromFeature(
            Feature.fromGeometry(
                Point.fromLngLat(selectedLocation.longitude, selectedLocation.latitude)
            )
        )
    }
    source.setGeoJson(collection)
}
