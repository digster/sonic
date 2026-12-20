#!/usr/bin/env bash
# Build, install and watch the Android app (apps/android) from one place.
#
# It finds what the build needs on its own (JDK 21, the Android SDK, adb), and
# checks the things that go wrong by hand before spending minutes on a build:
# a missing signing key, no phone, an unauthorised phone, two phones.
#
#   scripts/android.sh doctor            what was found, and what is missing
#   scripts/android.sh check             formatting, tests, lint and a debug build, as CI runs them
#   scripts/android.sh build [--debug]   the signed release APK (or the debug one)
#   scripts/android.sh install [--debug] build it, then install it on the connected phone
#   scripts/android.sh key               create the signing key and keystore.properties (once)
#   scripts/android.sh fingerprint       the key's SHA-1, for Google Cloud's Android client
#   scripts/android.sh log               follow Sonic's log on the phone
#
# Options: --dry-run prints the commands instead of running them;
# --serial <id> picks a phone when more than one is connected (or set ANDROID_SERIAL).
#
# Environment (all optional): JAVA_HOME (a JDK 21), ANDROID_HOME, ANDROID_SERIAL,
# SONIC_KEYSTORE_PROPERTIES (another keystore.properties, for trying `key` safely).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly SCRIPT_DIR REPO_ROOT
readonly ANDROID_DIR="$REPO_ROOT/apps/android"
readonly APP_ID="io.github.digster.sonic"
readonly KEY_ALIAS="sonic"
readonly PROPERTIES="${SONIC_KEYSTORE_PROPERTIES:-$ANDROID_DIR/keystore.properties}"

DRY_RUN=0
VARIANT="release"

# --- Output -------------------------------------------------------------------

if [[ -t 2 ]]; then
    readonly BOLD=$'\033[1m' RED=$'\033[31m' YELLOW=$'\033[33m' GREEN=$'\033[32m' RESET=$'\033[0m'
else
    readonly BOLD="" RED="" YELLOW="" GREEN="" RESET=""
fi

info() { printf '%s==>%s %s\n' "$BOLD" "$RESET" "$*" >&2; }
ok() { printf '%s  ok%s %s\n' "$GREEN" "$RESET" "$*" >&2; }
warn() { printf '%swarning:%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
die() {
    printf '%serror:%s %s\n' "$RED" "$RESET" "$1" >&2
    shift
    # Any further arguments are hints, one per line.
    for hint in "$@"; do printf '       %s\n' "$hint" >&2; done
    exit 1
}

# Runs a command, or only prints it with --dry-run.
run() {
    if ((DRY_RUN)); then
        printf '+'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

usage() {
    sed -n '2,/^$/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
}

# --- Finding the tools --------------------------------------------------------

# The major version of the JDK at $1 ("21"), or nothing.
jdk_major() {
    local release="$1/release"
    [[ -f $release ]] || return 0
    sed -n 's/^JAVA_VERSION="\([0-9]*\).*/\1/p' "$release"
}

# Gradle needs JDK 21: the build compiles for Java 21 and does not fetch a JDK.
# A JAVA_HOME pointing at another version (Java 8 on the owner's Mac) fails it.
find_jdk() {
    if [[ -n ${JAVA_HOME:-} && $(jdk_major "$JAVA_HOME") == 21 ]]; then
        return
    fi
    local found=""
    if [[ -x /usr/libexec/java_home ]]; then
        found="$(/usr/libexec/java_home -v 21 2>/dev/null || true)"
    fi
    if [[ -z $found ]]; then
        local candidate
        for candidate in /usr/lib/jvm/*21* /opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home; do
            if [[ -d $candidate && $(jdk_major "$candidate") == 21 ]]; then
                found="$candidate"
                break
            fi
        done
    fi
    [[ -n $found ]] || die "no JDK 21 found." \
        "Install one (Android Studio's, Zulu, Temurin or 'brew install openjdk@21')," \
        "or point JAVA_HOME at it."
    export JAVA_HOME="$found"
}

# The SDK, from the environment, local.properties or the usual places.
find_sdk() {
    local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
    if [[ -z $sdk && -f $ANDROID_DIR/local.properties ]]; then
        sdk="$(sed -n 's/^sdk\.dir=//p' "$ANDROID_DIR/local.properties")"
    fi
    if [[ -z $sdk ]]; then
        local candidate
        for candidate in "$HOME/Library/Android/sdk" "$HOME/Android/Sdk" /opt/android-sdk; do
            if [[ -d $candidate ]]; then
                sdk="$candidate"
                break
            fi
        done
    fi
    [[ -n $sdk && -d $sdk ]] || die "no Android SDK found." \
        "Install Android Studio, or the command-line tools, and set ANDROID_HOME."
    export ANDROID_HOME="$sdk"
}

find_adb() {
    # adb lives in the SDK; look there first, even before a build has found it.
    if [[ -z ${ANDROID_HOME:-} ]] && (find_sdk) 2>/dev/null; then
        find_sdk
    fi
    if [[ -x ${ANDROID_HOME:-}/platform-tools/adb ]]; then
        ADB="$ANDROID_HOME/platform-tools/adb"
    elif command -v adb >/dev/null; then
        ADB="$(command -v adb)"
    else
        die "adb not found." "Install the SDK's platform-tools (Android Studio, SDK Manager)."
    fi
}

# Every build that reaches the phone must be signed with the one key: Android
# only updates an app signed with the key it was installed with, and Google
# sign-in is registered against that key. Without keystore.properties Gradle
# falls back to the SDK's debug key, whose build the phone refuses as an update.
require_signing() {
    [[ -f $PROPERTIES ]] || die "no $PROPERTIES, so the build would not be signed with Sonic's key." \
        "Create the key once with: scripts/android.sh key"
    local store
    store="$(sed -n 's/^storeFile=//p' "$PROPERTIES")"
    [[ -n $store && -f $store ]] || die "the key named in $PROPERTIES ($store) is missing." \
        "Restore it from your backup; a new key cannot update the installed app."
}

# Exactly one phone that has accepted this computer. Sets ANDROID_SERIAL for adb.
pick_device() {
    find_adb
    local -a ready=() unauthorized=() offline=()
    local serial state
    while read -r serial state _; do
        case "$state" in
            device) ready+=("$serial") ;;
            unauthorized) unauthorized+=("$serial") ;;
            offline) offline+=("$serial") ;;
        esac
    done < <("$ADB" devices | tail -n +2)

    if [[ -n ${ANDROID_SERIAL:-} ]]; then
        local wanted
        for wanted in "${ready[@]+"${ready[@]}"}"; do
            [[ $wanted == "$ANDROID_SERIAL" ]] && return
        done
        die "phone $ANDROID_SERIAL is not connected and authorised." "Connected: ${ready[*]:-none}"
    fi
    if ((${#ready[@]} == 1)); then
        export ANDROID_SERIAL="${ready[0]}"
        return
    fi
    if ((${#ready[@]} > 1)); then
        die "more than one phone is connected: ${ready[*]}." "Pick one with --serial <id>."
    fi
    if ((${#unauthorized[@]})); then
        die "the phone has not accepted this computer yet (unauthorized)." \
            "Unlock it and accept 'Allow USB debugging?'." \
            "No prompt? Set the phone's 'Use USB for' to Transferring files, and turn off Auto Blocker" \
            "(Settings, Security and privacy) while installing."
    fi
    if ((${#offline[@]})); then
        die "the phone is offline to adb." "Unplug and plug it back in, or run: $ADB kill-server"
    fi
    die "no phone found." \
        "Connect it by cable with USB debugging on (Settings, Developer options)," \
        "or pair it over Wi-Fi: adb pair <address>, then adb connect <address>."
}

run_gradle() {
    find_jdk
    find_sdk
    info "Gradle with JDK $(jdk_major "$JAVA_HOME") at $JAVA_HOME"
    (cd "$ANDROID_DIR" && run ./gradlew "$@")
}

apk_path() {
    echo "$ANDROID_DIR/app/build/outputs/apk/$VARIANT/app-$VARIANT.apk"
}

# --- Commands -----------------------------------------------------------------

cmd_doctor() {
    local problems=0
    if (find_jdk) 2>/dev/null; then
        find_jdk
        ok "JDK 21: $JAVA_HOME"
    else
        warn "no JDK 21 (set JAVA_HOME, or install one)"
        problems=1
    fi
    if (find_sdk) 2>/dev/null; then
        find_sdk
        ok "Android SDK: $ANDROID_HOME"
    else
        warn "no Android SDK (set ANDROID_HOME)"
        problems=1
    fi
    if (find_adb) 2>/dev/null; then
        find_adb
        ok "adb: $ADB"
    else
        warn "no adb"
        problems=1
    fi
    if (require_signing) 2>/dev/null; then
        ok "signing key: $(sed -n 's/^storeFile=//p' "$PROPERTIES")"
    else
        warn "no signing key yet: scripts/android.sh key"
        problems=1
    fi
    if (pick_device) 2>/dev/null; then
        pick_device
        ok "phone: $ANDROID_SERIAL ($("$ADB" shell getprop ro.product.model | tr -d '\r'))"
        local installed
        installed="$("$ADB" shell dumpsys package "$APP_ID" | sed -n 's/^ *versionName=//p' | head -n 1 | tr -d '\r')"
        ok "Sonic on the phone: ${installed:-not installed}"
    else
        warn "no phone ready (scripts/android.sh install says why)"
    fi
    return "$problems"
}

cmd_check() {
    run_gradle spotlessCheck test lint assembleDebug
}

cmd_build() {
    require_signing
    local task="assembleRelease"
    [[ $VARIANT == debug ]] && task="assembleDebug"
    run_gradle "$task"
    ((DRY_RUN)) || ok "built $(apk_path)"
}

cmd_install() {
    # Find the phone before a build that takes a minute or more.
    pick_device
    cmd_build
    local apk
    apk="$(apk_path)"
    info "installing on $ANDROID_SERIAL"
    # --user 0: Samsung's Secure Folder is another Android user (150), which adb may
    # not touch; without it the install fails with "Shell does not have permission".
    local output
    if ((DRY_RUN)); then
        run "$ADB" install -r --user 0 "$apk"
        return
    fi
    if ! output="$("$ADB" install -r --user 0 "$apk" 2>&1)"; then
        printf '%s\n' "$output" >&2
        if [[ $output == *INSTALL_FAILED_UPDATE_INCOMPATIBLE* ]]; then
            die "the installed Sonic was signed with another key." \
                "Uninstalling it would delete its library, so this script will not." \
                "If you are sure, run: $ADB uninstall --user 0 $APP_ID, then install again."
        fi
        die "the install failed (above)." "If Auto Blocker is on (Settings, Security and privacy), turn it off while installing."
    fi
    local installed
    installed="$("$ADB" shell dumpsys package "$APP_ID" | sed -n 's/^ *versionName=//p' | head -n 1 | tr -d '\r')"
    ok "Sonic $installed installed on $ANDROID_SERIAL"
}

cmd_key() {
    [[ -f $PROPERTIES ]] && die "$PROPERTIES already exists; Sonic has its key." \
        "Never replace it: a new key cannot update the installed app or keep its Google sign-in."
    local keystore="${KEYSTORE:-$HOME/keys/sonic.jks}"
    [[ -e $keystore ]] && die "$keystore already exists." \
        "Point keystore.properties at it by hand (README, Signing), or choose --keystore <path>."
    find_jdk
    local keytool="$JAVA_HOME/bin/keytool"

    info "creating the signing key at $keystore"
    if ((DRY_RUN)); then
        run "$keytool" -genkeypair -keystore "$keystore" -storetype PKCS12 -alias "$KEY_ALIAS" "(password asked)"
        return
    fi
    printf 'Choose a password for the key (at least 6 characters; it is not shown): ' >&2
    # IFS= keeps leading and trailing spaces, which are part of a password.
    local password confirm
    IFS= read -rs password
    printf '\nAgain: ' >&2
    IFS= read -rs confirm
    printf '\n' >&2
    [[ $password == "$confirm" ]] || die "the two passwords differ."
    ((${#password} >= 6)) || die "keytool needs at least 6 characters."

    mkdir -p "$(dirname "$keystore")"
    # The password reaches keytool through the environment, never the command line
    # (which other processes can read). PKCS12 has one password for store and key.
    SONIC_KEY_PASSWORD="$password" "$keytool" -genkeypair -v \
        -keystore "$keystore" -storetype PKCS12 -alias "$KEY_ALIAS" \
        -keyalg RSA -keysize 4096 -validity 36500 -dname "CN=Sonic" \
        -storepass:env SONIC_KEY_PASSWORD -keypass:env SONIC_KEY_PASSWORD >/dev/null 2>&1 ||
        die "keytool could not create the key."
    chmod 600 "$keystore"

    # Written with only the owner able to read it; git ignores it.
    (
        umask 077
        printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=%s\nkeyPassword=%s\n' \
            "$keystore" "$password" "$KEY_ALIAS" "$password" >"$PROPERTIES"
    )
    ok "key created; $PROPERTIES points at it"
    warn "back up $keystore and its password somewhere safe: losing either means reinstalling Sonic."
    cmd_fingerprint
}

cmd_fingerprint() {
    require_signing
    find_jdk
    local store password
    store="$(sed -n 's/^storeFile=//p' "$PROPERTIES")"
    password="$(sed -n 's/^storePassword=//p' "$PROPERTIES")"
    local sha1
    sha1="$(SONIC_KEY_PASSWORD="$password" "$JAVA_HOME/bin/keytool" -list -v -keystore "$store" \
        -alias "$KEY_ALIAS" -storepass:env SONIC_KEY_PASSWORD 2>/dev/null | sed -n 's/^.*SHA1: *//p')"
    [[ -n $sha1 ]] || die "could not read the key's fingerprint."
    info "SHA-1 for Google Cloud's Android client (package $APP_ID):"
    printf '%s\n' "$sha1"
}

cmd_log() {
    pick_device
    info "Sonic's log on $ANDROID_SERIAL (Ctrl-C to stop)"
    if ((DRY_RUN)); then
        run "$ADB" logcat -v time
        return
    fi
    # Sonic's tags all start with "sonic."; AndroidRuntime carries crashes.
    "$ADB" logcat -v time | grep --line-buffered -E "sonic\.|AndroidRuntime"
}

# --- Arguments ----------------------------------------------------------------

main() {
    local command=""
    KEYSTORE=""
    while (($#)); do
        case "$1" in
            --dry-run) DRY_RUN=1 ;;
            --debug) VARIANT="debug" ;;
            --serial)
                [[ $# -ge 2 ]] || die "--serial needs a device id."
                export ANDROID_SERIAL="$2"
                shift
                ;;
            --keystore)
                [[ $# -ge 2 ]] || die "--keystore needs a path."
                KEYSTORE="$2"
                shift
                ;;
            -h | --help | help)
                usage
                return
                ;;
            -*) die "unknown option $1 (see --help)." ;;
            *)
                [[ -z $command ]] || die "one command at a time (see --help)."
                command="$1"
                ;;
        esac
        shift
    done
    case "$command" in
        doctor) cmd_doctor ;;
        check) cmd_check ;;
        build) cmd_build ;;
        install) cmd_install ;;
        key) cmd_key ;;
        fingerprint) cmd_fingerprint ;;
        log) cmd_log ;;
        "")
            usage
            exit 2
            ;;
        *) die "unknown command '$command' (see --help)." ;;
    esac
}

main "$@"
