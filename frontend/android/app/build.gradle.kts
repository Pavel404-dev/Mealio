import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Opt in only for the CI QA build. Never modify the default debug configuration:
// local debug and the existing release configuration still use that configuration.
val qaSigningEnabled = providers.environmentVariable("MEALIO_QA_SIGNING").orNull.let {
    require(it == null || it == "true") { "MEALIO_QA_SIGNING must be true or unset" }
    it == "true"
}

// Flutter passes --dart-define values as comma-separated, base64-encoded entries.
// Keep the sideloaded phone build separate from the QA package and emulator.
val defines = providers.gradleProperty("dart-defines").orNull.orEmpty().split(',')
fun hasDefine(value: String) = Base64.getEncoder().encodeToString(value.toByteArray()) in defines
// Preserve the installed package when the staging server switches to the
// new registration API. Only the original staging flag selects the old API.
val legacyAlpha = hasDefine("TARELINO_STAGING_ALPHA=true")
val currentAlpha = hasDefine("TARELINO_PHONE_ALPHA=true")
require(!(legacyAlpha && currentAlpha)) { "Choose one phone Alpha API" }
val phoneAlpha = legacyAlpha || currentAlpha
if (phoneAlpha) {
    require(!qaSigningEnabled) { "Phone Alpha cannot use the QA signing configuration" }
    require(hasDefine("API_BASE_URL=https://backend-staging-362e.up.railway.app")) {
        "Phone Alpha requires the configured HTTPS staging origin"
    }
}

fun qaSigningValue(name: String): String =
    providers.environmentVariable(name).orNull?.takeIf { it.isNotEmpty() }
        ?: throw GradleException("Missing required QA signing setting: $name")

android {
    namespace = "com.mealio.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (phoneAlpha) "com.mealio.app.tarelinoalpha" else "com.mealio.app"
        manifestPlaceholders["tarelinoAppLabel"] = if (phoneAlpha) "Tarelino Alpha" else "Tarelino"
        if (phoneAlpha) {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(listOf("arm64-v8a", "armeabi-v7a"))
            }
        }
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (qaSigningEnabled) {
        signingConfigs.create("stagingQa") {
            storeFile = file(qaSigningValue("MEALIO_QA_KEYSTORE_PATH"))
            require(storeFile!!.isFile) { "QA keystore is unavailable" }
            storeType = "JKS"
            storePassword = qaSigningValue("ANDROID_QA_STORE_PASSWORD")
            keyAlias = qaSigningValue("ANDROID_QA_KEY_ALIAS")
            keyPassword = qaSigningValue("ANDROID_QA_KEY_PASSWORD")
        }
    }

    buildTypes {
        debug {
            if (qaSigningEnabled) {
                signingConfig = signingConfigs.getByName("stagingQa")
            }
        }
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.credentials:credentials:1.6.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.6.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.2.1")
}
