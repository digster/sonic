// Pure Kotlin: Sonic's handle on Google Drive's REST API (v3), the only store the
// apps share. Knows nothing of the database or the file contract's rules; the sync
// engine in :core:data drives it. Test fixtures hold an in-memory Drive for the
// engine's tests, so they need no HTTP.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.android.lint)
    `java-test-fixtures`
}

lint {
    abortOnError = true
    warningsAsErrors = true
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        allWarningsAsErrors = true
    }
}

dependencies {
    implementation(project(":core:sync")) // the strict JSON parser, for Drive's answers
    implementation(libs.okhttp)
    implementation(libs.coroutines.core)

    testFixturesImplementation(libs.coroutines.core)

    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}
