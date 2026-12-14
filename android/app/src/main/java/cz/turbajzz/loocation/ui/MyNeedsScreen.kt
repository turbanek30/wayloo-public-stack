package cz.turbajzz.loocation.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.MedicalCondition
import cz.turbajzz.loocation.models.MyNeedsProfile
import cz.turbajzz.loocation.ui.components.LegalLinksText
import cz.turbajzz.loocation.utils.PreferenceManager

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MyNeedsScreen(
    onBack: () -> Unit,
    onProfileUpdated: () -> Unit
) {
    var profile by remember { mutableStateOf(PreferenceManager.getMyNeedsProfile()) }
    var showDeleteConfirm by remember { mutableStateOf(false) }

    fun save(updated: MyNeedsProfile) {
        // Nothing about the user's health is stored before explicit consent (art. 9 GDPR).
        if (!updated.consentGiven) return
        profile = applyConditionDefaults(updated)
        PreferenceManager.saveMyNeedsProfile(profile)
        onProfileUpdated()
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text(stringResource(R.string.needs_delete_title)) },
            text = { Text(stringResource(R.string.needs_delete_message)) },
            confirmButton = {
                TextButton(onClick = {
                    PreferenceManager.clearMyNeedsProfile()
                    profile = MyNeedsProfile()
                    onProfileUpdated()
                    showDeleteConfirm = false
                }) {
                    Text(stringResource(R.string.needs_delete_confirm), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(stringResource(android.R.string.cancel))
                }
            }
        )
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            CenterAlignedTopAppBar(
                title = {
                    Text(
                        stringResource(R.string.needs_nav_title),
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
                }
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
            if (!profile.consentGiven) {
                item {
                    SettingsCard {
                        Column(
                            modifier = Modifier.padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Text(
                                stringResource(R.string.needs_consent_title),
                                style = MaterialTheme.typography.titleMedium,
                                color = MaterialTheme.colorScheme.onSurface
                            )
                            LegalLinksText(
                                template = R.string.needs_consent_text,
                                style = MaterialTheme.typography.bodyMedium
                            )
                            Button(
                                onClick = { save(profile.copy(consentGiven = true)) },
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text(stringResource(R.string.needs_consent_agree))
                            }
                        }
                    }
                }
            }

            // The profile controls only appear once the user has consented.
            if (profile.consentGiven) item {
                SettingsSectionHeader(stringResource(R.string.needs_condition_header))
                SettingsCard {
                    Column {
                        MedicalCondition.entries.forEach { condition ->
                            LanguageItem(
                                label = conditionLabel(condition),
                                isSelected = profile.condition == condition,
                                onClick = { save(profile.copy(condition = condition)) }
                            )
                        }
                    }
                }
            }

            if (profile.consentGiven) item {
                SettingsSectionHeader(stringResource(R.string.needs_requirements_header))
                SettingsCard {
                    Column {
                        NeedsToggleRow(
                            label = stringResource(R.string.needs_changing_places),
                            checked = profile.needsChangingPlaces,
                            onCheckedChange = { save(profile.copy(needsChangingPlaces = it)) }
                        )
                        NeedsToggleRow(
                            label = stringResource(R.string.needs_ostomy),
                            checked = profile.needsOstomyFriendly,
                            onCheckedChange = { save(profile.copy(needsOstomyFriendly = it)) }
                        )
                        NeedsToggleRow(
                            label = stringResource(R.string.needs_sympathetic),
                            checked = profile.needsSympathetic,
                            onCheckedChange = { save(profile.copy(needsSympathetic = it)) }
                        )
                        NeedsToggleRow(
                            label = stringResource(R.string.needs_baby),
                            checked = profile.needsBabyChanging,
                            onCheckedChange = { save(profile.copy(needsBabyChanging = it)) }
                        )
                        NeedsToggleRow(
                            label = stringResource(R.string.needs_wheelchair),
                            checked = profile.needsWheelchair,
                            onCheckedChange = { save(profile.copy(needsWheelchair = it)) }
                        )
                        NeedsToggleRow(
                            label = stringResource(R.string.needs_free),
                            checked = profile.needsFreeOnly,
                            onCheckedChange = { save(profile.copy(needsFreeOnly = it)) }
                        )
                    }
                }
            }

            if (profile.consentGiven) item {
                SettingsSectionHeader(stringResource(R.string.needs_auto_filter))
                SettingsCard {
                    NeedsToggleRow(
                        label = stringResource(R.string.needs_auto_filter),
                        checked = profile.isEnabled,
                        onCheckedChange = { save(profile.copy(isEnabled = it)) }
                    )
                }
            }

            item {
                Text(
                    text = stringResource(R.string.needs_privacy_note),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 4.dp)
                )
            }

            item {
                TextButton(onClick = { showDeleteConfirm = true }) {
                    Text(
                        stringResource(R.string.needs_delete_button),
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.labelLarge
                    )
                }
            }
        }
    }
}

@Composable
private fun NeedsToggleRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            label,
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f)
        )
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            colors = SwitchDefaults.colors(
                checkedThumbColor = Color.White,
                checkedTrackColor = MaterialTheme.colorScheme.primary
            )
        )
    }
}

@Composable
private fun conditionLabel(condition: MedicalCondition): String = when (condition) {
    MedicalCondition.NONE -> stringResource(R.string.condition_none)
    MedicalCondition.IBD -> stringResource(R.string.condition_ibd)
    MedicalCondition.CROHNS -> stringResource(R.string.condition_crohns)
    MedicalCondition.COLITIS -> stringResource(R.string.condition_colitis)
    MedicalCondition.OSTOMY -> stringResource(R.string.condition_ostomy)
    MedicalCondition.PREGNANCY -> stringResource(R.string.condition_pregnancy)
    MedicalCondition.OTHER -> stringResource(R.string.condition_other)
}

private fun applyConditionDefaults(profile: MyNeedsProfile): MyNeedsProfile = when (profile.condition) {
    MedicalCondition.PREGNANCY -> profile.copy(needsBabyChanging = true)
    MedicalCondition.IBD, MedicalCondition.CROHNS, MedicalCondition.COLITIS -> profile.copy(needsSympathetic = true)
    MedicalCondition.OSTOMY -> profile.copy(needsOstomyFriendly = true)
    MedicalCondition.NONE, MedicalCondition.OTHER -> profile
}
