// Pure Kotlin: the Drive file contract of schema/README.md. Mirrors the Python
// reference in tools/ and is tested against the same fixtures.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.android.lint)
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
}

tasks.test {
    // The shared contract fixtures live in schema/ at the repository root, two levels up.
    systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
    inputs.dir(rootDir.resolve("../../schema")).withPropertyName("contract")
}
