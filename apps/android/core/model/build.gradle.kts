// Pure Kotlin: the Drive-file domain rules, testable on the JVM without Android.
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
    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.serialization.json)
}

tasks.test {
    // The shared cases live in schema/ and fixtures/ at the repository root, two levels up.
    systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
    inputs.dir(rootDir.resolve("../../schema/fixtures")).withPropertyName("contractFixtures")
    inputs.dir(rootDir.resolve("../../fixtures/library-search")).withPropertyName("librarySearchFixtures")
    inputs.dir(rootDir.resolve("../../fixtures/library-sort")).withPropertyName("librarySortFixtures")
    inputs.dir(rootDir.resolve("../../fixtures/clips")).withPropertyName("clipsFixtures")
    inputs.dir(rootDir.resolve("../../fixtures/show-skips")).withPropertyName("showSkipsFixtures")
}
