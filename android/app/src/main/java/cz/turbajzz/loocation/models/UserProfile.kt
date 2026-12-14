package cz.turbajzz.loocation.models

data class UserProfile(
    val id: String,
    var name: String,
    var email: String,
    var showAuthorName: Boolean
)
