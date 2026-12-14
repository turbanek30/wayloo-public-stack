package cz.turbajzz.loocation

import android.annotation.SuppressLint
import android.os.Bundle
import androidx.appcompat.app.AppCompatActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddLocationAlt
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.filled.Map
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.AddLocationAlt
import androidx.compose.material.icons.outlined.Map
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.ui.AddRestroomScreen
import cz.turbajzz.loocation.ui.MapScreen
import cz.turbajzz.loocation.ui.MyNeedsScreen
import cz.turbajzz.loocation.ui.ProfileScreen
import cz.turbajzz.loocation.ui.SearchScreen
import cz.turbajzz.loocation.ui.theme.LooCationTheme
import androidx.lifecycle.viewmodel.compose.viewModel
import cz.turbajzz.loocation.viewmodel.MapViewModel
import cz.turbajzz.loocation.viewmodel.AuthViewModel
import cz.turbajzz.loocation.ui.LoginScreen
import cz.turbajzz.loocation.ui.SettingsScreen
import androidx.compose.ui.platform.LocalContext
import androidx.credentials.CustomCredential
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.android.libraries.identity.googleid.GoogleIdTokenParsingException
import kotlinx.coroutines.launch
import com.telemetrydeck.sdk.TelemetryDeck
import cz.turbajzz.loocation.map.ProManager
import cz.turbajzz.loocation.models.hasProAccess
import cz.turbajzz.loocation.utils.Analytics

class MainActivity : AppCompatActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        cz.turbajzz.loocation.utils.PreferenceManager.init(this)
        ProManager.configure(application, BuildConfig.REVENUECAT_KEY)

        val builder = TelemetryDeck.Builder()
            .appID(BuildConfig.TELEMETRYDECK_APP_ID)
        TelemetryDeck.start(this.application, builder)
        TelemetryDeck.signal(Analytics.APP_LAUNCHED)

        enableEdgeToEdge()
        setContent {
            LooCationTheme {
                LooCationApp()
            }
        }
    }
}

@Composable
fun LooCationApp() {
    var currentDestination by rememberSaveable { mutableStateOf(AppDestinations.HOME) }
    var myNeedsBackDestination by rememberSaveable { mutableStateOf(AppDestinations.SETTINGS) }
    val mapViewModel: MapViewModel = viewModel()
    val authViewModel: AuthViewModel = viewModel()
    val authState by authViewModel.uiState.collectAsState()
    val debugProMapStyleOverride by cz.turbajzz.loocation.utils.PreferenceManager.debugProMapStyleOverride.collectAsState()
    val isProRevenueCat by ProManager.isPro.collectAsState()
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()
    val googleServerClientId = remember(context) { resolveGoogleServerClientId(context) }
    val googleSignInNotConfiguredMessage = stringResource(R.string.google_sign_in_not_configured)
    val googleSignInUnavailableMessage = stringResource(R.string.google_sign_in_unavailable)
    val isPro = if (cz.turbajzz.loocation.utils.ProVisibility.ENABLED) {
        authState.session?.user?.hasProAccess == true || isProRevenueCat || debugProMapStyleOverride
    } else {
        true
    }
    var showPaywall by rememberSaveable { mutableStateOf(false) }
    var showRebrandIntro by remember {
        mutableStateOf(!cz.turbajzz.loocation.utils.PreferenceManager.hasSeenRebrandIntro())
    }
    var showNeedsOnboarding by remember {
        mutableStateOf(!cz.turbajzz.loocation.utils.PreferenceManager.hasSeenNeedsOnboarding())
    }

    LaunchedEffect(Unit) {
        ProManager.checkProStatus()
    }

    val launchGoogleSignIn: () -> Unit = {
        coroutineScope.launch {
            val serverClientId = googleServerClientId
                ?: return@launch authViewModel.setGoogleSignInError(
                    googleSignInNotConfiguredMessage
                )
            try {
                val credentialManager = CredentialManager.create(context)
                val googleIdOption = GetGoogleIdOption.Builder()
                    .setFilterByAuthorizedAccounts(false)
                    .setServerClientId(serverClientId)
                    .build()
                val request = GetCredentialRequest.Builder()
                    .addCredentialOption(googleIdOption)
                    .build()
                val result = credentialManager.getCredential(context, request)
                val googleCredential = result.credential.toGoogleIdTokenCredential()
                authViewModel.signInWithGoogle(
                    idToken = googleCredential.idToken,
                    fullName = googleCredential.displayName
                )
            } catch (e: androidx.credentials.exceptions.GetCredentialCancellationException) {
                android.util.Log.w("LooCationGoogle", "Cancelled: ${e.javaClass.simpleName} | type=${e.type} | msg=${e.message}", e)
            } catch (e: androidx.credentials.exceptions.NoCredentialException) {
                android.util.Log.e("LooCationGoogle", "NoCredential: ${e.javaClass.simpleName} | type=${e.type} | msg=${e.message}", e)
                authViewModel.setGoogleSignInError(googleSignInUnavailableMessage)
            } catch (e: Exception) {
                android.util.Log.e("LooCationGoogle", "Sign-in failed: ${e.javaClass.name} | msg=${e.message}", e)
                authViewModel.setGoogleSignInError("${e.javaClass.simpleName}: ${e.localizedMessage}")
            }
        }
    }

    if (showNeedsOnboarding) {
        cz.turbajzz.loocation.ui.NeedsOnboardingScreen(onFinish = { saved ->
            cz.turbajzz.loocation.utils.PreferenceManager.markRebrandIntroSeen()
            cz.turbajzz.loocation.utils.PreferenceManager.markNeedsOnboardingSeen()
            showRebrandIntro = false
            if (saved) mapViewModel.reloadPreferences()
            showNeedsOnboarding = false
        })
        return
    }

    Box(modifier = Modifier.fillMaxSize()) {
        // Content
        Box(modifier = Modifier.fillMaxSize()) {
            when (currentDestination) {
                AppDestinations.HOME -> MapScreen(
                    onSearchClick = { currentDestination = AppDestinations.SEARCH },
                    onNavigateToProfile = { currentDestination = AppDestinations.PROFILE },
                    viewModel = mapViewModel,
                    authViewModel = authViewModel,
                    isPro = isPro,
                    onShowPaywall = { showPaywall = true }
                )
                AppDestinations.SEARCH -> SearchScreen(
                    onNavigateBack = { currentDestination = AppDestinations.HOME },
                    onSelectToilet = { toilet ->
                        mapViewModel.openToiletFromSearch(toilet)
                        currentDestination = AppDestinations.HOME
                        mapViewModel.centerOnToilet(toilet)
                    },
                    viewModel = mapViewModel
                )
                AppDestinations.ADD -> {
                    val mapState by mapViewModel.uiState.collectAsState()
                    if (authState.session != null) {
                        AddRestroomScreen(
                            authViewModel = authViewModel,
                            onCancel = { currentDestination = AppDestinations.HOME },
                            onSaveSuccess = { 
                                currentDestination = AppDestinations.HOME
                                mapViewModel.refreshMap()
                            },
                            initialUserLocation = mapState.mapCenter,
                            isPro = isPro
                        )
                    } else {
                        LoginScreen(
                            viewModel = authViewModel,
                            onGoogleSignInClick = launchGoogleSignIn,
                            showGoogleSignIn = true
                        )
                    }
                }
                AppDestinations.PROFILE -> {
                    if (authState.session != null) {
                        ProfileScreen(
                            authViewModel = authViewModel,
                            onSettingsClick = { currentDestination = AppDestinations.SETTINGS },
                            onMyNeedsClick = {
                                myNeedsBackDestination = AppDestinations.PROFILE
                                currentDestination = AppDestinations.MY_NEEDS
                            }
                        )
                    } else {
                        LoginScreen(
                            viewModel = authViewModel,
                            onGoogleSignInClick = launchGoogleSignIn,
                            showGoogleSignIn = true
                        )
                    }
                }

                AppDestinations.SETTINGS -> {
                    SettingsScreen(
                        authViewModel = authViewModel,
                        onBack = { currentDestination = AppDestinations.PROFILE },
                        onMyNeedsClick = {
                            myNeedsBackDestination = AppDestinations.SETTINGS
                            currentDestination = AppDestinations.MY_NEEDS
                        },
                        onRefreshMap = {
                            mapViewModel.refreshMap()
                            currentDestination = AppDestinations.HOME
                        }
                    )
                }

                AppDestinations.MY_NEEDS -> {
                    MyNeedsScreen(
                        onBack = { currentDestination = myNeedsBackDestination },
                        onProfileUpdated = { mapViewModel.reloadPreferences() }
                    )
                }
            }
        }

        if (showPaywall) {
            cz.turbajzz.loocation.ui.PaywallScreen(onDismiss = { showPaywall = false })
        }

        FloatingNavBar(
            current = currentDestination,
            onSelect = { currentDestination = it },
            modifier = Modifier.align(Alignment.BottomCenter)
        )

        if (showRebrandIntro) {
            cz.turbajzz.loocation.ui.RebrandIntroDialog(onContinue = {
                cz.turbajzz.loocation.utils.PreferenceManager.markRebrandIntroSeen()
                showRebrandIntro = false
            })
        }
    }
}

/** Floating pill bar: icon in a tonal indicator plus a label, as in Material 3. */
@Composable
private fun FloatingNavBar(
    current: AppDestinations,
    onSelect: (AppDestinations) -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier
            .navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 8.dp)
            .fillMaxWidth()
            .height(68.dp),
        shape = RoundedCornerShape(34.dp),
        color = MaterialTheme.colorScheme.surface,
        shadowElevation = 10.dp,
        border = BorderStroke(0.5.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            AppDestinations.bottomBarEntries.forEach { destination ->
                FloatingNavItem(
                    destination = destination,
                    selected = current == destination,
                    onClick = { onSelect(destination) },
                    modifier = Modifier.weight(1f)
                )
            }
        }
    }
}

@Composable
private fun FloatingNavItem(
    destination: AppDestinations,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val indicatorColor by animateColorAsState(
        if (selected) MaterialTheme.colorScheme.secondaryContainer else Color.Transparent,
        label = "navIndicator"
    )
    val contentColor by animateColorAsState(
        if (selected) MaterialTheme.colorScheme.onSecondaryContainer
        else MaterialTheme.colorScheme.onSurfaceVariant,
        label = "navContent"
    )
    Column(
        modifier = modifier
            .fillMaxHeight()
            .padding(vertical = 4.dp)
            .clip(RoundedCornerShape(26.dp))
            .selectable(selected = selected, role = Role.Tab, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Box(
            modifier = Modifier
                .size(width = 56.dp, height = 30.dp)
                .background(indicatorColor, CircleShape),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = if (selected) destination.selectedIcon else destination.icon,
                contentDescription = null,
                tint = contentColor,
                modifier = Modifier.size(22.dp)
            )
        }
        Spacer(Modifier.height(2.dp))
        Text(
            text = stringResource(destination.labelRes),
            style = MaterialTheme.typography.labelMedium,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
            color = contentColor,
            maxLines = 1
        )
    }
}

@Composable
fun PlaceholderScreen(name: String) {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = "$name Screen Placeholder",
            color = MaterialTheme.colorScheme.onBackground
        )
    }
}

enum class AppDestinations(
    val labelRes: Int,
    val icon: ImageVector,
    val selectedIcon: ImageVector = icon,
) {
    HOME(R.string.nav_home, Icons.Outlined.Map, Icons.Filled.Map),
    SEARCH(R.string.nav_search, Icons.Outlined.Search, Icons.Filled.Search),
    ADD(R.string.nav_add, Icons.Outlined.AddLocationAlt, Icons.Filled.AddLocationAlt),
    PROFILE(R.string.nav_profile, Icons.Outlined.Person, Icons.Filled.Person),
    SETTINGS(R.string.nav_settings, Icons.Outlined.Settings, Icons.Filled.Settings),
    MY_NEEDS(R.string.needs_nav_title, Icons.Filled.EmojiEvents);

    companion object {
        val bottomBarEntries = listOf(HOME, SEARCH, ADD, PROFILE)
    }
}

@SuppressLint("DiscouragedApi")
private fun resolveGoogleServerClientId(context: android.content.Context): String? {
    BuildConfig.GOOGLE_SERVER_CLIENT_ID.takeIf { it.isNotBlank() }?.let { return it }
    val resourceId = context.resources.getIdentifier("default_web_client_id", "string", context.packageName)
    if (resourceId == 0) return null
    return context.getString(resourceId).takeIf { it.isNotBlank() }
}

private fun androidx.credentials.Credential.toGoogleIdTokenCredential(): GoogleIdTokenCredential {
    return when (this) {
        is CustomCredential -> {
            if (type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) {
                throw IllegalStateException("Unsupported credential type: $type")
            }
            try {
                GoogleIdTokenCredential.createFrom(data)
            } catch (e: GoogleIdTokenParsingException) {
                throw IllegalStateException("Failed to parse Google ID token credential", e)
            }
        }
        else -> throw IllegalStateException("Unsupported credential class: ${this::class.java.name}")
    }
}
