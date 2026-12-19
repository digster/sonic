# Learnings

Things that cost time once. Read before working in the area.

## The Drive file contract

- **Python reads big integers exactly; Kotlin and Swift do not.** JSON numbers
  become doubles on both apps, so `9007199254740993` is read as `…992` there
  but exactly in Python. The contract therefore treats every number as a
  double (RFC 8785): a value no double holds exactly makes a file invalid, and
  integer literals are written as ECMAScript writes the double (`10^21` is
  `1e+21`). Python's `json` would otherwise make the reference implementation
  disagree with both apps.
- **String order is UTF-8 byte order.** Kotlin's `String.compareTo` compares
  UTF-16 units (an emoji sorts before U+FF61), and Swift's `String <` uses
  canonical equivalence (`é` equals `e` + U+0301). Compare UTF-8 bytes, or code
  points, for both sorting and merge tie-breaks.
- **Library JSON writers are not canonical.** Swift's `JSONEncoder` escapes
  `/`; kotlinx serialization keeps a number's source text in `JsonPrimitive`.
  Use a small hand-written writer and test it on `schema/fixtures/canonical`.
- **Write expected merge results by hand, from the rules.** Two fixtures
  first failed because a device that followed one show, which the other device
  then removed, correctly trips the empty-library guard. The fixture was wrong,
  not the code, and generating expectations from the code would have hidden it.

## Feed reading

- **`\d` means different things on each platform.** Python's `re` matches any
  Unicode digit (`١٢` reads as 12), Kotlin's `Regex` only 0-9, Swift's regex
  engines both. Every shared grammar is ASCII-only: `re.ASCII` in Python,
  `[0-9]` spelled out elsewhere. A test caught this in the reference reader.
- **Real feeds hide the channel's real title and link.** 30 of 37 surveyed
  feeds have an `<image><title>` and 16 put `atom:link` before `<link>`: read
  only direct children of `channel`, matched by namespace URI.
- **Pull parsers lose text.** Android's `XmlPullParser.nextText()` throws on a
  child element, and SAX-style parsers hand text over in pieces. A title's
  text is all character data inside the element, concatenated.
- **Use the reference reader in tools too.** The Spotify import had its own
  small reader; it now goes through `sonic_tools.feeds.reader`, so the keys it
  writes are the keys the apps will compute.

## Android build (AGP 9)

- AGP 9 has **built-in Kotlin**: do not apply `org.jetbrains.kotlin.android`.
  Configure the compiler with the `kotlin { compilerOptions { … } }` block.
- Compose libraries from BOM 2026.12 require **compileSdk 37.1 or later**. Use
  the minor-level DSL: `compileSdk { version = release(37) { minorApiLevel = 2 } }`,
  and install `platforms;android-37.2`.
- The framework has no `Theme.Material.DayNight.NoActionBar`. Use
  `Theme.Material.Light.NoActionBar` with a `values-night` override.
- `createComposeRule()` in `androidx.compose.ui.test.junit4` is deprecated;
  use `androidx.compose.ui.test.junit4.v2.createComposeRule`. With Kotlin
  warnings as errors the old one fails the build.
- In AGP 9, `./gradlew test` runs debug unit tests only.
- A pure JVM module is invisible to `:app`'s lint unless it applies
  `com.android.lint`.

## Cloud sessions

- **Maven Central rate-limits the container's shared address (HTTP 429)**,
  for Gradle and for Robolectric's own jar downloads. Do not change the
  project's repositories; add a container-only init script that prefers
  Google's mirror, `https://maven-central.storage-download.googleapis.com/maven2/`,
  at `~/.gradle/init.d/maven-central-mirror.gradle.kts`, and pass
  `robolectric.dependency.repo.url` to test tasks from the same script.
- The Android SDK is not preinstalled. Install the command-line tools into
  `/opt/android-sdk`, accept licences, then `platforms;android-37.2`,
  `build-tools;37.0.0` and `platform-tools`; export `ANDROID_HOME`.
- `curl` the Gradle `.sha256` file with `-L`: the URL redirects, and without
  `-L` the "checksum" is an HTML page. Gradle's wrapper then (rightly) refuses
  the distribution.
- `uv init` writes Claude as the package author. Replace it: the owner is
  `digster`.
