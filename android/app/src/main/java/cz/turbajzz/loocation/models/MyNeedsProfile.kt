package cz.turbajzz.loocation.models

import kotlinx.serialization.Serializable

@Serializable
enum class MedicalCondition {
    NONE,
    IBD,
    CROHNS,
    COLITIS,
    OSTOMY,
    PREGNANCY,
    OTHER
}

@Serializable
data class MyNeedsProfile(
    val condition: MedicalCondition = MedicalCondition.NONE,
    val needsChangingPlaces: Boolean = false,
    val needsOstomyFriendly: Boolean = false,
    val needsSympathetic: Boolean = false,
    val needsBabyChanging: Boolean = false,
    val needsWheelchair: Boolean = false,
    val needsFreeOnly: Boolean = false,
    val isEnabled: Boolean = false,
    // Explicit consent (GDPR art. 9) given in the My Needs screen. Profiles saved by
    // versions up to 2.4.1 have none, so they stay unused until the user agrees.
    val consentGiven: Boolean = false
) {
    /** Whether the profile may switch map filters on. */
    val isActive: Boolean get() = isEnabled && consentGiven
}
