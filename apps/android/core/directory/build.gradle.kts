// Pure Kotlin: finding shows. Reads the podcast directory's answers, what was pasted
// into search, and Spotify's pages by the rules of fixtures/directory/README.md, and
// asks the iTunes Search API and Spotify over OkHttp. Knows nothing of the database:
// the app follows what it finds through :core:data.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.android.lint) // lets :app's lint run with checkDependencies cover this module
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
    api(project(":core:model")) // FeedAddress and the white-space rules
    implementation(project(":core:sync")) // the strict JSON reader, for the directory's answers
    implementation(libs.okhttp)
    implementation(libs.coroutines.core)

    testImplementation(project(":core:sync")) // canonical JSON, to compare with the expected files
    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}

tasks.test {
    // The shared cases live in fixtures/directory at the repository root, two levels up.
    systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
    inputs.dir(rootDir.resolve("../../fixtures/directory")).withPropertyName("directoryCases")
}
