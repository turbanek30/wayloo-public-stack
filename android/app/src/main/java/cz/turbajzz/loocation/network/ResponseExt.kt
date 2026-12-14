package cz.turbajzz.loocation.network

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import retrofit2.Response

/** A non-2xx answer from the Worker, carrying its `{"error": …}` text when it sent one. */
class ApiException(val code: Int, message: String) : Exception(message)

/**
 * Retrofit throws on a non-2xx status only when a call returns a body type. Calls declared
 * as `Response<T>` have to be checked explicitly, or a failed report, review or account
 * deletion looks like a success to the user.
 */
fun <T> Response<T>.requireSuccess(): Response<T> {
    if (isSuccessful) return this
    val serverMessage = errorBody()?.string()?.let { body ->
        runCatching { Json.parseToJsonElement(body).jsonObject["error"]?.jsonPrimitive?.content }.getOrNull()
    }
    throw ApiException(code(), serverMessage ?: "HTTP ${code()}")
}
