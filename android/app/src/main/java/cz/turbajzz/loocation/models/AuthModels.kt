package cz.turbajzz.loocation.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class AuthSession(
    @SerialName("access_token") val accessToken: String,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("token_type") val tokenType: String,
    @SerialName("expires_in") val expiresIn: Int,
    val user: AuthUser
)

@Serializable
data class AuthUser(
    val id: String,
    val aud: String? = null,
    val email: String? = null,
    val phone: String? = null,
    @SerialName("app_metadata") val appMetadata: AuthAppMetadata? = null,
    @SerialName("user_metadata") val userMetadata: AuthUserMetadata? = null
)

@Serializable
data class AuthAppMetadata(
    val provider: String? = null,
    val providers: List<String>? = null,
    @SerialName("is_pro") val isPro: Boolean? = null
)

@Serializable
data class AuthUserMetadata(
    val email: String? = null,
    @SerialName("email_verified") val emailVerified: Boolean? = null,
    @SerialName("is_pro") val isPro: Boolean? = null,
    val name: String? = null,
    @SerialName("phone_verified") val phoneVerified: Boolean? = null,
    val pro: Boolean? = null,
    val sub: String? = null
)

val AuthUser.hasProAccess: Boolean
    get() = appMetadata?.isPro == true || userMetadata?.isPro == true || userMetadata?.pro == true

@Serializable
data class LoginRequest(
    val email: String,
    val password: String
)

@Serializable
data class AuthError(
    val error: String? = null,
    @SerialName("error_description") val errorDescription: String? = null,
    val message: String? = null
)
