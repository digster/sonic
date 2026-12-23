// Playback: the Media3 service that plays episodes in the background, and the recorder
// that turns listening into progress and history. The app talks to the service through
// PlayerConnection, a MediaController wrapper.
plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "io.github.digster.sonic.core.playback"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }
    defaultConfig {
        minSdk = 36
    }
    lint {
        abortOnError = true
        warningsAsErrors = true
    }
    // A speaker without a network, for this module's tests and the app's.
    testFixtures {
        enable = true
    }
    testOptions {
        unitTests.all {
            // The shared cases (fixtures/voice-boost) are read where they are.
            it.systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
            it.inputs.dir(rootDir.resolve("../../fixtures/voice-boost")).withPropertyName("voiceBoost")
        }
    }
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        allWarningsAsErrors = true
    }
}

dependencies {
    api(project(":core:data"))
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.datasource.okhttp)
    // Chapter metadata types (ID3 CHAP frames, QuickTime chapters), used directly.
    implementation(libs.media3.extractor)
    // Cuts clips out of episodes.
    implementation(libs.media3.transformer)
    api(libs.media3.session)
    implementation(libs.androidx.core.ktx)
    implementation(libs.coroutines.core)
    // Google Cast: finding speakers (MediaRouter) and playing on them.
    implementation(libs.play.services.cast.framework)
    implementation(libs.androidx.mediarouter)
    implementation(libs.timber)

    testFixturesImplementation(libs.coroutines.core)

    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    // Media3's metadata and player classes need Android's looper and parcels.
    testImplementation(libs.robolectric)
}
