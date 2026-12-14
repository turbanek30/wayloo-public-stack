package cz.turbajzz.loocation.network

import cz.turbajzz.loocation.BuildConfig
import cz.turbajzz.loocation.repository.LooCationRepository
import com.jakewharton.retrofit2.converter.kotlinx.serialization.asConverterFactory
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.logging.HttpLoggingInterceptor
import retrofit2.Retrofit
import java.util.concurrent.TimeUnit

object RetrofitClient {
    private const val BASE_URL = BuildConfig.BASE_URL
    
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
    }

    private val loggingInterceptor = HttpLoggingInterceptor().apply {
        level = if (BuildConfig.DEBUG) HttpLoggingInterceptor.Level.BASIC
                else HttpLoggingInterceptor.Level.NONE
    }

    private var authToken: String? = null

    fun setAuthToken(token: String?) {
        authToken = token
    }

    // Map and search requests carry the viewport, the user's coordinates and the map
    // filters, including those switched on by My Needs. The Worker doesn't need the
    // session for them, and without it they can't be tied to an account.
    private val anonymousGetPaths = listOf("/rest/v1/map/", "/rest/v1/search")

    private val okHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .addInterceptor(loggingInterceptor)
        .addInterceptor { chain ->
            val original = chain.request()
            val anonymous = original.method == "GET" &&
                anonymousGetPaths.any { original.url.encodedPath.startsWith(it) }
            val request = original.newBuilder()
                .addHeader("Accept", "application/json")
                .apply {
                    if (!anonymous) {
                        authToken?.let { addHeader("Authorization", "Bearer $it") }
                    }
                }
                .build()
            chain.proceed(request)
        }
        .build()

    private val retrofit = Retrofit.Builder()
        .baseUrl(BASE_URL)
        .client(okHttpClient)
        .addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
        .build()

    val api: LooCationApi = retrofit.create(LooCationApi::class.java)
    val repository: LooCationRepository by lazy { LooCationRepository(api) }
}
