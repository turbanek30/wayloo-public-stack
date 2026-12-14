package cz.turbajzz.loocation.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.filled.WorkspacePremium
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.ui.res.stringResource
import androidx.core.os.LocaleListCompat
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.viewmodel.AuthViewModel
import android.content.Intent
import androidx.core.net.toUri
import androidx.compose.ui.platform.LocalContext
import cz.turbajzz.loocation.BuildConfig
import cz.turbajzz.loocation.map.AndroidMapConfiguration
import cz.turbajzz.loocation.map.ProManager
import cz.turbajzz.loocation.utils.PreferenceManager

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    authViewModel: AuthViewModel,
    onBack: () -> Unit,
    onMyNeedsClick: () -> Unit,
    onRefreshMap: () -> Unit
) {
    val authState by authViewModel.uiState.collectAsState()
    val user = authState.session?.user
    val context = LocalContext.current
    val myNeedsProfile = PreferenceManager.getMyNeedsProfile()
    val supportEmailSubject = stringResource(R.string.support_email_subject)
    val sendEmailChooserTitle = stringResource(R.string.action_send_email)
    val appLocales = AppCompatDelegate.getApplicationLocales()
    val debugProMapStyleOverride by PreferenceManager.debugProMapStyleOverride.collectAsState()
    val proStyleConfigured = AndroidMapConfiguration.hasProStyleConfigured()
    val isPro by ProManager.isPro.collectAsState()

    var displayName by remember { mutableStateOf(user?.userMetadata?.name ?: "") }
    var showNameOnContributions = authState.showAuthorName
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showPaywall by remember { mutableStateOf(false) }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            CenterAlignedTopAppBar(
                title = {
                    Text(
                        stringResource(R.string.settings_title),
                        style = MaterialTheme.typography.titleLarge
                    )
                },
                actions = {
                    TextButton(onClick = onBack) {
                        Text(
                            stringResource(R.string.settings_done),
                            color = MaterialTheme.colorScheme.primary,
                            style = MaterialTheme.typography.labelLarge
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.background,
                    titleContentColor = MaterialTheme.colorScheme.onSurface
                )
            )
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp)
        ) {
            // Section: Account
            item {
                SettingsSectionHeader(stringResource(R.string.settings_account))
                SettingsCard {
                    Column(modifier = Modifier.padding(16.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column {
                                Text(stringResource(R.string.settings_signed_in_as), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text(user?.email ?: "", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                            }
                            Button(
                                onClick = { authViewModel.signOut() },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.1f),
                                    contentColor = MaterialTheme.colorScheme.primary
                                ),
                                shape = MaterialTheme.shapes.small,
                                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)
                            ) {
                                Text(stringResource(R.string.settings_sign_out))
                            }
                        }
                        
                        Spacer(Modifier.height(16.dp))
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                        Spacer(Modifier.height(16.dp))
                        
                        Text(stringResource(R.string.settings_display_name), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            TextField(
                                value = displayName,
                                onValueChange = { displayName = it },
                                modifier = Modifier.weight(1f),
                                colors = TextFieldDefaults.colors(
                                    focusedContainerColor = Color.Transparent,
                                    unfocusedContainerColor = Color.Transparent,
                                    disabledContainerColor = Color.Transparent,
                                    unfocusedIndicatorColor = Color.Transparent,
                                    focusedIndicatorColor = Color.Transparent
                                ),
                                placeholder = { Text(stringResource(R.string.settings_enter_name)) },
                                singleLine = true
                            )
                            Button(
                                onClick = { authViewModel.updateDisplayName(displayName) },
                                enabled = displayName != (user?.userMetadata?.name ?: "") && !authState.isLoading,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = MaterialTheme.colorScheme.surfaceVariant,
                                    contentColor = MaterialTheme.colorScheme.onSurface
                                ),
                                shape = MaterialTheme.shapes.small
                            ) {
                                if (authState.isLoading) {
                                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                                } else {
                                    Text(stringResource(R.string.settings_save))
                                }
                            }
                        }
                    }
                }
            }

            // Section: Pro
            if (cz.turbajzz.loocation.utils.ProVisibility.ENABLED) item {
                SettingsCard(onClick = { showPaywall = true }) {
                    Row(
                        modifier = Modifier.padding(16.dp).fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                            Icon(
                                Icons.Default.WorkspacePremium,
                                contentDescription = null,
                                tint = if (isPro) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.secondary,
                                modifier = Modifier.size(24.dp)
                            )
                            Spacer(Modifier.width(16.dp))
                            Column {
                                Text(
                                    stringResource(R.string.pro_paywall_settings_entry),
                                    fontWeight = FontWeight.Bold
                                )
                                Text(
                                    if (isPro) stringResource(R.string.pro_paywall_pro_active)
                                    else stringResource(R.string.pro_paywall_settings_subtitle),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        if (isPro) {
                            Surface(
                                shape = RoundedCornerShape(999.dp),
                                color = MaterialTheme.colorScheme.tertiary
                            ) {
                                Text(
                                    text = stringResource(R.string.status_active),
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                                    color = MaterialTheme.colorScheme.onPrimary,
                                    style = MaterialTheme.typography.labelSmall
                                )
                            }
                        } else {
                            Icon(Icons.Default.ChevronRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }

            // Section: Privacy
            item {
                SettingsSectionHeader(stringResource(R.string.settings_privacy))
                SettingsCard {
                    Row(
                        modifier = Modifier.padding(16.dp).fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(stringResource(R.string.settings_show_name), fontWeight = FontWeight.Bold)
                            Text(stringResource(R.string.settings_show_name_desc), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Switch(
                            checked = showNameOnContributions,
                            onCheckedChange = { authViewModel.setShowAuthorName(it) },
                            colors = SwitchDefaults.colors(
                                checkedThumbColor = Color.White,
                                checkedTrackColor = MaterialTheme.colorScheme.primary
                            )
                        )
                    }
                }
            }

            item {
                SettingsSectionHeader(stringResource(R.string.settings_health))
                SettingsCard(onClick = onMyNeedsClick) {
                    Row(
                        modifier = Modifier.padding(16.dp).fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(stringResource(R.string.needs_nav_title), fontWeight = FontWeight.Bold)
                            Text(stringResource(R.string.needs_subtitle), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (myNeedsProfile.isActive) {
                            Surface(
                                shape = RoundedCornerShape(999.dp),
                                color = MaterialTheme.colorScheme.tertiary
                            ) {
                                Text(
                                    text = stringResource(R.string.status_active),
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                                    color = MaterialTheme.colorScheme.onPrimary,
                                    style = MaterialTheme.typography.labelSmall
                                )
                            }
                        }
                    }
                }
            }

            // Section: System
            item {
                SettingsSectionHeader(stringResource(R.string.settings_system))
                SettingsCard {
                    Column {
                        Row(
                            modifier = Modifier
                                .padding(16.dp)
                                .fillMaxWidth()
                                .clickable(onClick = onRefreshMap),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Default.Refresh, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                            Spacer(Modifier.width(16.dp))
                            Text(stringResource(R.string.settings_refresh_map), fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
                        }
                        if (BuildConfig.DEBUG) {
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                            Row(
                                modifier = Modifier
                                    .padding(16.dp)
                                    .fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(stringResource(R.string.debug_pro_map_style), fontWeight = FontWeight.Bold)
                                    Text(
                                        stringResource(R.string.debug_pro_map_style_desc),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        stringResource(
                                            if (proStyleConfigured) {
                                                R.string.debug_pro_map_style_ready
                                            } else {
                                                R.string.debug_pro_map_style_missing_key
                                            }
                                        ),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = if (proStyleConfigured) {
                                            MaterialTheme.colorScheme.onSurfaceVariant
                                        } else {
                                            MaterialTheme.colorScheme.error
                                        }
                                    )
                                }
                                Switch(
                                    checked = debugProMapStyleOverride,
                                    onCheckedChange = { PreferenceManager.setDebugProMapStyleOverride(it) },
                                    colors = SwitchDefaults.colors(
                                        checkedThumbColor = Color.White,
                                        checkedTrackColor = MaterialTheme.colorScheme.primary
                                    )
                                )
                            }
                        }
                    }
                }
            }

            // Section: Language
            item {
                SettingsSectionHeader(stringResource(R.string.settings_language))
                SettingsCard {
                    Column {
                        LanguageItem(
                            label = stringResource(R.string.settings_language_system),
                            isSelected = appLocales.isEmpty,
                            onClick = {
                                AppCompatDelegate.setApplicationLocales(LocaleListCompat.getEmptyLocaleList())
                            }
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                        LanguageItem(
                            label = "English",
                            isSelected = appLocales.toLanguageTags().contains("en"),
                            onClick = {
                                val appLocale: LocaleListCompat = LocaleListCompat.forLanguageTags("en")
                                AppCompatDelegate.setApplicationLocales(appLocale)
                            }
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                        LanguageItem(
                            label = "Čeština",
                            isSelected = appLocales.toLanguageTags().contains("cs"),
                            onClick = {
                                val appLocale: LocaleListCompat = LocaleListCompat.forLanguageTags("cs")
                                AppCompatDelegate.setApplicationLocales(appLocale)
                            }
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                        LanguageItem(
                            label = "Português",
                            isSelected = appLocales.toLanguageTags().contains("pt"),
                            onClick = {
                                val appLocale: LocaleListCompat = LocaleListCompat.forLanguageTags("pt")
                                AppCompatDelegate.setApplicationLocales(appLocale)
                            }
                        )
                    }
                }
            }

            // Section: Support
            item {
                SettingsSectionHeader(stringResource(R.string.section_support))
                SettingsCard {
                    LegalItem(
                        icon = Icons.Default.Email,
                        label = stringResource(R.string.action_contact_support),
                        onClick = {
                            val intent = Intent(Intent.ACTION_SENDTO).apply {
                                data = "mailto:support@urinomapa.com".toUri()
                                putExtra(Intent.EXTRA_SUBJECT, supportEmailSubject)
                                putExtra(Intent.EXTRA_TEXT, "\n\n--- Device Info ---\nApp Version: ${BuildConfig.VERSION_NAME}\nOS: Android ${android.os.Build.VERSION.RELEASE}")
                            }
                            try {
                                context.startActivity(Intent.createChooser(intent, sendEmailChooserTitle))
                            } catch (e: Exception) {
                                // Fallback
                            }
                        }
                    )
                }
            }

            // Section: Legal
            item {
                SettingsSectionHeader(stringResource(R.string.settings_legal))
                SettingsCard {
                    Column {
                        LegalItem(
                            icon = Icons.Default.Description,
                            label = stringResource(R.string.settings_privacy_policy),
                            onClick = {
                                val intent = Intent(Intent.ACTION_VIEW, cz.turbajzz.loocation.utils.LegalLinks.privacyPolicy.toUri())
                                context.startActivity(intent)
                            }
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                        LegalItem(
                            icon = Icons.AutoMirrored.Filled.ListAlt,
                            label = stringResource(R.string.settings_terms),
                            onClick = {
                                val intent = Intent(Intent.ACTION_VIEW, cz.turbajzz.loocation.utils.LegalLinks.terms.toUri())
                                context.startActivity(intent)
                            }
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outline)
                        LegalItem(
                            icon = Icons.Default.Description,
                            label = stringResource(R.string.settings_data_sources),
                            onClick = {
                                val intent = Intent(Intent.ACTION_VIEW, cz.turbajzz.loocation.utils.LegalLinks.dataSources.toUri())
                                context.startActivity(intent)
                            }
                        )
                    }
                }
            }

            // Section: Danger Zone
            item {
                SettingsSectionHeader(stringResource(R.string.settings_danger))
                SettingsCard(onClick = { showDeleteConfirm = true }) {
                    Row(
                        modifier = Modifier.padding(16.dp).fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Default.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.error)
                        Spacer(Modifier.width(16.dp))
                        Text(stringResource(R.string.settings_delete_account), fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.error)
                    }
                }
            }
        }
    }

    if (showPaywall) {
        PaywallScreen(onDismiss = { showPaywall = false })
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text(stringResource(R.string.settings_delete_confirm_title), fontWeight = FontWeight.Bold) },
            text = {
                Text(stringResource(R.string.settings_delete_confirm_desc))
            },
            confirmButton = {
                Button(
                    onClick = {
                        authViewModel.deleteAccount()
                        showDeleteConfirm = false
                        onBack()
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error),
                    shape = MaterialTheme.shapes.small
                ) {
                    Text(stringResource(R.string.settings_delete_button))
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(stringResource(R.string.settings_cancel))
                }
            }
        )
    }
}

@Composable
fun SettingsSectionHeader(text: String) {
    Text(
        text = text.uppercase(),
        modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
        style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.primary
    )
}

@Composable
fun SettingsCard(onClick: (() -> Unit)? = null, content: @Composable () -> Unit) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        onClick = onClick ?: {},
        enabled = onClick != null,
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
    ) {
        content()
    }
}

@Composable
fun LegalItem(icon: ImageVector, label: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(16.dp))
        Text(
            text = label,
            modifier = Modifier.weight(1f),
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface
        )
        Icon(Icons.Default.ChevronRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun LanguageItem(label: String, isSelected: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Text(
            text = label,
            style = if (isSelected) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyLarge,
            color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
        )
        if (isSelected) {
            Icon(Icons.Default.Check, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        }
    }
}
