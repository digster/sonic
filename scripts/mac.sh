#!/usr/bin/env bash
# Build, run and install the Mac app (apps/apple) from one place.
#
#   scripts/mac.sh doctor           what was found (macOS, Xcode), and what is missing
#   scripts/mac.sh check            formatting, SonicKit's tests and the app's tests, as CI runs them
#   scripts/mac.sh build [--debug]  build the app (Release by default) and print where it is
#   scripts/mac.sh run              build the Debug app and open it
#   scripts/mac.sh install          build Release and copy it to /Applications (or --to <folder>)
#   scripts/mac.sh sign             sign with the Apple Development certificate in the Keychain (once)
#   scripts/mac.sh log              stream Sonic's log
#   scripts/mac.sh xcode            open the project in Xcode
#
# Options: --dry-run prints the commands instead of running them.
#
# No Apple developer account is needed: the app is signed to run on this Mac only.
# With a certificate (free with an Apple account, Xcode makes it) macOS knows one build
# from the next as the same app, so what it was allowed stays allowed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly SCRIPT_DIR REPO_ROOT
readonly APPLE_DIR="$REPO_ROOT/apps/apple"
readonly BUNDLE_ID="io.github.digster.sonic"
readonly APP_NAME="Sonic.app"
# Inside apps/apple/build/, which git ignores. Spotlight skips folders named
# .noindex, so it offers the installed Sonic and not every build of it.
readonly DERIVED_DATA="$APPLE_DIR/build/DerivedData.noindex"
# Tells macOS about an app; it has no command of its own on the path.
readonly LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# Names the certificate that signs the app; git ignores it (apps/apple/Signing.xcconfig).
readonly SIGNING="$APPLE_DIR/Signing.local.xcconfig"
# The app targets the macOS it is built on (plan, decision D7), so Xcode 27.
readonly XCODE_MAJOR=27
# The checks CI runs, on the same paths (.github/workflows/apple.yml).
readonly FORMAT_PATHS=(SonicKit/Package.swift SonicKit/Sources SonicKit/Tests Sonic SonicTests)

DRY_RUN=0
CONFIGURATION="Release"
DESTINATION="/Applications"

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

# --- Checks -------------------------------------------------------------------

require_xcode() {
    [[ $(uname -s) == Darwin ]] || die "the Mac app builds on macOS only."
    command -v xcodebuild >/dev/null || die "xcodebuild not found." "Install Xcode $XCODE_MAJOR from the App Store."
    local version
    # "Xcode 27.3" on the first line. With only the command-line tools selected,
    # xcodebuild fails here, so say how to select Xcode itself.
    version="$(xcodebuild -version 2>/dev/null | sed -n 's/^Xcode \([0-9]*\).*/\1/p')" ||
        true
    [[ -n $version ]] || die "xcodebuild cannot find Xcode (only the command-line tools are selected?)." \
        "Run: sudo xcode-select -s /Applications/Xcode.app"
    ((version >= XCODE_MAJOR)) || die "Xcode $version found; Sonic needs Xcode $XCODE_MAJOR or later."
}

app_path() {
    echo "$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME"
}

xcodebuild_app() {
    require_xcode
    (cd "$APPLE_DIR" && run xcodebuild "$@" -project Sonic.xcodeproj -scheme Sonic \
        -destination 'platform=macOS' -derivedDataPath "$DERIVED_DATA" -quiet)
}

# The bundle id of the app at $1, or nothing.
bundle_id_of() {
    /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

is_running() {
    [[ $(osascript -e "application id \"$BUNDLE_ID\" is running" 2>/dev/null) == true ]]
}

# --- Commands -----------------------------------------------------------------

cmd_doctor() {
    ok "macOS $(sw_vers -productVersion 2>/dev/null || echo '?')"
    if (require_xcode) 2>/dev/null; then
        ok "$(xcodebuild -version | head -n 1) at $(xcode-select -p)"
    else
        require_xcode # prints why
    fi
    if command -v swift >/dev/null && swift format --version >/dev/null 2>&1; then
        ok "swift format $(swift format --version 2>/dev/null)"
    else
        warn "swift format is missing (it comes with Xcode's toolchain); check cannot lint"
    fi
    if [[ -f $SIGNING ]]; then
        ok "signed with your Apple Development certificate"
    else
        ok "signed to run on this Mac only (scripts/mac.sh sign makes what macOS allowed last)"
    fi
    local installed="$DESTINATION/$APP_NAME"
    if [[ -d $installed && $(bundle_id_of "$installed") == "$BUNDLE_ID" ]]; then
        ok "installed: $installed ($(defaults read "$installed/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo '?'))"
    else
        ok "not installed in $DESTINATION yet"
    fi
}

cmd_check() {
    require_xcode
    info "formatting"
    (cd "$APPLE_DIR" && run swift format lint --strict --recursive "${FORMAT_PATHS[@]}")
    info "SonicKit tests"
    (cd "$APPLE_DIR/SonicKit" && run swift test -Xswiftc -warnings-as-errors)
    info "app tests"
    # Debug, as Xcode's own test action builds it.
    CONFIGURATION="Debug"
    xcodebuild_app test
    ok "all checks passed"
}

cmd_build() {
    info "building Sonic ($CONFIGURATION)"
    xcodebuild_app build -configuration "$CONFIGURATION"
    ((DRY_RUN)) && return
    [[ -d $(app_path) ]] || die "the build finished but $(app_path) is missing."
    ok "built $(app_path)"
}

cmd_run() {
    CONFIGURATION="Debug"
    cmd_build
    info "opening Sonic"
    run open "$(app_path)"
}

cmd_install() {
    local target="$DESTINATION/$APP_NAME"
    # Only ever replace a Sonic: anything else at that path is left alone.
    if [[ -e $target && $(bundle_id_of "$target") != "$BUNDLE_ID" ]]; then
        die "$target exists but is not Sonic ($(bundle_id_of "$target"))." "Move it away, or install elsewhere with --to <folder>."
    fi
    [[ -d $DESTINATION ]] || die "$DESTINATION does not exist."
    [[ -w $DESTINATION ]] || die "$DESTINATION is not writable by you." "Install to ~/Applications instead: --to ~/Applications"

    CONFIGURATION="Release"
    cmd_build
    if ! ((DRY_RUN)) && is_running; then
        info "asking the running Sonic to quit"
        osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null
        local waited=0
        while is_running && ((waited < 20)); do
            sleep 0.5
            waited=$((waited + 1))
        done
        is_running && die "Sonic is still running; quit it and install again."
    fi
    info "copying to $target"
    # Into a temporary name first, then swapped in, so a failed copy never leaves
    # a half-written app where the old one was.
    local staging="$DESTINATION/.$APP_NAME.installing"
    run rm -rf "$staging"
    run ditto "$(app_path)" "$staging"
    run rm -rf "$target"
    run mv "$staging" "$target"
    # An incremental build leaves the app folder's own date as it was, and ditto
    # keeps it. The Dock and Spotlight go by that date, so without a new one they
    # keep showing the icon and name of the version before.
    run touch "$target"
    [[ -x $LSREGISTER ]] && run "$LSREGISTER" -f "$target"
    ((DRY_RUN)) && return
    ok "Sonic installed: $target (open it from Applications or Spotlight)"
}

cmd_sign() {
    local certificate team
    certificate="$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null || true)"
    # The team's id is the subject's organisational unit.
    team="$(sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' <<<"$certificate")"
    [[ -n $team ]] || die "no Apple Development certificate in the Keychain." \
        "Xcode makes one: Settings, Apple Accounts, your account, Manage Certificates, +, Apple Development."
    if ((DRY_RUN)); then
        ok "would write $SIGNING"
        return
    fi
    printf '// Written by scripts/mac.sh sign; not for git.\nDEVELOPMENT_TEAM = %s\nCODE_SIGN_IDENTITY = Apple Development\n' \
        "$team" >"$SIGNING"
    ok "from the next build on, Sonic is signed with your certificate"
    warn "macOS asks once more for what Sonic keeps in the Keychain: choose Always Allow"
}

cmd_log() {
    info "Sonic's log (Ctrl-C to stop)"
    run log stream --level debug --predicate "subsystem == \"$BUNDLE_ID\""
}

cmd_xcode() {
    run open "$APPLE_DIR/Sonic.xcodeproj"
}

# --- Arguments ----------------------------------------------------------------

main() {
    local command=""
    while (($#)); do
        case "$1" in
            --dry-run) DRY_RUN=1 ;;
            --debug) CONFIGURATION="Debug" ;;
            --to)
                [[ $# -ge 2 ]] || die "--to needs a folder."
                DESTINATION="${2%/}"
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
        run) cmd_run ;;
        install) cmd_install ;;
        sign) cmd_sign ;;
        log) cmd_log ;;
        xcode) cmd_xcode ;;
        "")
            usage
            exit 2
            ;;
        *) die "unknown command '$command' (see --help)." ;;
    esac
}

main "$@"
