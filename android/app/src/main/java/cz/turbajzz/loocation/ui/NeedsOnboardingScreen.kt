package cz.turbajzz.loocation.ui

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.Accessible
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.telemetrydeck.sdk.TelemetryDeck
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.MyNeedsProfile
import cz.turbajzz.loocation.ui.components.LegalLinksText
import cz.turbajzz.loocation.utils.Analytics
import cz.turbajzz.loocation.utils.PreferenceManager
import kotlinx.serialization.json.Json

private val NeedsDraftSaver = Saver<MyNeedsProfile, String>(
    save = { Json.encodeToString(MyNeedsProfile.serializer(), it) },
    restore = { Json.decodeFromString(MyNeedsProfile.serializer(), it) }
)

/** First launch owns the screen, so the map cannot request permissions underneath it. */
@Composable
fun NeedsOnboardingScreen(onFinish: (saved: Boolean) -> Unit) {
    var profile by rememberSaveable(stateSaver = NeedsDraftSaver) {
        mutableStateOf(PreferenceManager.getMyNeedsProfile())
    }
    var step by rememberSaveable { mutableIntStateOf(0) }
    var applyNeeds by rememberSaveable { mutableStateOf(false) }
    var waitingForPermission by rememberSaveable { mutableStateOf(false) }
    var finished by rememberSaveable { mutableStateOf(false) }
    // Needs reveal health information (GDPR art. 9): picking any needs explicit
    // consent here, the same consent the My Needs screen asks for.
    var consented by rememberSaveable { mutableStateOf(profile.consentGiven) }
    val context = LocalContext.current
    val hasSelection = with(profile) {
        needsFreeOnly || needsWheelchair || needsBabyChanging ||
            needsSympathetic || needsChangingPlaces || needsOstomyFriendly
    }
    val hasLocationAccess = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    fun finish(shortcut: Boolean = false) {
        if (finished) return
        finished = true
        val saved = applyNeeds && !shortcut
        if (saved && (!hasSelection || consented)) {
            PreferenceManager.saveMyNeedsProfile(profile.copy(isEnabled = hasSelection, consentGiven = consented))
        }
        // Measure the flow only. Never send selected needs or the medical profile.
        TelemetryDeck.signal(Analytics.ONBOARDING_COMPLETED, mapOf("path" to if (shortcut) "shortcut" else "guided"))
        onFinish(saved)
    }

    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        waitingForPermission = false
        // Both accepting and declining lead to a usable map.
        finish()
    }
    BackHandler {
        if (!waitingForPermission) {
            if (step > 0) step-- else finish(shortcut = true)
        }
    }
    LaunchedEffect(step) {
        TelemetryDeck.signal(Analytics.ONBOARDING_STEP_VIEWED, mapOf("step" to listOf("welcome", "needs", "location")[step]))
    }

    fun next() {
        when (step) {
            0 -> step = 1
            1 -> { applyNeeds = true; step = 2 }
            2 -> {
                if (hasLocationAccess) finish() else {
                    waitingForPermission = true
                    permissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
                }
            }
        }
    }

    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        BoxWithConstraints(modifier = Modifier.fillMaxSize().safeDrawingPadding()) {
            val compact = maxHeight < 700.dp
            val horizontal = maxWidth > 650.dp && maxWidth > maxHeight
            Column(modifier = Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
                Column(modifier = Modifier.widthIn(max = 1100.dp).fillMaxWidth().padding(horizontal = 20.dp)) {
                    Row(modifier = Modifier.heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (step > 0) {
                            IconButton(onClick = { step-- }, enabled = !waitingForPermission) {
                                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.onboarding_back))
                            }
                        }
                        Text("WayLoo", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.primary, modifier = Modifier.weight(1f))
                        if (step == 0) {
                            TextButton(onClick = { finish(shortcut = true) }) {
                                Text(stringResource(R.string.onboarding_direct_map))
                            }
                        }
                    }
                    LinearProgressIndicator(
                        progress = { (step + 1) / 3f },
                        modifier = Modifier.fillMaxWidth().semantics {
                            contentDescription = context.getString(R.string.onboarding_progress, step + 1)
                        }
                    )
                }

                val actions: @Composable (Modifier) -> Unit = { modifier ->
                    OnboardingActions(step, hasSelection, hasSelection && !consented, hasLocationAccess, waitingForPermission,
                        onNext = { next() },
                        onSkip = { if (step == 1) { applyNeeds = false; step = 2 } else finish() },
                        modifier = modifier)
                }
                if (horizontal) {
                    Row(modifier = Modifier.weight(1f).widthIn(max = 1100.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        OnboardingPage(step, true, true, profile, { profile = it }, consented, { consented = it }, Modifier.weight(1f))
                        actions(Modifier.width(210.dp))
                    }
                } else {
                    OnboardingPage(step, compact, false, profile, { profile = it }, consented, { consented = it }, Modifier.weight(1f))
                    actions(Modifier)
                }
            }
        }
    }
}

@Composable
private fun OnboardingPage(step: Int, compact: Boolean, horizontal: Boolean, profile: MyNeedsProfile, onProfileChange: (MyNeedsProfile) -> Unit,
                           consented: Boolean, onConsentChange: (Boolean) -> Unit, modifier: Modifier) {
    Box(modifier = modifier.widthIn(max = if (horizontal) 1100.dp else 560.dp).fillMaxWidth()
        .padding(horizontal = 20.dp, vertical = if (compact) 10.dp else 18.dp), contentAlignment = Alignment.Center) {
        when (step) {
            0 -> OnboardingPair(horizontal,
                intro = {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        OnboardingHero(Icons.Default.LocationOn, compact)
                        OnboardingHeading(R.string.onboarding_welcome_title, R.string.onboarding_welcome_subtitle, compact)
                    }
                },
                content = {
                    OnboardingCard {
                        OnboardingBenefit(Icons.Default.NearMe, R.string.onboarding_nearby_title)
                        OnboardingBenefit(Icons.Default.Tune, R.string.onboarding_match_title)
                        OnboardingBenefit(Icons.AutoMirrored.Filled.DirectionsWalk, R.string.onboarding_route_title)
                    }
                })
            1 -> {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    OnboardingPair(horizontal,
                        intro = {
                            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                OnboardingHeading(R.string.needs_onboarding_title, R.string.needs_onboarding_subtitle, true)
                                if (horizontal) NeedsFootnote()
                            }
                        },
                        content = {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    NeedOption(Icons.Default.Payments, R.string.onboarding_need_free, checked = profile.needsFreeOnly, compact = compact, modifier = Modifier.weight(1f).fillMaxHeight()) { onProfileChange(profile.copy(needsFreeOnly = it)) }
                                    NeedOption(Icons.AutoMirrored.Filled.Accessible, R.string.onboarding_need_wheelchair, checked = profile.needsWheelchair, compact = compact, modifier = Modifier.weight(1f).fillMaxHeight()) { onProfileChange(profile.copy(needsWheelchair = it)) }
                                }
                                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    NeedOption(Icons.Default.ChildFriendly, R.string.onboarding_need_baby, checked = profile.needsBabyChanging, compact = compact, modifier = Modifier.weight(1f).fillMaxHeight()) { onProfileChange(profile.copy(needsBabyChanging = it)) }
                                    NeedOption(Icons.Default.MoneyOff, R.string.onboarding_need_sympathetic, checked = profile.needsSympathetic, compact = compact, modifier = Modifier.weight(1f).fillMaxHeight()) { onProfileChange(profile.copy(needsSympathetic = it)) }
                                }
                                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    NeedOption(Icons.Default.Hotel, R.string.onboarding_need_changing_places, R.string.onboarding_need_changing_places_detail, profile.needsChangingPlaces, compact, Modifier.weight(1f).fillMaxHeight()) { onProfileChange(profile.copy(needsChangingPlaces = it)) }
                                    NeedOption(Icons.Default.MedicalServices, R.string.onboarding_need_ostomy, R.string.onboarding_need_ostomy_detail, profile.needsOstomyFriendly, compact, Modifier.weight(1f).fillMaxHeight()) { onProfileChange(profile.copy(needsOstomyFriendly = it)) }
                                }
                                val hasSelection = with(profile) {
                                    needsFreeOnly || needsWheelchair || needsBabyChanging ||
                                        needsSympathetic || needsChangingPlaces || needsOstomyFriendly
                                }
                                if (hasSelection) NeedsConsent(consented, onConsentChange)
                            }
                        })
                    if (!horizontal) NeedsFootnote()
                }
            }
            2 -> OnboardingPair(horizontal,
                intro = {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        OnboardingHero(Icons.Default.MyLocation, compact)
                        OnboardingHeading(R.string.onboarding_location_title, R.string.onboarding_location_subtitle, compact)
                    }
                },
                content = {
                    OnboardingCard {
                        OnboardingBenefit(Icons.Default.Search, R.string.onboarding_without_location_title, R.string.onboarding_without_location_detail)
                    }
                })
        }
    }
}

@Composable
private fun OnboardingPair(horizontal: Boolean, intro: @Composable () -> Unit, content: @Composable () -> Unit) {
    if (horizontal) {
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(20.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { intro() }
            Box(Modifier.weight(1f)) { content() }
        }
    } else {
        Column(modifier = Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            intro()
            content()
        }
    }
}

@Composable
private fun NeedsFootnote() {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.onboarding_filter_hint), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Lock, contentDescription = null, modifier = Modifier.size(12.dp))
            Text(stringResource(R.string.onboarding_private), style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun NeedsConsent(consented: Boolean, onChange: (Boolean) -> Unit) {
    Column(modifier = Modifier.fillMaxWidth().padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        LegalLinksText(template = R.string.needs_consent_text)
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .toggleable(value = consented, role = Role.Checkbox, onValueChange = onChange),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Checkbox(checked = consented, onCheckedChange = null)
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.needs_consent_agree), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun OnboardingActions(step: Int, hasSelection: Boolean, needsConsent: Boolean, hasLocationAccess: Boolean, waitingForPermission: Boolean, onNext: () -> Unit, onSkip: () -> Unit, modifier: Modifier) {
    Column(
        modifier = modifier.widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = 20.dp).padding(top = 8.dp, bottom = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Button(onClick = onNext, enabled = !waitingForPermission && !(step == 1 && needsConsent),
            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp), shape = RoundedCornerShape(14.dp)) {
            Text(stringResource(when (step) {
                0 -> R.string.onboarding_get_started
                1 -> if (hasSelection) R.string.onboarding_apply_needs else R.string.onboarding_continue
                else -> if (hasLocationAccess) R.string.needs_onboarding_show_map else R.string.onboarding_allow_location
            }), fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            Spacer(Modifier.width(8.dp))
            if (waitingForPermission) {
                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
            } else {
                Icon(Icons.AutoMirrored.Filled.ArrowForward, contentDescription = null, modifier = Modifier.size(20.dp))
            }
        }
        if (step > 0) {
            TextButton(onClick = onSkip, enabled = !waitingForPermission,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(stringResource(if (step == 1) R.string.onboarding_skip_needs else R.string.onboarding_skip_location))
            }
        } else {
            Text(stringResource(R.string.onboarding_no_account), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 8.dp))
        }
    }
}

@Composable
private fun OnboardingHero(icon: ImageVector, compact: Boolean) {
    Surface(modifier = Modifier.size(if (compact) 72.dp else 88.dp).rotate(-5f), shape = RoundedCornerShape(26.dp),
        color = MaterialTheme.colorScheme.primaryContainer) {
        Box(contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.size(if (compact) 40.dp else 48.dp))
        }
    }
}

@Composable
private fun OnboardingHeading(title: Int, subtitle: Int, compact: Boolean) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(title), style = if (compact) MaterialTheme.typography.titleLarge else MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center, modifier = Modifier.semantics { heading() })
        Text(stringResource(subtitle), style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
    }
}

@Composable
private fun OnboardingCard(content: @Composable ColumnScope.() -> Unit) {
    Surface(modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
    }
}

@Composable
private fun OnboardingBenefit(icon: ImageVector, title: Int, detail: Int? = null) {
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(28.dp))
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(stringResource(title), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            if (detail != null) Text(stringResource(detail), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun NeedOption(icon: ImageVector, title: Int, detail: Int? = null, checked: Boolean, compact: Boolean, modifier: Modifier, onChange: (Boolean) -> Unit) {
    Surface(
        checked = checked, onCheckedChange = onChange,
        modifier = modifier.heightIn(min = if (compact) 66.dp else 78.dp),
        shape = RoundedCornerShape(16.dp),
        color = if (checked) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer,
        border = if (checked) BorderStroke(1.5.dp, MaterialTheme.colorScheme.primary) else null
    ) {
        Row(modifier = Modifier.padding(10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(title), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    Icon(if (checked) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked, contentDescription = null,
                        tint = if (checked) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline, modifier = Modifier.size(14.dp))
                }
                if (detail != null) Text(stringResource(detail), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
