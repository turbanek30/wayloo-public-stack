package cz.turbajzz.loocation.network

import cz.turbajzz.loocation.models.*
import kotlinx.serialization.json.JsonObject
import retrofit2.Response
import retrofit2.http.*

interface LooCationApi {

    // MARK: - Auth

    @POST("auth/v1/token")
    suspend fun signIn(@Body body: LoginRequest): AuthSession

    @POST("auth/google")
    suspend fun signInWithGoogle(@Body body: Map<String, String>): AuthSession

    @POST("auth/signup")
    suspend fun signUp(@Body body: JsonObject): AuthSession?

    @POST("auth/v1/logout")
    suspend fun signOut(): Response<Unit>

    @PUT("auth/v1/user")
    suspend fun updateProfile(@Body body: JsonObject): AuthUser

    @POST("auth/recover")
    suspend fun recoverPassword(@Body body: Map<String, String>): Response<Unit>

    // MARK: - Toilets

    // Bounded viewport payload: at most `maxFeatures` pins and server-side clusters, with
    // the active filters applied in SQL. Takes bbox + zoom + MapFilterRequest params.
    @GET("rest/v1/map/features")
    suspend fun fetchMapFeatures(@QueryMap params: Map<String, String>): MapFeaturesResponseDTO

    // Nearest toilet matching the filters, anywhere — not just in the loaded viewport.
    @GET("rest/v1/map/nearest")
    suspend fun fetchNearestToilet(@QueryMap params: Map<String, String>): NearestToiletResponseDTO

    // Full detail for a single toilet (used on pin tap, since the map payload is slim).
    // `hours=1` adds the zone and weekly schedule the open/closed state needs.
    @GET("rest/v1/toilets/{id}")
    suspend fun fetchToilet(@Path("id") id: String, @Query("hours") hours: String): ToiletDTO

    // Full toilets created by a given user (for "My toilets"), independent of the
    // slim/viewport-driven map data.
    @GET("rest/v1/toilets")
    suspend fun fetchOwnToilets(@Query("created_by") createdByQuery: String): List<ToiletDTO>

    // Server-side search. The map only holds the current viewport, so filtering it
    // locally would silently miss anything outside it. Takes q, lat, lng, limit and
    // the MapFilterRequest params.
    @GET("rest/v1/search")
    suspend fun searchToilets(@QueryMap params: Map<String, String>): List<ToiletDTO>

    @POST("rest/v1/toilets")
    suspend fun insertToilet(@Body body: List<ToiletDTO>): List<ToiletDTO>

    @DELETE("rest/v1/toilets")
    suspend fun deleteToilet(@Query("id") idQuery: String): Response<Unit>

    @PATCH("rest/v1/toilets")
    suspend fun updateAuthorDisplayName(
        @Query("created_by") userIdQuery: String,
        @Body body: JsonObject
    ): Response<Unit>

    @PUT("rest/v1/toilets/{id}")
    suspend fun updateToilet(@Path("id") id: String, @Body body: JsonObject): ToiletDTO

    // MARK: - Reviews

    @GET("rest/v1/reviews")
    suspend fun fetchReviews(@Query("toilet_id") toiletIdQuery: String): List<ReviewDTO>

    @POST("rest/v1/reviews")
    suspend fun submitReview(@Body body: JsonObject): Response<Unit>

    // MARK: - Stats & Other

    @POST("rest/v1/rpc/delete_current_user")
    suspend fun deleteAccount(): Response<Unit>

    @GET("rest/v1/users/{userId}/stats")
    suspend fun fetchStats(@Path("userId") userId: String): UserStats

    // Body: toilet_id (a pin) or reported_user_id (sent when blocking a user), plus reason.
    @POST("rest/v1/reports")
    suspend fun report(@Body body: Map<String, String>): Response<Unit>

    // Review reports have their own queue and never count towards hiding the pin.
    @POST("rest/v1/reviews/{reviewId}/report")
    suspend fun reportReview(@Path("reviewId") reviewId: String, @Body body: Map<String, String>): Response<Unit>

    @POST("rest/v1/verifications")
    suspend fun verifyToilet(@Body body: Map<String, String>): Response<Unit>

    @GET("rest/v1/toilets/{toiletId}/verifications/count")
    suspend fun fetchVerificationStatus(@Path("toiletId") toiletId: String): VerificationStatusDTO

    @POST("rest/v1/toilets/{id}/propose-edits")
    suspend fun proposeEdit(@Path("id") toiletId: String, @Body body: JsonObject): Response<Unit>

}
