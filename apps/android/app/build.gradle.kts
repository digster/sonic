import java.util.Properties

plugins {
    // AGP 9 compiles Kotlin itself (built-in Kotlin), so no separate kotlin-android plugin.
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization) // navigation keys
}

/*
 * Signing. Google sign-in for Drive is registered against the package name and the
 * fingerprint of the signing key, and Android only installs an update signed with the
 * same key, so every build the phone sees must be signed with one keystore. Its
 * location and passwords live in apps/android/keystore.properties, which git ignores:
 *
 *   storeFile=/absolute/path/to/sonic.jks
 *   storePassword=…
 *   keyAlias=sonic
 *   keyPassword=…
 *
 * Without that file (as in CI), debug builds use the SDK's debug key and release
 * builds are left unsigned.
 */
val keystoreFile = rootProject.file("keystore.properties")
val keystore = Properties().apply { if (keystoreFile.isFile) keystoreFile.inputStream().use(::load) }

android {
    namespace = "io.github.digster.sonic"
    // Android 17 QPR2 (API 37.2); the current Compose libraries require 37.1 or later.
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        // Fixed for good: the Drive OAuth client and installed updates depend on it.
        applicationId = "io.github.digster.sonic"
        minSdk = 36 // Android 16, the phone's version (decision D7)
        targetSdk = 37
        versionCode = 10
        versionName = "0.1.9"
    }

    signingConfigs {
        if (keystore.isNotEmpty()) {
            create("sonic") {
                storeFile = file(keystore.getProperty("storeFile"))
                storePassword = keystore.getProperty("storePassword")
                keyAlias = keystore.getProperty("keyAlias")
                keyPassword = keystore.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            // Same key as release, so a debug build can sign in to Drive and update in place.
            signingConfigs.findByName("sonic")?.let { signingConfig = it }
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfigs.findByName("sonic")?.let { signingConfig = it }
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    lint {
        abortOnError = true
        warningsAsErrors = true
        checkDependencies = true
        // A new release of a library is not a defect; dependency updates are deliberate.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion")
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true // Robolectric needs the merged resources
    }
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        allWarningsAsErrors = true
    }
}

dependencies {
    implementation(project(":core:model"))
    implementation(project(":core:data"))
    implementation(project(":core:directory"))
    implementation(project(":core:playback"))

    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.compose.material3)
    implementation(libs.timber)
    implementation(libs.navigation3.runtime)
    implementation(libs.navigation3.ui)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.viewmodel.navigation3)
    implementation(libs.kotlinx.serialization.core)
    implementation(libs.coil.compose)
    implementation(libs.coil.network.okhttp)
    implementation(libs.compose.material.icons.core)
    implementation(libs.reorderable)
    implementation(libs.work.runtime)
    implementation(libs.datastore.preferences)
    // Drive sign-in: Google Play services' authorization client, awaited as coroutines.
    implementation(libs.play.services.auth)
    implementation(libs.coroutines.play.services)
    debugImplementation(libs.compose.ui.tooling)

    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.compose.ui.test.junit4)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.work.testing)
    // The tests build a database through :core:data, whose Room classes are internal to it.
    testImplementation(libs.room.runtime)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.kotlinx.serialization.json) // shared fixtures
    testImplementation(testFixtures(project(":core:drive"))) // InMemoryDrive
    testImplementation(testFixtures(project(":core:playback"))) // FakeSpeaker
    testImplementation(libs.media3.exoplayer) // the player's own thread, which a test waits for
    debugImplementation(libs.compose.ui.test.manifest)
}
