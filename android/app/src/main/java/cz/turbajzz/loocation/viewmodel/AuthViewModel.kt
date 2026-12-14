package cz.turbajzz.loocation.viewmodel

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import cz.turbajzz.loocation.models.AuthSession
import cz.turbajzz.loocation.repository.LooCationRepository
import cz.turbajzz.loocation.network.RetrofitClient
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import android.util.Log
import android.util.Base64
import androidx.core.content.edit
import kotlinx.serialization.json.Json
import kotlinx.serialization.encodeToString
import org.json.JSONObject

data class AuthUiState(
    val session: AuthSession? = null,
    val isLoading: Boolean = false,
    val errorMessage: String? = null,
    val showAuthorName: Boolean = true
)

class AuthViewModel(application: Application) : AndroidViewModel(application) {

    private val repository: LooCationRepository = RetrofitClient.repository
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    private val masterKey = androidx.security.crypto.MasterKey.Builder(application)
        .setKeyScheme(androidx.security.crypto.MasterKey.KeyScheme.AES256_GCM)
        .build()
    private val prefs = androidx.security.crypto.EncryptedSharedPreferences.create(
        application,
        "loocation_auth_secure",
        masterKey,
        androidx.security.crypto.EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        androidx.security.crypto.EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
    )

    private val legacyPrefs = application.getSharedPreferences("loocation_auth", 0)

    private val _uiState = MutableStateFlow(AuthUiState())
    val uiState: StateFlow<AuthUiState> = _uiState.asStateFlow()

    init {
        migrateLegacySession()
        loadPersistedSession()
        loadAuthorPreference()
    }

    private fun migrateLegacySession() {
        val legacySession = legacyPrefs.getString("session", null)
        if (legacySession != null) {
            prefs.edit { putString("session", legacySession) }
            legacyPrefs.edit { remove("session") }
        }
    }

    // Session Persistence
    private fun loadPersistedSession() {
        val sessionJson = prefs.getString("session", null) ?: return
        try {
            val session = json.decodeFromString<AuthSession>(sessionJson)
            if (isAccessTokenExpired(session.accessToken)) {
                clearSession()
                RetrofitClient.setAuthToken(null)
                return
            }
            _uiState.update { it.copy(session = session) }
            RetrofitClient.setAuthToken(session.accessToken)
        } catch (e: Exception) {
            prefs.edit { remove("session") }
        }
    }

    private fun isAccessTokenExpired(token: String): Boolean = runCatching {
        val payload = token.split('.').getOrNull(1) ?: return@runCatching false
        val decoded = String(
            Base64.decode(payload, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING),
            Charsets.UTF_8
        )
        val expiresAt = JSONObject(decoded).optLong("exp", Long.MAX_VALUE)
        expiresAt <= (System.currentTimeMillis() / 1_000L) + 30L
    }.getOrDefault(false)

    private fun saveSession(session: AuthSession) {
        try {
            val encoded = json.encodeToString(session)
            prefs.edit { putString("session", encoded) }
        } catch (e: Exception) {
            Log.w("AuthViewModel", "Failed to save session", e)
        }
    }

    private fun clearSession() {
        prefs.edit { remove("session") }
    }

    private fun loadAuthorPreference() {
        val show = prefs.getBoolean("show_author_name", true)
        _uiState.update { it.copy(showAuthorName = show) }
    }

    fun setShowAuthorName(show: Boolean) {
        prefs.edit { putBoolean("show_author_name", show) }
        _uiState.update { it.copy(showAuthorName = show) }
        
        val user = _uiState.value.session?.user ?: return
        viewModelScope.launch {
            try {
                val displayName = if (show) {
                    user.userMetadata?.name ?: user.email?.split("@")?.firstOrNull() ?: "Anonymous"
                } else null
                repository.updateAuthorDisplayName(user.id, displayName)
            } catch (e: Exception) {
                Log.w("AuthViewModel", "Failed to update author display name", e)
            }
        }
    }

    fun signIn(email: String, password: String) {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null) }
            try {
                val session = repository.signIn(email, password)
                _uiState.update { it.copy(session = session, isLoading = false) }
                saveSession(session)
            } catch (e: Exception) {
                val errorMsg = parseErrorMessage(e)
                _uiState.update { it.copy(isLoading = false, errorMessage = errorMsg) }
            }
        }
    }

    fun signUp(name: String?, email: String, password: String) {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null) }
            try {
                val session = repository.signUp(email, password, mapOf("name" to (name ?: "")))
                if (session != null) {
                    _uiState.update { it.copy(session = session, isLoading = false) }
                    saveSession(session)
                } else {
                    _uiState.update { it.copy(isLoading = false, errorMessage = "Account created. You can now sign in.") }
                }
            } catch (e: Exception) {
                val errorMsg = parseErrorMessage(e)
                _uiState.update { it.copy(isLoading = false, errorMessage = errorMsg) }
            }
        }
    }

    fun signOut() {
        viewModelScope.launch {
            try {
                repository.signOut()
            } catch (_: Exception) {}
            _uiState.update { it.copy(session = null) }
            clearSession()
        }
    }

    fun deleteAccount() {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true) }
            try {
                repository.deleteAccount()
                // Deleting the account also removes the health profile kept on this device.
                cz.turbajzz.loocation.utils.PreferenceManager.clearMyNeedsProfile()
                _uiState.update { it.copy(session = null, isLoading = false) }
                clearSession()
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(isLoading = false, errorMessage = e.localizedMessage) }
            }
        }
    }

    fun updateDisplayName(name: String) {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null) }
            try {
                val updatedUser = repository.updateProfile(name)
                _uiState.update { state ->
                    val newSession = state.session?.copy(user = updatedUser)
                    if (newSession != null) saveSession(newSession)
                    state.copy(session = newSession, isLoading = false)
                }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(isLoading = false, errorMessage = e.localizedMessage) }
            }
        }
    }

    fun signInWithGoogle(idToken: String, fullName: String?) {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null) }
            try {
                val session = repository.signInWithGoogle(idToken, fullName)
                _uiState.update { it.copy(session = session, isLoading = false) }
                saveSession(session)
            } catch (e: Exception) {
                _uiState.update { it.copy(isLoading = false, errorMessage = parseErrorMessage(e)) }
            }
        }
    }

    fun setGoogleSignInError(message: String?) {
        _uiState.update { it.copy(isLoading = false, errorMessage = message) }
    }

    fun recoverPassword(email: String) {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null) }
            try {
                repository.recoverPassword(email)
                _uiState.update { it.copy(isLoading = false, errorMessage = "Password reset email sent!") }
            } catch (e: Exception) {
                _uiState.update { it.copy(isLoading = false, errorMessage = parseErrorMessage(e)) }
            }
        }
    }

    private fun parseErrorMessage(e: Exception): String? {
        if (e is kotlinx.coroutines.CancellationException) throw e
        return if (e is retrofit2.HttpException) {
            try {
                val errorBody = e.response()?.errorBody()?.string()
                if (errorBody != null) {
                    val json = Json { ignoreUnknownKeys = true }
                    val authError = json.decodeFromString<cz.turbajzz.loocation.models.AuthError>(errorBody)
                    authError.error ?: authError.message ?: authError.errorDescription ?: e.localizedMessage
                } else e.localizedMessage
            } catch (_: Exception) { e.localizedMessage }
        } else e.localizedMessage
    }
}
