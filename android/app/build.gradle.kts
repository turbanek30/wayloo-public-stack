import java.util.Properties

val localProperties = Properties().apply {
    val f = rootProject.file("local.properties")
    if (f.exists()) load(f.inputStream())
}

fun localOrEnv(vararg names: String): String {
    return names.firstNotNullOfOrNull { name ->
        (localProperties[name] as String?)
            ?: System.getenv(name)
    } ?: ""
}

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    id("org.jetbrains.kotlin.plugin.serialization") version "2.2.10"
}

android {
    namespace = "cz.turbajzz.loocation"
    compileSdk = 36

    defaultConfig {
        applicationId = "cz.turbajzz.loocation"
        minSdk = 26
        targetSdk = 36
        versionCode = 20
        versionName = "2.4.1"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        buildConfigField("String", "BASE_URL", "\"https://urinomapa-backend.t-urbajzz.workers.dev/\"")
        buildConfigField("String", "TELEMETRYDECK_APP_ID", "\"${localProperties["TELEMETRYDECK_APP_ID"] ?: "BBD73440-AF19-4B90-9EAD-985D3620F9EE"}\"")
        buildConfigField("String", "MAPTILER_KEY", "\"${localProperties["MAPTILER_KEY"] ?: System.getenv("MAPTILER_KEY") ?: ""}\"")
        buildConfigField("String", "REVENUECAT_KEY", "\"${localProperties["REVENUECAT_KEY"] ?: System.getenv("REVENUECAT_KEY") ?: ""}\"")
        buildConfigField(
            "String",
            "GOOGLE_SERVER_CLIENT_ID",
            "\"${localOrEnv("GOOGLE_WEB_CLIENT_ID", "GOOGLE_SERVER_CLIENT_ID", "GOOGLE_CLIENT_ID_ANDROID")}\""
        )
    }

    signingConfigs {
        create("release") {
            val keystorePath = (localProperties["KEYSTORE_PATH"] as String?)
                ?: System.getenv("KEYSTORE_PATH")
                ?: "${System.getProperty("user.home")}/keystores/loocation-release.jks"
            storeFile = file(keystorePath)
            storePassword = localProperties["KEYSTORE_PASSWORD"] as String? ?: System.getenv("KEYSTORE_PASSWORD") ?: ""
            keyAlias = "loocation-alias"
            keyPassword = localProperties["KEY_PASSWORD"] as String? ?: System.getenv("KEY_PASSWORD") ?: ""
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true // Required for deobfuscation mapping file
            // Drops resources nothing references (Play Console memory recommendation).
            isShrinkResources = true
            signingConfig = signingConfigs.getByName("release")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            ndk {
                debugSymbolLevel = "FULL" // Resolve native symbols warning
            }
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.appcompat)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material3.adaptive.navigation.suite)
    implementation(libs.androidx.compose.material.icons.extended)

    // Network
    implementation(libs.retrofit)
    implementation(libs.okhttp)
    implementation(libs.okhttp.logging)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.retrofit.kotlinx.serialization.converter)

    // Maps & Location (OSM)
    implementation(libs.maplibre.android.sdk)
    implementation(libs.google.play.location)

    // Google Sign-In (Credential Manager)
    implementation(libs.google.identity)
    implementation(libs.androidx.credentials)
    implementation(libs.androidx.credentials.play.services.auth)

    // UI & Lifecycle
    implementation(libs.navigation.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.androidx.security.crypto)

    // RevenueCat — 9.x brings Play Billing Library 8, which Google Play requires
    // for updates. 10.x raises minSdk to 23 and drops restoring consumed purchases.
    implementation("com.revenuecat.purchases:purchases:9.29.1")

    // Analytics (privacy-focused, no advertising ID). Firebase Analytics/Crashlytics were
    // removed: they collected the advertising ID without consent and weren't used in code.
    // Crash reports come from Play Console → Android vitals.
    implementation(libs.telemetrydeck)

    testImplementation(libs.junit)
    androidTestImplementation(libs.androidx.junit)
    androidTestImplementation(libs.androidx.espresso.core)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    debugImplementation(libs.androidx.compose.ui.tooling)
    debugImplementation(libs.androidx.compose.ui.test.manifest)
}
