// The local library: a Room database of shows, episodes and listening state, and the
// repository that subscribes and refreshes feeds. Synced records carry change times and
// removal markers from the start (plan, phase 1), so Drive sync needs no migration.
plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.ksp)
    alias(libs.plugins.room)
}

android {
    namespace = "io.github.digster.sonic.core.data"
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
    testOptions {
        unitTests.isIncludeAndroidResources = true
        // The shared cases (fixtures/transcripts) are read where they are.
        unitTests.all {
            it.systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
            it.inputs.dir(rootDir.resolve("../../fixtures/transcripts")).withPropertyName("transcripts")
        }
    }
    // The exported schemas, for MigrationTestHelper.
    sourceSets
        .getByName("test")
        .assets.directories
        .add("$projectDir/schemas")
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        allWarningsAsErrors = true
    }
}

room {
    // Committed, so every schema change is reviewed and migrations can be tested.
    schemaDirectory("$projectDir/schemas")
}

dependencies {
    api(project(":core:model"))
    api(project(":core:feed"))
    api(project(":core:drive")) // the sync engine takes a DriveApi
    api(project(":core:sync")) // its reports name the contract's kinds and merge modes

    implementation(libs.room.runtime)
    implementation(libs.room.ktx)
    ksp(libs.room.compiler)
    implementation(libs.okhttp)
    implementation(libs.coroutines.core)
    implementation(libs.timber)

    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.room.testing)
    testImplementation(testFixtures(project(":core:drive"))) // InMemoryDrive
}
