#!/bin/bash

set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"

mkdir -p .build
export CLANG_MODULE_CACHE_PATH="$project/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
configuration="${FINANCES_BUILD_CONFIGURATION:-release}"
build=(swift build --disable-sandbox --manifest-cache local -c "$configuration")
if [[ "${FINANCES_BUILD_UNIVERSAL:-0}" == 1 ]]; then
    build+=(--arch arm64 --arch x86_64)
fi

"${build[@]}" --product FinanceApp
bin_path="$("${build[@]}" --show-bin-path)"
if [[ "${FINANCES_BUILD_UNIVERSAL:-0}" == 1 ]]; then
    lipo -verify_arch arm64 "$bin_path/FinanceApp"
    lipo -verify_arch x86_64 "$bin_path/FinanceApp"
fi

staging="$(mktemp -d "$project/.build/finances-app.XXXXXX")"
app="$staging/Финансы.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_path/FinanceApp" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
if [[ -n "${FINANCES_UPDATE_REPOSITORY:-}" ]]; then
    plutil -replace FinancesUpdateRepository -string "$FINANCES_UPDATE_REPOSITORY" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"

codesign --force --sign - "$app"
codesign --verify --strict "$app"

destination="$project/Финансы.app"
if [[ -e "$destination" || -L "$destination" ]]; then
    archive="${TMPDIR:-/private/tmp}/Finances-Build-Archive"
    mkdir -p "$archive"
    previous="$(mktemp -d "$archive/build.XXXXXX")/Финансы.app"
    mv "$destination" "$previous"
    if ! mv "$app" "$destination"; then
        mv "$previous" "$destination"
        exit 1
    fi
else
    mv "$app" "$destination"
fi

printf '%s\n' "$destination"
