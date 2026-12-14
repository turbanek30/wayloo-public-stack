package cz.turbajzz.loocation.ui

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.turbajzz.loocation.R
import cz.turbajzz.loocation.models.ToiletDTO
import cz.turbajzz.loocation.models.ToiletStyle
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.models.VenueType
import cz.turbajzz.loocation.ui.components.LooChip
import cz.turbajzz.loocation.ui.components.icon
import cz.turbajzz.loocation.ui.components.localizedLabel
import cz.turbajzz.loocation.utils.CurrencyConfig
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditToiletSheet(
    toilet: ToiletDTO,
    isOwner: Boolean,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val repository = remember { cz.turbajzz.loocation.network.RetrofitClient.repository }
    val coroutineScope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var name by remember { mutableStateOf(toilet.name) }
    var note by remember { mutableStateOf(toilet.note ?: "") }
    val initialPriceValue = toilet.priceValue ?: 0.0
    val initialCurrency = toilet.currencyCode ?: CurrencyConfig.defaultCode()
    val initialSpec = CurrencyConfig.specOf(initialCurrency)
    var priceValue by remember { mutableStateOf(CurrencyConfig.snap(initialPriceValue.toFloat(), initialSpec)) }
    var currency by remember { mutableStateOf(initialCurrency) }
    var openFrom by remember { mutableStateOf(toilet.openFrom ?: "") }
    var openTo by remember { mutableStateOf(toilet.openTo ?: "") }
    var openFromWeekend by remember { mutableStateOf(toilet.openFromWeekend ?: "") }
    var openToWeekend by remember { mutableStateOf(toilet.openToWeekend ?: "") }
    var selectedType by remember { mutableStateOf(toilet.type) }
    var selectedStyle by remember { mutableStateOf(toilet.toiletStyle) }
    var selectedVenue by remember { mutableStateOf(toilet.venueType) }
    var hasBidet by remember { mutableStateOf(toilet.hasBidet) }
    var hasSink by remember { mutableStateOf(toilet.hasSink) }
    var wheelchair by remember { mutableStateOf(toilet.wheelchair) }
    var eurokey by remember { mutableStateOf(toilet.eurokey) }
    var babyChanging by remember { mutableStateOf(toilet.babyChanging) }
    var changingPlaces by remember { mutableStateOf(toilet.changingPlaces) }
    var ostomy by remember { mutableStateOf(toilet.ostomyFriendly) }
    var sympathetic by remember { mutableStateOf(toilet.sympathetic) }
    var isSubmitting by remember { mutableStateOf(false) }

    val trimmedName = name.trim()
    val hasChanges = trimmedName != toilet.name ||
        note.trim() != (toilet.note ?: "") ||
        priceValue.toDouble() != initialPriceValue ||
        currency != initialCurrency ||
        openFrom.trim() != (toilet.openFrom ?: "") ||
        openTo.trim() != (toilet.openTo ?: "") ||
        openFromWeekend.trim() != (toilet.openFromWeekend ?: "") ||
        openToWeekend.trim() != (toilet.openToWeekend ?: "") ||
        selectedType != toilet.type ||
        selectedStyle != toilet.toiletStyle ||
        selectedVenue != toilet.venueType ||
        hasBidet != toilet.hasBidet ||
        hasSink != toilet.hasSink ||
        wheelchair != toilet.wheelchair ||
        eurokey != toilet.eurokey ||
        babyChanging != toilet.babyChanging ||
        changingPlaces != toilet.changingPlaces ||
        ostomy != toilet.ostomyFriendly ||
        sympathetic != toilet.sympathetic

    val canSubmit = trimmedName.isNotBlank() && hasChanges && !isSubmitting
    val editSubmittedMsg = stringResource(if (isOwner) R.string.edit_saved else R.string.edit_submitted)
    val sheetTitle = stringResource(if (isOwner) R.string.edit_sheet_title_owner else R.string.edit_sheet_title)
    val submitLabel = stringResource(if (isOwner) R.string.edit_sheet_submit_owner else R.string.edit_sheet_submit)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        dragHandle = { BottomSheetDefaults.DragHandle() }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 40.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            // Header
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    sheetTitle,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.ExtraBold
                )
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = null)
                }
            }

            // Name (required)
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                label = { Text(stringResource(R.string.add_field_name)) },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
                isError = trimmedName.isBlank(),
                singleLine = true
            )

            // Type
            SectionLabel(stringResource(R.string.add_field_type))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                ToiletType.entries.forEach { type ->
                    LooChip(
                        label = type.localizedLabel(),
                        selected = selectedType == type,
                        onClick = { selectedType = type },
                        leadingIcon = type.icon
                    )
                }
            }

            // Venue
            SectionLabel(stringResource(R.string.venue_section))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LooChip(
                    label = stringResource(R.string.venue_none),
                    selected = selectedVenue == null,
                    onClick = { selectedVenue = null }
                )
                VenueType.entries.forEach { venue ->
                    LooChip(
                        label = venue.localizedLabel(),
                        selected = selectedVenue == venue,
                        onClick = { selectedVenue = venue },
                        leadingIcon = venue.icon
                    )
                }
            }

            // Note
            OutlinedTextField(
                value = note,
                onValueChange = { note = it },
                label = { Text(stringResource(R.string.add_field_note)) },
                placeholder = { Text(stringResource(R.string.add_field_note_placeholder)) },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
                minLines = 2
            )

            // Price
            SectionLabel(stringResource(R.string.edit_field_price))
            val spec = CurrencyConfig.specOf(currency)
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    text = if (priceValue <= 0f) stringResource(R.string.price_free)
                           else formatPrice(priceValue, currency),
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Bold,
                    color = if (priceValue <= 0f) MaterialTheme.colorScheme.primary
                            else MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.widthIn(min = 90.dp)
                )
                var currencyExpanded by remember { mutableStateOf(false) }
                Box {
                    Text(
                        currency,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.1f))
                            .clickable { currencyExpanded = true }
                            .padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                    DropdownMenu(
                        expanded = currencyExpanded,
                        onDismissRequest = { currencyExpanded = false }
                    ) {
                        CurrencyConfig.availableCurrencies().forEach { s ->
                            DropdownMenuItem(
                                text = { Text(s.code) },
                                onClick = {
                                    currency = s.code
                                    priceValue = CurrencyConfig.snap(priceValue, s)
                                    currencyExpanded = false
                                }
                            )
                        }
                    }
                }
            }
            Slider(
                value = priceValue,
                onValueChange = { priceValue = CurrencyConfig.snap(it, spec) },
                valueRange = 0f..spec.maxPrice,
                steps = (spec.maxPrice / spec.step).toInt() - 1,
                modifier = Modifier.fillMaxWidth()
            )

            // Weekday hours
            SectionLabel(stringResource(R.string.add_field_hours))
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = openFrom,
                    onValueChange = { openFrom = it },
                    label = { Text(stringResource(R.string.add_field_hours_from)) },
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp),
                    singleLine = true,
                    placeholder = { Text("08:00") }
                )
                OutlinedTextField(
                    value = openTo,
                    onValueChange = { openTo = it },
                    label = { Text(stringResource(R.string.add_field_hours_to)) },
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp),
                    singleLine = true,
                    placeholder = { Text("22:00") }
                )
            }

            // Weekend hours
            SectionLabel(stringResource(R.string.weekend_hours_different))
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = openFromWeekend,
                    onValueChange = { openFromWeekend = it },
                    label = { Text(stringResource(R.string.add_field_hours_from)) },
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp),
                    singleLine = true,
                    placeholder = { Text("10:00") }
                )
                OutlinedTextField(
                    value = openToWeekend,
                    onValueChange = { openToWeekend = it },
                    label = { Text(stringResource(R.string.add_field_hours_to)) },
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp),
                    singleLine = true,
                    placeholder = { Text("20:00") }
                )
            }

            // Toilet style
            SectionLabel(stringResource(R.string.toilet_style))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LooChip(
                    label = stringResource(R.string.filter_all),
                    selected = selectedStyle == null,
                    onClick = { selectedStyle = null }
                )
                LooChip(
                    label = stringResource(R.string.style_seated),
                    selected = selectedStyle == ToiletStyle.SEATED,
                    onClick = { selectedStyle = ToiletStyle.SEATED }
                )
                LooChip(
                    label = stringResource(R.string.style_squat),
                    selected = selectedStyle == ToiletStyle.SQUAT,
                    onClick = { selectedStyle = ToiletStyle.SQUAT }
                )
                LooChip(
                    label = stringResource(R.string.style_both),
                    selected = selectedStyle == ToiletStyle.BOTH,
                    onClick = { selectedStyle = ToiletStyle.BOTH }
                )
            }

            // Amenities
            SectionLabel(stringResource(R.string.amenities))
            EditToggleRow(stringResource(R.string.amenity_bidet), hasBidet) { hasBidet = it }
            EditToggleRow(stringResource(R.string.amenity_sink), hasSink) { hasSink = it }

            // Accessibility
            SectionLabel(stringResource(R.string.accessibility))
            EditToggleRow(stringResource(R.string.access_wheelchair), wheelchair) { wheelchair = it }
            EditToggleRow(stringResource(R.string.access_eurokey), eurokey) { eurokey = it }
            EditToggleRow(stringResource(R.string.access_baby), babyChanging) { babyChanging = it }

            // Medical & Special
            SectionLabel(stringResource(R.string.medical_special))
            EditToggleRow(stringResource(R.string.feature_changing_places), changingPlaces) { changingPlaces = it }
            EditToggleRow(stringResource(R.string.feature_ostomy), ostomy) { ostomy = it }
            EditToggleRow(stringResource(R.string.feature_sympathetic), sympathetic) { sympathetic = it }

            // Submit
            Button(
                onClick = {
                    if (!canSubmit) return@Button
                    isSubmitting = true
                    coroutineScope.launch {
                        try {
                            val changes = buildJsonObject {
                                put("name", trimmedName)
                                // The current direct-update endpoint defaults this to 4 when
                                // omitted, so preserve the location's existing rating.
                                put("rating", toilet.rating ?: 4)
                                put("note", note.trim())
                                put("price", if (priceValue <= 0f) "Free" else formatPrice(priceValue, currency))
                                put("price_value", priceValue.toDouble())
                                put("currency_code", currency)
                                put("open_from", openFrom.trim().ifEmpty { null })
                                put("open_to", openTo.trim().ifEmpty { null })
                                put("open_from_weekend", openFromWeekend.trim().ifEmpty { null })
                                put("open_to_weekend", openToWeekend.trim().ifEmpty { null })
                                put("type", selectedType.id)
                                // toilet_style is NOT NULL in the schema, and both the
                                // direct update and the admin approve path write the
                                // value verbatim. Sending an explicit null fails the
                                // constraint, so omit the key when no style is picked.
                                selectedStyle?.let { put("toilet_style", it.id) }
                                put("has_bidet", if (hasBidet) 1 else 0)
                                put("has_sink", if (hasSink) 1 else 0)
                                put("wheelchair", if (wheelchair) 1 else 0)
                                put("eurokey", if (eurokey) 1 else 0)
                                put("baby_changing", if (babyChanging) 1 else 0)
                                put("changing_places", if (changingPlaces) 1 else 0)
                                put("ostomy_friendly", if (ostomy) 1 else 0)
                                put("sympathetic", if (sympathetic) 1 else 0)
                                // Only when changed: the sheet may have been opened from a
                                // payload without venue_type, and resending that null
                                // would wipe a venue the user never touched.
                                if (selectedVenue != toilet.venueType) {
                                    put("venue_type", selectedVenue?.id)
                                }
                            }
                            val response = if (isOwner) {
                                repository.updateToilet(toilet.id, changes)
                                null
                            } else {
                                repository.proposeEdit(
                                    toilet.id,
                                    buildJsonObject { put("changes", changes) }
                                )
                            }
                            if (response == null || response.isSuccessful) {
                                Toast.makeText(context, editSubmittedMsg, Toast.LENGTH_SHORT).show()
                                onDismiss()
                            } else {
                                val errMsg = response.errorBody()?.string()
                                    ?.let { runCatching { kotlinx.serialization.json.Json.parseToJsonElement(it).jsonObject["error"]?.jsonPrimitive?.content }.getOrNull() }
                                    ?: "HTTP ${response.code()}"
                                Toast.makeText(context, errMsg, Toast.LENGTH_LONG).show()
                            }
                        } catch (e: Exception) {
                            Toast.makeText(context, e.message ?: "Network error", Toast.LENGTH_LONG).show()
                        }
                        isSubmitting = false
                    }
                },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp),
                enabled = canSubmit
            ) {
                if (isSubmitting) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(20.dp),
                        color = MaterialTheme.colorScheme.onPrimary,
                        strokeWidth = 2.dp
                    )
                } else {
                    Text(
                        if (!hasChanges) stringResource(R.string.edit_sheet_no_changes)
                        else submitLabel,
                        fontWeight = FontWeight.Bold
                    )
                }
            }
        }
    }
}

private fun formatPrice(value: Float, code: String): String =
    if (code == "JPY") "%.0f %s".format(value, code)
    else "%.2f %s".format(value, code)

@Composable
private fun SectionLabel(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.secondary
    )
}

@Composable
private fun EditToggleRow(label: String, value: Boolean, onToggle: (Boolean) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(label, style = MaterialTheme.typography.bodyMedium)
        Switch(checked = value, onCheckedChange = onToggle)
    }
}
