package cz.turbajzz.loocation.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cz.turbajzz.loocation.models.AuthUser
import cz.turbajzz.loocation.models.ToiletDTO
import cz.turbajzz.loocation.models.UserStats
import cz.turbajzz.loocation.repository.LooCationRepository
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class ProfileUiState(
    val user: AuthUser? = null,
    val stats: UserStats? = null,
    val mySubmissions: List<ToiletDTO> = emptyList(),
    val isLoading: Boolean = false,
    val errorMessage: String? = null
)

class ProfileViewModel(
    private val repository: LooCationRepository = cz.turbajzz.loocation.network.RetrofitClient.repository
) : ViewModel() {

    private val _uiState = MutableStateFlow(ProfileUiState())
    val uiState: StateFlow<ProfileUiState> = _uiState.asStateFlow()

    fun loadProfileData(user: AuthUser) {
        viewModelScope.launch {
            _uiState.update { it.copy(user = user, isLoading = true) }
            try {
                // 1. Fetch Stats from DB using real user id
                val stats = repository.fetchStats(user.id)

                // 2. Fetch only this user's submissions. Loading the global pins list
                // becomes incomplete once the map endpoint reaches its result limit.
                val submissions = repository.fetchOwnToilets(user.id)

                _uiState.update { 
                    it.copy(
                        stats = stats,
                        mySubmissions = submissions,
                        isLoading = false,
                        errorMessage = null
                    )
                }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update {
                    it.copy(
                        isLoading = false,
                        errorMessage = "API Error: ${e.localizedMessage}."
                    )
                }
            }
        }
    }

    fun deleteToilet(toiletId: String) {
        viewModelScope.launch {
            try {
                repository.deleteToilet(toiletId)
                _uiState.update { state ->
                    state.copy(
                        mySubmissions = state.mySubmissions.filter { it.id != toiletId }
                    )
                }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(errorMessage = "Failed to delete: ${e.localizedMessage}") }
            }
        }
    }

}
