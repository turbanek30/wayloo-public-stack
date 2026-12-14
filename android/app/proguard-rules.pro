# Add project specific ProGuard rules here.
# You can control the set of applied configuration files using the
# proguardFiles setting in build.gradle.

# --- GLOBAL REFLECTION & GENERIC SIGNATURES ---
# This is critical for Retrofit, Kotlinx Serialization, and Coroutines
-keepattributes Signature, InnerClasses, EnclosingMethod, RuntimeVisibleAnnotations, RuntimeVisibleParameterAnnotations, AnnotationDefault

# --- KOTLIN COROUTINES ---
# Necessary for suspend functions in Retrofit to work in release builds
-keep class kotlin.Metadata { *; }
-keep class kotlin.coroutines.Continuation { *; }
-keepnames class kotlinx.coroutines.internal.MainDispatcherLoader
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler
-keepnames class kotlinx.coroutines.android.AndroidExceptionPreHandler
-keepnames class kotlinx.coroutines.android.AndroidDispatcherFactory

# --- MODELS & DTOs ---
# Keep ALL project models, their fields, and companion objects
-keep class cz.turbajzz.loocation.models.** { *; }
-keepclassmembers class cz.turbajzz.loocation.models.** { *; }
-keepclassmembernames class cz.turbajzz.loocation.models.** {
    *** Companion;
}
-keepnames class cz.turbajzz.loocation.models.** {
    *** Companion;
}

# --- NETWORK LAYER ---
# Keep the entire network package and LooCationApi interface
-keep class cz.turbajzz.loocation.network.** { *; }
-keep interface cz.turbajzz.loocation.network.** { *; }
-keep interface cz.turbajzz.loocation.network.LooCationApi {
    <methods>;
}

# --- KOTLINX SERIALIZATION ---
-keep class kotlinx.serialization.json.** { *; }
-keepclassmembers class * {
    @kotlinx.serialization.Serializable *;
}

# --- RETROFIT & OKHTTP ---
-dontwarn retrofit2.**
-keep class retrofit2.** { *; }
-keepattributes Signature, Exceptions

-dontwarn okhttp3.**
-keep class okhttp3.** { *; }
-dontwarn okio.**
-dontwarn javax.annotation.**
-dontwarn org.conscrypt.**

# --- STABILITY ---
-keepattributes SourceFile,LineNumberTable
-keepattributes *Annotation*