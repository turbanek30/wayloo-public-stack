package cz.turbajzz.loocation.utils

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.core.content.edit
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import cz.turbajzz.loocation.models.MyNeedsProfile
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.Json

object PreferenceManager {
    private const val MY_NEEDS_KEY = "my_needs_profile"
    // Also named in res/xml/data_extraction_rules.xml, which keeps it on this device.
    private const val MY_NEEDS_PREFS = "my_needs_secure"

    private lateinit var prefs: SharedPreferences
    // The My Needs profile is health data: it lives in its own encrypted file.
    private lateinit var needsPrefs: SharedPreferences
    private val json = Json { ignoreUnknownKeys = true }
    private val _debugProMapStyleOverride = MutableStateFlow(false)
    val debugProMapStyleOverride = _debugProMapStyleOverride.asStateFlow()

    fun init(context: Context) {
        if (!::prefs.isInitialized) {
            prefs = context.getSharedPreferences("loocation_prefs", Context.MODE_PRIVATE)
            needsPrefs = openNeedsPrefs(context)
            migrateMyNeedsOutOfPlainPrefs()
            _debugProMapStyleOverride.value = prefs.getBoolean("debug_pro_map_style_override", false)
        }
    }

    private fun ensureInitialized(): SharedPreferences {
        check(::prefs.isInitialized) { "PreferenceManager.init() must be called before use" }
        return prefs
    }

    private fun openNeedsPrefs(context: Context): SharedPreferences {
        fun create(): SharedPreferences {
            val masterKey = MasterKey.Builder(context)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            return EncryptedSharedPreferences.create(
                context,
                MY_NEEDS_PREFS,
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
            )
        }
        return try {
            create()
        } catch (e: Exception) {
            // A file the Keystore key can no longer decrypt: start over with an empty
            // profile rather than failing app start.
            Log.w("PreferenceManager", "My Needs storage unreadable, resetting it")
            context.deleteSharedPreferences(MY_NEEDS_PREFS)
            create()
        }
    }

    /** Versions up to 2.4.1 kept the profile in the plain preferences file. */
    private fun migrateMyNeedsOutOfPlainPrefs() {
        val legacy = prefs.getString(MY_NEEDS_KEY, null) ?: return
        needsPrefs.edit { putString(MY_NEEDS_KEY, legacy) }
        prefs.edit { remove(MY_NEEDS_KEY) }
    }

    fun blockUser(userId: String) {
        val blocked = getBlockedUserIds().toMutableSet()
        blocked.add(userId)
        ensureInitialized().edit { putStringSet("blocked_users", blocked) }
    }

    fun getBlockedUserIds(): Set<String> {
        return ensureInitialized().getStringSet("blocked_users", emptySet()) ?: emptySet()
    }

    fun blockToilet(toiletId: String) {
        val blocked = getBlockedToiletIds().toMutableSet()
        blocked.add(toiletId)
        ensureInitialized().edit { putStringSet("blocked_toilets", blocked) }
    }

    fun getBlockedToiletIds(): Set<String> {
        return ensureInitialized().getStringSet("blocked_toilets", emptySet()) ?: emptySet()
    }

    fun isUserBlocked(userId: String): Boolean {
        return getBlockedUserIds().contains(userId)
    }

    fun saveMyNeedsProfile(profile: MyNeedsProfile) {
        ensureInitialized()
        needsPrefs.edit {
            putString(MY_NEEDS_KEY, json.encodeToString(MyNeedsProfile.serializer(), profile))
        }
    }

    fun getMyNeedsProfile(): MyNeedsProfile {
        ensureInitialized()
        val raw = needsPrefs.getString(MY_NEEDS_KEY, null) ?: return MyNeedsProfile()
        return try {
            json.decodeFromString(MyNeedsProfile.serializer(), raw)
        } catch (e: Exception) {
            // No exception text: serialization errors quote the JSON, i.e. the condition.
            Log.w("PreferenceManager", "Failed to decode MyNeedsProfile")
            MyNeedsProfile()
        }
    }

    /** Removes the My Needs profile from this device (My Needs screen, account deletion). */
    fun clearMyNeedsProfile() {
        ensureInitialized()
        needsPrefs.edit { clear() }
    }

    fun setDebugProMapStyleOverride(enabled: Boolean) {
        ensureInitialized().edit { putBoolean("debug_pro_map_style_override", enabled) }
        _debugProMapStyleOverride.value = enabled
    }

    fun addSeenToiletId(id: String) {
        val seen = getSeenToiletIds().toMutableList()
        if (id !in seen) {
            seen.add(id)
            if (seen.size > 500) seen.removeAt(0)
            ensureInitialized().edit { putStringSet("seen_toilet_ids", seen.toSet()) }
        }
    }

    fun getSeenToiletIds(): List<String> =
        ensureInitialized().getStringSet("seen_toilet_ids", emptySet())?.toList() ?: emptyList()

    fun hasSeenRebrandIntro(): Boolean =
        ensureInitialized().getBoolean("did_see_wayloo_rebrand", false)

    fun markRebrandIntroSeen() {
        ensureInitialized().edit { putBoolean("did_see_wayloo_rebrand", true) }
    }

    /** True once the first-launch "What do you need?" step is done, or My Needs was already set up. */
    fun hasSeenNeedsOnboarding(): Boolean =
        ensureInitialized().getBoolean("did_see_needs_onboarding", false) || getMyNeedsProfile().isEnabled

    fun markNeedsOnboardingSeen() {
        ensureInitialized().edit { putBoolean("did_see_needs_onboarding", true) }
    }

    fun getSeenToiletCount(): Int =
        ensureInitialized().getStringSet("seen_toilet_ids", emptySet())?.size ?: 0
}
