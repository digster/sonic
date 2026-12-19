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
    // The shared contract fixtures live in schema/ at the repository root, two levels up.
    systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
    inputs.dir(rootDir.resolve("../../schema/fixtures")).withPropertyName("contractFixtures")
}
