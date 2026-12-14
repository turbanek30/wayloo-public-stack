package cz.turbajzz.loocation.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cz.turbajzz.loocation.models.ReviewDTO
import cz.turbajzz.loocation.repository.LooCationRepository
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class ReviewUiState(
    val rating: Int = 0,
    val comment: String = "",
    val reviews: List<ReviewDTO> = emptyList(),
    val isSubmitting: Boolean = false,
    val isLoading: Boolean = false,
    val submitSuccess: Boolean = false,
    val errorMessage: String? = null
)

class ReviewViewModel(
    private val repository: LooCationRepository = cz.turbajzz.loocation.network.RetrofitClient.repository
) : ViewModel() {

    private val _uiState = MutableStateFlow(ReviewUiState())
    val uiState: StateFlow<ReviewUiState> = _uiState.asStateFlow()

    fun onRatingChange(newRating: Int) {
        _uiState.update { it.copy(rating = newRating) }
    }

    fun onCommentChange(newComment: String) {
        _uiState.update { it.copy(comment = newComment) }
    }

    /**
     * Lets the moderators know that someone blocked [userId]. Runs in viewModelScope
     * because blocking usually closes the detail sheet, which would cancel its own scope.
     * Best effort: the block itself is local and already done.
     */
    fun reportBlockedUser(userId: String) {
        viewModelScope.launch {
            try {
                repository.reportUser(userId, "Blocked by a user")
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
            }
        }
    }

    fun loadReviews(toiletId: String) {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true) }
            try {
                val reviews = repository.fetchReviews(toiletId)
                _uiState.update { it.copy(reviews = reviews, isLoading = false) }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(isLoading = false, errorMessage = e.localizedMessage) }
            }
        }
    }

    fun submitReview(toiletId: String, userId: String, userName: String?) {
        val currentState = _uiState.value
        if (currentState.rating == 0) {
            _uiState.update { it.copy(errorMessage = "Please select a rating") }
            return
        }

        viewModelScope.launch {
            _uiState.update { it.copy(isSubmitting = true, errorMessage = null) }
            try {
                repository.submitReview(
                    toiletId = toiletId,
                    rating = currentState.rating,
                    comment = currentState.comment.ifEmpty { null },
                    userName = userName
                )
                _uiState.update { it.copy(isSubmitting = false, submitSuccess = true) }
                // Reload reviews after success
                loadReviews(toiletId)
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(isSubmitting = false, errorMessage = e.localizedMessage) }
            }
        }
    }

    fun resetState() {
        _uiState.update { ReviewUiState() }
    }
}
