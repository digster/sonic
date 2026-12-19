// The feed reader: RSS bytes to a normalised feed, by the rules of fixtures/feeds/README.md.
// An Android library because it uses the platform's XML pull parser; tested with Robolectric,
// which runs that same parser on the JVM, against the shared corpus.
plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "io.github.digster.sonic.core.feed"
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
        unitTests.all {
            // The corpus lives in fixtures/feeds at the repository root, two levels up.
            it.systemProperty("sonic.repoRoot", rootDir.resolve("../..").canonicalPath)
            it.inputs.dir(rootDir.resolve("../../fixtures/feeds/cases")).withPropertyName("feedCorpus")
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
    implementation(project(":core:model"))

    testImplementation(project(":core:sync")) // canonical JSON, to compare with the expected files
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
}
