package cz.turbajzz.loocation.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import android.widget.Toast
import androidx.core.net.toUri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.RateReview
import androidx.compose.material.icons.outlined.Verified
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.R
import androidx.lifecycle.viewmodel.compose.viewModel
import cz.turbajzz.loocation.models.ToiletDTO
import cz.turbajzz.loocation.models.VerificationStatusDTO
import cz.turbajzz.loocation.models.isOpenNow
import cz.turbajzz.loocation.ui.components.LooListDivider
import cz.turbajzz.loocation.ui.components.LooListGroup
import cz.turbajzz.loocation.ui.components.LooListRow
import cz.turbajzz.loocation.ui.components.LooSectionHeader
import cz.turbajzz.loocation.ui.components.ToiletTypeBadge
import cz.turbajzz.loocation.ui.components.localizedLabel
import cz.turbajzz.loocation.ui.theme.LooStarYellow
import cz.turbajzz.loocation.viewmodel.AuthViewModel
import cz.turbajzz.loocation.viewmodel.ReviewViewModel
import org.maplibre.android.geometry.LatLng
import kotlinx.coroutines.launch
import com.telemetrydeck.sdk.TelemetryDeck
import cz.turbajzz.loocation.utils.Analytics
import java.util.Locale

private var paywallShownThisSession = false

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ToiletDetailSheet(
    toilet: ToiletDTO,
    authViewModel: AuthViewModel,
    userLocation: LatLng? = null,
    viewModel: ReviewViewModel = viewModel(),
    onNavigateToProfile: () -> Unit,
    onStartInAppNavigation: (ToiletDTO) -> Unit = {},
    onHideToilet: (String) -> Unit = {},
    hasActiveFilters: Boolean = false,
    matchesCurrentFilters: Boolean = true,
    isPro: Boolean = false,
    onShowPaywall: () -> Unit = {},
    onDismiss: () -> Unit
) {
    LaunchedEffect(toilet.id) {
        TelemetryDeck.signal(Analytics.TOILET_DETAIL_OPENED)
    }

    val sheetState = rememberModalBottomSheetState()
    val context = LocalContext.current
    val authState by authViewModel.uiState.collectAsState()
    val uiState by viewModel.uiState.collectAsState()
    val user = authState.session?.user
    val coroutineScope = rememberCoroutineScope()
    val repository = remember { cz.turbajzz.loocation.network.RetrofitClient.repository }
    val reportSubmittedMessage = stringResource(R.string.report_submitted)
    val reportFailedMessage = stringResource(R.string.report_failed)

    var showReviewSheet by remember { mutableStateOf(false) }
    var reportTarget by remember { mutableStateOf<ReportTarget?>(null) }
    var isReporting by remember { mutableStateOf(false) }
    var showNavigationDialog by remember { mutableStateOf(false) }
    var showEditSheet by remember { mutableStateOf(false) }
    var reportReason by remember { mutableStateOf("") }
    var verificationStatus by remember { mutableStateOf<VerificationStatusDTO?>(null) }
    var isVerifying by remember { mutableStateOf(false) }

    val distanceMeters = remember(userLocation, toilet) {
        if (userLocation == null) null
        else {
            val results = FloatArray(1)
            android.location.Location.distanceBetween(
                userLocation.latitude, userLocation.longitude,
                toilet.lat, toilet.lng,
                results
            )
            results[0]
        }
    }

    val isNearby = distanceMeters != null && distanceMeters <= 100f

    val distanceText = distanceMeters?.let {
        if (it < 1000) "${it.toInt()} m"
        else String.format(Locale.US, "%.1f km", it / 1000f)
    }

    // Straight-line distance ×1.3 for streets that don't run straight, at
    // 80 m/min. Past an hour the distance alone says more.
    val walkingMinutes = distanceMeters?.let {
        kotlin.math.ceil(it * 1.3 / 80).toInt().coerceAtLeast(1)
    }?.takeIf { it <= 60 }
    val travelTimeText = walkingMinutes?.let { stringResource(R.string.detail_walk_minutes, it) }

    val openingStatus = remember(toilet) {
        when (toilet.isOpenNow()) {
            true -> "Open"
            false -> "Closed"
            null -> "Unknown"
        }
    }

    LaunchedEffect(toilet.id) {
        viewModel.loadReviews(toilet.id)
        // Fetch verification status
        try {
            verificationStatus = repository.fetchVerificationStatus(toilet.id)
        } catch (_: Exception) {}

        // Value-trigger paywall: show after 15th unique toilet view, then every 30
        if (!isPro) {
            cz.turbajzz.loocation.utils.PreferenceManager.addSeenToiletId(toilet.id)
            val count = cz.turbajzz.loocation.utils.PreferenceManager.getSeenToiletCount()
            if ((count == 15 || (count > 15 && (count - 15) % 30 == 0)) && !paywallShownThisSession) {
                paywallShownThisSession = true
                onShowPaywall()
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = MaterialTheme.colorScheme.surface
    ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
            contentPadding = PaddingValues(bottom = 32.dp)
        ) {
            // Filter mismatch warning
            if (hasActiveFilters && !matchesCurrentFilters) {
                item {
                    Surface(
                        color = MaterialTheme.colorScheme.secondary.copy(alpha = 0.12f),
                        contentColor = MaterialTheme.colorScheme.secondary,
                        shape = MaterialTheme.shapes.small,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Icon(Icons.Default.FilterAltOff, contentDescription = null, modifier = Modifier.size(18.dp))
                            Text(
                                stringResource(R.string.filter_mismatch_warning),
                                style = MaterialTheme.typography.bodySmall
                            )
                        }
                    }
                }
            }

            // Header: type, name, author
            item {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    ToiletTypeBadge(type = toilet.type, size = 52.dp, venue = toilet.venueType)
                    Column(modifier = Modifier.weight(1f)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Text(
                                text = toilet.name,
                                style = MaterialTheme.typography.titleLarge,
                                color = MaterialTheme.colorScheme.onSurface,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false)
                            )
                            if (toilet.isHandicapped) {
                                Icon(
                                    imageVector = Icons.Default.Accessible,
                                    contentDescription = stringResource(R.string.access_wheelchair),
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(22.dp)
                                )
                            }
                        }
                        val subtitle = buildList {
                            toilet.venueType?.let { add(it.localizedLabel()) }
                            add(toilet.type.localizedLabel())
                            toilet.createdByName?.let { add(stringResource(R.string.detail_by_author, it)) }
                        }.joinToString(" · ")
                        Text(
                            text = subtitle,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }

            // Status, rating, price, distance
            item {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    when (openingStatus) {
                        "Open" -> StatusPill(
                            text = stringResource(R.string.detail_open),
                            dotColor = MaterialTheme.colorScheme.tertiary,
                            containerColor = MaterialTheme.colorScheme.tertiaryContainer,
                            contentColor = MaterialTheme.colorScheme.onTertiaryContainer
                        )
                        "Closed" -> StatusPill(
                            text = stringResource(R.string.detail_closed),
                            dotColor = MaterialTheme.colorScheme.error,
                            containerColor = MaterialTheme.colorScheme.errorContainer,
                            contentColor = MaterialTheme.colorScheme.onErrorContainer
                        )
                        else -> StatusPill(
                            text = stringResource(R.string.detail_hours_unknown),
                            dotColor = MaterialTheme.colorScheme.outline,
                            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                            contentColor = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }

                    val reviewCount = toilet.reviewCount ?: 0
                    if (reviewCount > 0) {
                        InfoPill(
                            icon = Icons.Default.Star,
                            iconTint = LooStarYellow,
                            text = String.format(Locale.US, "%.1f", toilet.avgRating ?: 0.0),
                            secondaryText = "($reviewCount)"
                        )
                    }

                    InfoPill(
                        icon = Icons.Default.Payments,
                        text = if (toilet.price.isNullOrEmpty() || toilet.price.equals("Free", ignoreCase = true)) {
                            stringResource(R.string.search_filter_free)
                        } else {
                            toilet.price
                        }
                    )

                    if (distanceText != null) {
                        InfoPill(
                            icon = Icons.AutoMirrored.Filled.DirectionsWalk,
                            text = travelTimeText ?: distanceText,
                            secondaryText = if (travelTimeText != null) distanceText else null
                        )
                    }

                    verificationStatus?.let { status ->
                        if (status.count > 0) {
                            InfoPill(
                                icon = Icons.Default.Verified,
                                iconTint = MaterialTheme.colorScheme.tertiary,
                                text = stringResource(R.string.detail_verified_badge, status.count)
                            )
                        }
                    }
                }
            }

            // Primary actions
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Button(
                        onClick = {
                            TelemetryDeck.signal(Analytics.NAVIGATION_STARTED)
                            showNavigationDialog = true
                        },
                        modifier = Modifier
                            .weight(1f)
                            .height(50.dp),
                        shape = CircleShape,
                        contentPadding = PaddingValues(horizontal = 12.dp)
                    ) {
                        Icon(Icons.Default.Directions, contentDescription = null, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(
                            stringResource(R.string.detail_action_navigate),
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 1
                        )
                    }
                    FilledTonalButton(
                        onClick = { showReviewSheet = true },
                        modifier = Modifier
                            .weight(1f)
                            .height(50.dp),
                        shape = CircleShape,
                        contentPadding = PaddingValues(horizontal = 12.dp)
                    ) {
                        Icon(Icons.Outlined.RateReview, contentDescription = null, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(
                            stringResource(R.string.detail_action_review),
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 1
                        )
                    }
                    FilledTonalIconButton(
                        onClick = {
                            TelemetryDeck.signal(Analytics.SHARE_TAPPED)
                            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_SUBJECT, toilet.name)
                                putExtra(Intent.EXTRA_TEXT, "https://urinomapa.com/toilet/${toilet.id}")
                            }
                            context.startActivity(Intent.createChooser(shareIntent, toilet.name))
                        },
                        modifier = Modifier.size(50.dp)
                    ) {
                        Icon(
                            Icons.Default.Share,
                            contentDescription = stringResource(R.string.detail_action_share),
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }
            }

            if (toilet.toiletStyle != null || toilet.hasBidet || toilet.hasSink || toilet.wheelchair || toilet.eurokey || toilet.babyChanging || toilet.changingPlaces || toilet.ostomyFriendly || toilet.sympathetic) {
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        LooSectionHeader(stringResource(R.string.features_and_amenities))
                        FeatureBadgeRow(toilet = toilet)
                    }
                }
            }

            toilet.openingHours?.takeIf { it.isNotBlank() && toilet.openFrom == null && toilet.openTo == null }?.let { schedule ->
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        LooSectionHeader(stringResource(R.string.detail_opening_hours))
                        val names = java.text.DateFormatSymbols.getInstance(LocalConfiguration.current.locales[0]).weekdays
                        val codes = listOf("Su", "Mo", "Tu", "We", "Th", "Fr", "Sa")
                        val closed = stringResource(R.string.detail_closed)
                        val display = schedule.split(';').joinToString("\n") { rule ->
                            val parts = rule.trim().split(' ', limit = 2)
                            val days = parts.first().split('-')
                            if (parts.size != 2 || days.any { it !in codes }) rule.trim()
                            else {
                                val label = days.joinToString("–") { names[codes.indexOf(it) + 1] }
                                "$label: ${if (parts[1] == "off") closed else parts[1].replace('-', '–')}"
                            }
                        }
                        Text(display, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }

            // Note
            val note = toilet.displayNote
            if (!note.isNullOrBlank()) {
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        LooSectionHeader(stringResource(R.string.detail_note))
                        Surface(
                            color = MaterialTheme.colorScheme.surfaceContainer,
                            shape = MaterialTheme.shapes.medium,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(
                                text = note,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp)
                            )
                        }
                    }
                }
            }

            // Community actions: verify, edit, report, hide, block
            item {
                val canBlockAuthor = user != null &&
                    toilet.createdBy != null &&
                    !cz.turbajzz.loocation.utils.PreferenceManager.isUserBlocked(toilet.createdBy)

                LooListGroup {
                    if (user != null) {
                        val alreadyVerified = verificationStatus?.verifiedByMe == true
                        val canVerify = isNearby && !alreadyVerified && !isVerifying
                        LooListRow(
                            title = stringResource(
                                if (alreadyVerified) R.string.detail_action_verified
                                else R.string.detail_action_verify
                            ),
                            icon = if (alreadyVerified) Icons.Default.Verified else Icons.Outlined.Verified,
                            iconTint = if (alreadyVerified) MaterialTheme.colorScheme.tertiary
                                else MaterialTheme.colorScheme.primary,
                            subtitle = when {
                                alreadyVerified || isNearby -> null
                                distanceText != null -> stringResource(R.string.verify_proximity_hint) +
                                    " · " + stringResource(R.string.search_away, distanceText)
                                else -> stringResource(R.string.verify_proximity_hint)
                            },
                            enabled = alreadyVerified || canVerify || isVerifying,
                            onClick = if (canVerify) {
                                {
                                    isVerifying = true
                                    coroutineScope.launch {
                                        try {
                                            repository.verifyToilet(toilet.id)
                                            verificationStatus = repository.fetchVerificationStatus(toilet.id)
                                        } catch (_: Exception) {}
                                        isVerifying = false
                                    }
                                }
                            } else null,
                            trailing = if (isVerifying) {
                                { CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp) }
                            } else null
                        )
                        LooListDivider()
                        LooListRow(
                            title = stringResource(
                                if (toilet.createdBy == user.id) R.string.detail_action_edit
                                else R.string.detail_action_suggest_edit
                            ),
                            icon = Icons.Default.Edit,
                            onClick = { showEditSheet = true },
                            trailing = { ChevronIcon() }
                        )
                        LooListDivider()
                        LooListRow(
                            title = stringResource(R.string.detail_action_report),
                            icon = Icons.Outlined.Flag,
                            iconTint = MaterialTheme.colorScheme.error,
                            onClick = { reportTarget = ReportTarget.Toilet },
                            trailing = { ChevronIcon() }
                        )
                        LooListDivider()
                    }
                    LooListRow(
                        title = stringResource(R.string.action_hide_pin),
                        icon = Icons.Default.VisibilityOff,
                        iconTint = MaterialTheme.colorScheme.onSurfaceVariant,
                        onClick = {
                            onHideToilet(toilet.id)
                            onDismiss()
                        }
                    )
                    if (canBlockAuthor) {
                        LooListDivider()
                        LooListRow(
                            title = stringResource(R.string.action_block_user),
                            icon = Icons.Default.Block,
                            iconTint = MaterialTheme.colorScheme.error,
                            titleColor = MaterialTheme.colorScheme.error,
                            onClick = {
                                val authorId = toilet.createdBy!!
                                repository.blockUser(authorId)
                                viewModel.reportBlockedUser(authorId)
                                onDismiss()
                            }
                        )
                    }
                }
            }

            // Reviews
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        stringResource(R.string.detail_reviews_header),
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                    if (uiState.reviews.isNotEmpty()) {
                        Spacer(Modifier.width(8.dp))
                        Text(
                            uiState.reviews.size.toString(),
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }

            if (uiState.isLoading) {
                item {
                    Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(modifier = Modifier.size(24.dp))
                    }
                }
            } else if (uiState.reviews.isEmpty()) {
                item {
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceContainer,
                        shape = MaterialTheme.shapes.medium,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Icon(
                                Icons.Default.StarOutline,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Text(
                                stringResource(R.string.detail_no_reviews),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            } else {
                items(uiState.reviews, key = { it.id }) { review ->
                    ReviewItem(
                        review,
                        onBlockUser = { userId ->
                            repository.blockUser(userId)
                            // Reports need an account; blocking works without one.
                            if (user != null) viewModel.reportBlockedUser(userId)
                            viewModel.loadReviews(toilet.id) // Reload to filter
                        },
                        onReport = { reported ->
                            if (user != null) reportTarget = ReportTarget.Review(reported.id)
                            else onNavigateToProfile()
                        }
                    )
                }
            }
        }
    }

    if (showEditSheet && user != null) {
        EditToiletSheet(
            toilet = toilet,
            isOwner = toilet.createdBy == user.id,
            onDismiss = { showEditSheet = false }
        )
    }

    if (showReviewSheet && user != null) {
        ReviewSheet(
            toiletId = toilet.id,
            userId = user.id,
            userName = user.userMetadata?.name ?: user.email?.split("@")?.firstOrNull(),
            onDismiss = { showReviewSheet = false },
            viewModel = viewModel
        )
    } else if (showReviewSheet && user == null) {
        showReviewSheet = false
        onNavigateToProfile()
    }

    // Report Dialog (a pin or one review)
    reportTarget?.let { target ->
        val isReview = target is ReportTarget.Review
        AlertDialog(
            onDismissRequest = { if (!isReporting) { reportTarget = null; reportReason = "" } },
            icon = { Icon(Icons.Outlined.Flag, contentDescription = null, tint = MaterialTheme.colorScheme.error) },
            title = { Text(stringResource(if (isReview) R.string.detail_report_review_title else R.string.detail_report_title)) },
            text = {
                Column {
                    Text(
                        stringResource(if (isReview) R.string.detail_report_review_desc else R.string.detail_report_desc),
                        style = MaterialTheme.typography.bodyMedium
                    )
                    Spacer(Modifier.height(12.dp))
                    OutlinedTextField(
                        value = reportReason,
                        onValueChange = { reportReason = it },
                        label = { Text(stringResource(R.string.detail_report_label)) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = MaterialTheme.shapes.small,
                        minLines = 2
                    )
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        isReporting = true
                        // Close the sheet only once the report is sent: leaving the
                        // composition cancels coroutineScope, and the request with it.
                        coroutineScope.launch {
                            try {
                                when (target) {
                                    ReportTarget.Toilet -> repository.reportToilet(toilet.id, reportReason)
                                    is ReportTarget.Review -> repository.reportReview(target.reviewId, reportReason)
                                }
                                Toast.makeText(context, reportSubmittedMessage, Toast.LENGTH_SHORT).show()
                                reportTarget = null
                                reportReason = ""
                                // A reported pin is hidden for the reporter, so the sheet closes.
                                if (!isReview) onDismiss()
                            } catch (e: Exception) {
                                if (e is kotlinx.coroutines.CancellationException) throw e
                                Toast.makeText(context, reportFailedMessage, Toast.LENGTH_LONG).show()
                            } finally {
                                isReporting = false
                            }
                        }
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.error,
                        contentColor = MaterialTheme.colorScheme.onError
                    ),
                    enabled = reportReason.isNotBlank() && !isReporting
                ) {
                    Text(stringResource(R.string.detail_report_submit))
                }
            },
            dismissButton = {
                TextButton(onClick = { reportTarget = null; reportReason = "" }, enabled = !isReporting) {
                    Text(stringResource(android.R.string.cancel))
                }
            }
        )
    }

    // Navigation Choice Dialog
    if (showNavigationDialog) {
        AlertDialog(
            onDismissRequest = { showNavigationDialog = false },
            icon = { Icon(Icons.Default.Directions, contentDescription = null) },
            iconContentColor = MaterialTheme.colorScheme.primary,
            title = { Text(stringResource(R.string.detail_nav_choice)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    NavigationOption(
                        label = stringResource(R.string.nav_in_app),
                        icon = Icons.Default.Navigation,
                        primary = true,
                        onClick = {
                            showNavigationDialog = false
                            onStartInAppNavigation(toilet)
                        }
                    )
                    NavigationOption(
                        label = stringResource(R.string.nav_google_maps),
                        icon = Icons.Default.Map,
                        onClick = {
                            val intent = Intent(
                                Intent.ACTION_VIEW,
                                "google.navigation:q=${toilet.lat},${toilet.lng}".toUri()
                            ).apply { setPackage("com.google.android.apps.maps") }
                            try {
                                context.startActivity(intent)
                            } catch (_: ActivityNotFoundException) {
                                // No Google Maps app: open the same route on the web.
                                context.startActivity(
                                    Intent(
                                        Intent.ACTION_VIEW,
                                        "https://www.google.com/maps/dir/?api=1&destination=${toilet.lat},${toilet.lng}".toUri()
                                    )
                                )
                            }
                            showNavigationDialog = false
                        }
                    )
                    NavigationOption(
                        label = stringResource(R.string.nav_waze),
                        icon = Icons.Default.DirectionsCar,
                        onClick = {
                            val uri = "waze://?ll=${toilet.lat},${toilet.lng}&navigate=yes".toUri()
                            val intent = Intent(Intent.ACTION_VIEW, uri)
                            try {
                                context.startActivity(intent)
                            } catch (e: Exception) {
                                // Fallback to browser if Waze is not installed
                                context.startActivity(Intent(Intent.ACTION_VIEW, "https://waze.com/ul?ll=${toilet.lat},${toilet.lng}&navigate=yes".toUri()))
                            }
                            showNavigationDialog = false
                        }
                    )
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { showNavigationDialog = false }) { Text(stringResource(android.R.string.cancel)) }
            }
        )
    }
}

@Composable
private fun NavigationOption(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    primary: Boolean = false
) {
    val content: @Composable RowScope.() -> Unit = {
        Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(10.dp))
        Text(label, style = MaterialTheme.typography.titleSmall)
        Spacer(Modifier.weight(1f))
    }
    val modifier = Modifier
        .fillMaxWidth()
        .height(52.dp)
    if (primary) {
        Button(onClick = onClick, modifier = modifier, shape = MaterialTheme.shapes.small, content = content)
    } else {
        FilledTonalButton(onClick = onClick, modifier = modifier, shape = MaterialTheme.shapes.small, content = content)
    }
}

@Composable
private fun ChevronIcon() {
    Icon(
        Icons.Default.ChevronRight,
        contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant
    )
}

@Composable
private fun StatusPill(
    text: String,
    dotColor: Color,
    containerColor: Color,
    contentColor: Color
) {
    Surface(color = containerColor, contentColor = contentColor, shape = CircleShape) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .background(dotColor, CircleShape)
            )
            Text(text = text, style = MaterialTheme.typography.labelLarge)
        }
    }
}

@Composable
private fun InfoPill(
    icon: ImageVector,
    text: String,
    iconTint: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    secondaryText: String? = null
) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        contentColor = MaterialTheme.colorScheme.onSurface,
        shape = CircleShape
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(16.dp))
            Text(text = text, style = MaterialTheme.typography.labelLarge)
            if (secondaryText != null) {
                Text(
                    text = secondaryText,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.Normal,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

/** What the report dialog is about: the pin itself or one of its reviews. */
private sealed interface ReportTarget {
    data object Toilet : ReportTarget
    data class Review(val reviewId: String) : ReportTarget
}

@Composable
fun ReviewItem(
    review: cz.turbajzz.loocation.models.ReviewDTO,
    onBlockUser: (String) -> Unit,
    onReport: (cz.turbajzz.loocation.models.ReviewDTO) -> Unit
) {
    val name = review.userName ?: stringResource(R.string.detail_anonymous)
    Surface(
        color = MaterialTheme.colorScheme.surfaceContainer,
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier.padding(start = 14.dp, top = 14.dp, bottom = 14.dp, end = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .background(MaterialTheme.colorScheme.primaryContainer, CircleShape),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = name.firstOrNull()?.uppercase() ?: "?",
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onPrimaryContainer
                )
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = name,
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface
                )
                Row {
                    repeat(5) { index ->
                        Icon(
                            imageVector = Icons.Default.Star,
                            contentDescription = null,
                            tint = if (index < review.rating) LooStarYellow else MaterialTheme.colorScheme.outlineVariant,
                            modifier = Modifier.size(14.dp)
                        )
                    }
                }
                if (!review.comment.isNullOrEmpty()) {
                    Text(
                        text = review.comment,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            var showMenu by remember { mutableStateOf(false) }
            Box {
                IconButton(onClick = { showMenu = true }, modifier = Modifier.size(32.dp)) {
                    Icon(
                        Icons.Default.MoreVert,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(18.dp)
                    )
                }
                DropdownMenu(expanded = showMenu, onDismissRequest = { showMenu = false }) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.action_block_user), color = MaterialTheme.colorScheme.error) },
                        onClick = {
                            onBlockUser(review.userId)
                            showMenu = false
                        },
                        leadingIcon = { Icon(Icons.Default.Block, null, tint = MaterialTheme.colorScheme.error) }
                    )
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.detail_action_report)) },
                        onClick = {
                            onReport(review)
                            showMenu = false
                        },
                        leadingIcon = { Icon(Icons.Outlined.Flag, null) }
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun FeatureBadgeRow(toilet: ToiletDTO) {
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        toilet.toiletStyle?.let { style ->
            val (icon, text) = when (style) {
                cz.turbajzz.loocation.models.ToiletStyle.SEATED -> Icons.Default.EventSeat to stringResource(R.string.style_seated)
                cz.turbajzz.loocation.models.ToiletStyle.SQUAT -> Icons.Default.Wc to stringResource(R.string.style_squat)
                cz.turbajzz.loocation.models.ToiletStyle.BOTH -> Icons.Default.Wc to stringResource(R.string.style_both)
            }
            FeatureBadge(icon = icon, text = text)
        }
        if (toilet.hasBidet) {
            FeatureBadge(icon = Icons.Default.Shower, text = stringResource(R.string.amenity_bidet))
        }
        if (toilet.hasSink) {
            FeatureBadge(icon = Icons.Default.Wash, text = stringResource(R.string.amenity_sink))
        }
        if (toilet.wheelchair) {
            FeatureBadge(icon = Icons.Default.Accessible, text = stringResource(R.string.access_wheelchair))
        }
        if (toilet.eurokey) {
            FeatureBadge(icon = Icons.Default.Key, text = stringResource(R.string.access_eurokey))
        }
        if (toilet.babyChanging) {
            FeatureBadge(icon = Icons.Default.BabyChangingStation, text = stringResource(R.string.access_baby))
        }
        if (toilet.changingPlaces) {
            FeatureBadge(icon = Icons.Default.Bed, text = stringResource(R.string.feature_changing_places))
        }
        if (toilet.ostomyFriendly) {
            FeatureBadge(icon = Icons.Default.MedicalServices, text = stringResource(R.string.feature_ostomy))
        }
        if (toilet.sympathetic) {
            FeatureBadge(icon = Icons.Default.VolunteerActivism, text = stringResource(R.string.feature_sympathetic))
        }
    }
}

@Composable
private fun FeatureBadge(icon: ImageVector, text: String) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceContainer,
        contentColor = MaterialTheme.colorScheme.onSurface,
        shape = CircleShape
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(16.dp))
            Text(text = text, style = MaterialTheme.typography.labelLarge)
        }
    }
}
