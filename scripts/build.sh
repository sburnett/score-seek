#!/bin/bash
# Generates the Xcode project and builds ScoreSeek.app. Run with --help for options.
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: scripts/build.sh [options]

Builds ScoreSeek.app in the Release configuration.

Options:
  --debug        Build the Debug configuration instead
  --test         Run the unit tests before building
  --install      Copy the built app to /Applications, replacing any existing copy
  --clean        Delete the build directory first
  -h, --help     Show this help
USAGE
}

die() {
    echo "error: $*" >&2
    exit 1
}

configuration=Release
run_tests=false
install=false
clean=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) configuration=Debug ;;
        --test) run_tests=true ;;
        --install) install=true ;;
        --clean) clean=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
    shift
done

cd "$(dirname "${BASH_SOURCE[0]}")/.."

command -v xcodegen >/dev/null \
    || die "XcodeGen is not installed. Install it with: brew install xcodegen"
xcodebuild -version >/dev/null 2>&1 \
    || die "xcodebuild is not usable. Install Xcode, open it once, then run: sudo xcode-select -s /Applications/Xcode.app"

build_dir="$PWD/build"
app="$build_dir/Build/Products/$configuration/ScoreSeek.app"
installed_app="/Applications/ScoreSeek.app"

if $clean; then
    rm -rf "$build_dir"
fi

xcodegen generate --quiet

xcodebuild_args=(
    -project ScoreSeek.xcodeproj
    -scheme ScoreSeek
    -destination "platform=macOS,arch=$(uname -m)"
    -derivedDataPath "$build_dir"
    -quiet
)

if $run_tests; then
    echo "Running tests..."
    xcodebuild "${xcodebuild_args[@]}" test
fi

echo "Building ($configuration)..."
xcodebuild "${xcodebuild_args[@]}" -configuration "$configuration" build
[[ -d "$app" ]] || die "build finished, but $app is missing"
echo "Built $app"

if $install; then
    if pgrep -xq ScoreSeek; then
        die "ScoreSeek is running. Quit it, then run this again."
    fi
    rm -rf "$installed_app"
    ditto "$app" "$installed_app"
    echo "Installed $installed_app"
fi
