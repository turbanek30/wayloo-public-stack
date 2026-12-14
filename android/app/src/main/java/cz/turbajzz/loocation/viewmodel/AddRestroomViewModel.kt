package cz.turbajzz.loocation.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cz.turbajzz.loocation.models.ToiletDTO
import cz.turbajzz.loocation.models.ToiletType
import cz.turbajzz.loocation.repository.LooCationRepository
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import org.maplibre.android.geometry.LatLng
import java.util.Date
import java.util.UUID

data class AddRestroomUiState(
    val name: String = "",
    val selectedType: ToiletType = ToiletType.PUBLIC,
    // 0 = unrated. No default score: the map's minimum-rating filter reads this field.
    val rating: Int = 0,
    val isFree: Boolean = true,
    val price: Double = 0.0,
    val currency: String = cz.turbajzz.loocation.utils.CurrencyConfig.defaultCode(),
    val note: String = "",
    val hasOpeningHours: Boolean = false,
    val openFrom: String = "08:00",
    val openTo: String = "22:00",
    val isWomenFriendly: Boolean = false,
    val isHandicapFriendly: Boolean = false,
    val hasDifferentWeekendHours: Boolean = false,
    val openFromWeekend: String = "08:00",
    val openToWeekend: String = "22:00",
    val toiletStyle: cz.turbajzz.loocation.models.ToiletStyle = cz.turbajzz.loocation.models.ToiletStyle.SEATED,
    val venueType: cz.turbajzz.loocation.models.VenueType? = null,
    val hasBidet: Boolean = false,
    val hasSink: Boolean = false,
    val wheelchair: Boolean = false,
    val eurokey: Boolean = false,
    val babyChanging: Boolean = false,
    val changingPlaces: Boolean = false,
    val ostomyFriendly: Boolean = false,
    val sympathetic: Boolean = false,
    val selectedLocation: LatLng? = null,
    val isSaving: Boolean = false,
    val saveSuccess: Boolean = false,
    val errorMessage: String? = null
)

class AddRestroomViewModel(
    private val repository: LooCationRepository = cz.turbajzz.loocation.network.RetrofitClient.repository
) : ViewModel() {

    private val _uiState = MutableStateFlow(AddRestroomUiState())
    val uiState: StateFlow<AddRestroomUiState> = _uiState.asStateFlow()

    fun onNameChange(newName: String) {
        _uiState.update { it.copy(name = newName) }
    }

    fun onTypeChange(newType: ToiletType) {
        _uiState.update { it.copy(selectedType = newType) }
    }

    /** Tapping the current rating again clears it back to unrated. */
    fun onRatingChange(newRating: Int) {
        _uiState.update { it.copy(rating = if (it.rating == newRating) 0 else newRating) }
    }

    fun onIsFreeChange(free: Boolean) {
        _uiState.update { it.copy(isFree = free) }
    }

    fun onPriceChange(newPrice: Double) {
        _uiState.update { it.copy(price = newPrice) }
    }

    fun onCurrencyChange(newCurrency: String) {
        _uiState.update { it.copy(currency = newCurrency) }
    }

    fun onNoteChange(newNote: String) {
        _uiState.update { it.copy(note = newNote) }
    }

    fun onHasOpeningHoursChange(hasHours: Boolean) {
        _uiState.update { it.copy(hasOpeningHours = hasHours) }
    }

    fun onOpenFromChange(time: String) {
        _uiState.update { it.copy(openFrom = time) }
    }

    fun onOpenToChange(time: String) {
        _uiState.update { it.copy(openTo = time) }
    }

    fun onWomenFriendlyChange(isFriendly: Boolean) {
        _uiState.update { it.copy(isWomenFriendly = isFriendly) }
    }

    fun onHandicapFriendlyChange(isFriendly: Boolean) {
        _uiState.update { it.copy(isHandicapFriendly = isFriendly) }
    }

    fun onHasDifferentWeekendHoursChange(hasHours: Boolean) {
        _uiState.update { it.copy(hasDifferentWeekendHours = hasHours) }
    }

    fun onOpenFromWeekendChange(time: String) {
        _uiState.update { it.copy(openFromWeekend = time) }
    }

    fun onOpenToWeekendChange(time: String) {
        _uiState.update { it.copy(openToWeekend = time) }
    }

    fun onToiletStyleChange(style: cz.turbajzz.loocation.models.ToiletStyle) {
        _uiState.update { it.copy(toiletStyle = style) }
    }

    fun onVenueTypeChange(venue: cz.turbajzz.loocation.models.VenueType?) {
        _uiState.update { it.copy(venueType = venue) }
    }

    fun onHasBidetChange(hasBidet: Boolean) {
        _uiState.update { it.copy(hasBidet = hasBidet) }
    }

    fun onHasSinkChange(hasSink: Boolean) {
        _uiState.update { it.copy(hasSink = hasSink) }
    }

    fun onWheelchairChange(wheelchair: Boolean) {
        _uiState.update { it.copy(wheelchair = wheelchair) }
    }

    fun onEurokeyChange(eurokey: Boolean) {
        _uiState.update { it.copy(eurokey = eurokey) }
    }

    fun onBabyChangingChange(babyChanging: Boolean) {
        _uiState.update { it.copy(babyChanging = babyChanging) }
    }

    fun onChangingPlacesChange(changingPlaces: Boolean) {
        _uiState.update { it.copy(changingPlaces = changingPlaces) }
    }

    fun onOstomyFriendlyChange(ostomyFriendly: Boolean) {
        _uiState.update { it.copy(ostomyFriendly = ostomyFriendly) }
    }

    fun onSympatheticChange(sympathetic: Boolean) {
        _uiState.update { it.copy(sympathetic = sympathetic) }
    }

    fun onLocationSelect(location: LatLng) {
        _uiState.update { it.copy(selectedLocation = location) }
    }

    fun saveRestroom(userId: String, userName: String?) {
        val currentState = _uiState.value
        val location = currentState.selectedLocation ?: return

        viewModelScope.launch {
            _uiState.update { it.copy(isSaving = true) }
            try {
                // Formatting note to include tags since we can't change the DB schema easily
                val tags = mutableListOf<String>()
                if (currentState.isWomenFriendly) tags.add("[Women-friendly]")
                if (currentState.isHandicapFriendly) tags.add("Wheelchair accessible.")
                
                val finalNote = if (tags.isNotEmpty()) {
                    "${tags.joinToString(" ")} ${currentState.note}".trim()
                } else {
                    currentState.note
                }

                val newToilet = ToiletDTO(
                    id = UUID.randomUUID().toString(),
                    name = currentState.name.ifEmpty { "Toilet" },
                    type = currentState.selectedType,
                    rating = currentState.rating,
                    note = finalNote,
                    price = if (currentState.isFree) "Free" else "${currentState.price} ${currentState.currency}",
                    priceValue = if (currentState.isFree) 0.0 else currentState.price,
                    currencyCode = currentState.currency,
                    lat = location.latitude,
                    lng = location.longitude,
                    createdAt = Date(),
                    createdBy = userId,
                    createdByName = userName ?: "Anonymous",
                    avgRating = currentState.rating.toDouble(),
                    reviewCount = 0,
                    openFrom = if (currentState.hasOpeningHours) currentState.openFrom else null,
                    openTo = if (currentState.hasOpeningHours) currentState.openTo else null,
                    toiletStyle = currentState.toiletStyle,
                    hasBidetInt = if (currentState.hasBidet) 1 else 0,
                    hasSinkInt = if (currentState.hasSink) 1 else 0,
                    wheelchairInt = if (currentState.wheelchair || currentState.isHandicapFriendly) 1 else 0,
                    eurokeyInt = if (currentState.eurokey) 1 else 0,
                    babyChangingInt = if (currentState.babyChanging) 1 else 0,
                    changingPlacesInt = if (currentState.changingPlaces) 1 else 0,
                    ostomyFriendlyInt = if (currentState.ostomyFriendly) 1 else 0,
                    sympatheticInt = if (currentState.sympathetic) 1 else 0,
                    openFromWeekend = if (currentState.hasOpeningHours && currentState.hasDifferentWeekendHours) currentState.openFromWeekend else null,
                    openToWeekend = if (currentState.hasOpeningHours && currentState.hasDifferentWeekendHours) currentState.openToWeekend else null,
                    venueTypeId = currentState.venueType?.id
                )
                repository.insertToilet(newToilet)
                _uiState.update { it.copy(isSaving = false, saveSuccess = true) }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                var errorMsg = e.localizedMessage ?: "Unknown error"
                if (e is retrofit2.HttpException) {
                    val bodyStr = e.response()?.errorBody()?.string() ?: ""
                    if (bodyStr.contains("MODERATION_FAILED")) {
                        errorMsg = "MODERATION_FAILED"
                    }
                }
                _uiState.update { it.copy(isSaving = false, errorMessage = errorMsg) }
            }
        }
    }
    
    fun resetSaveState() {
        _uiState.update { it.copy(saveSuccess = false, errorMessage = null) }
    }
}
