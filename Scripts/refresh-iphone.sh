#!/bin/bash

set -euo pipefail
umask 077

project="$(cd "$(dirname "$0")/.." && pwd -P)"
bundle="local.vihlyanec.finances.dev"
action="${1:---help}"

if [[ "$action" == --help ]]; then
    cat <<'HELP'
Использование: refresh-iphone.sh КОМАНДА TEAM_ID DEVICE_UDID [ПАПКА_СОСТОЯНИЯ]

  --install-now   Собрать и обновить «Финансы» на iPhone.
  --build-only    Собрать подписанное приложение для установки позже.
  --install-built Установить последнюю проверенную сборку без пересборки.
  --refresh       Попробовать обновить подпись, когда до её окончания осталось 48 часов.
  --status        Показать срок установленной подписи и результат последней попытки.
HELP
    exit 0
fi

already_locked=false
if [[ "$action" == --with-lock ]]; then
    already_locked=true
    shift
    action="${1:-}"
fi

team="${2:-}"
device="${3:-}"
state="${4:-$project/.build/iphone-signing}"
case "$action" in
    --install-now|--build-only|--install-built|--refresh|--status) ;;
    *) printf 'Неизвестная команда. Запусти с --help.\n' >&2; exit 64 ;;
esac
if [[ ! "$team" =~ ^[A-Z0-9]{10}$ || ! "$device" =~ ^[A-Fa-f0-9-]{24,40}$ || "$state" != /* ]]; then
    printf 'Нужны Team ID из Xcode, UDID iPhone и абсолютный путь к папке состояния.\n' >&2
    exit 64
fi

expiry_file="$state/installed-expiry.txt"
status_file="$state/last-status.txt"
built_expiry_file="$state/built-expiry.txt"
attempt_file="$state/last-build-attempt.txt"
if [[ "$action" == --status ]]; then
    if [[ -r "$expiry_file" ]]; then
        printf 'Истечение подписи (UTC): %s\n' "$(<"$expiry_file")"
    else
        printf 'Нет подтверждённой установки.\n'
    fi
    if [[ -r "$status_file" ]]; then cat "$status_file"; fi
    exit 0
fi

mkdir -p "$state"
if [[ "$already_locked" == false ]]; then
    exec /usr/bin/lockf -k -s -t 0 "$state/run.lock" /bin/bash \
        "$project/Scripts/refresh-iphone.sh" --with-lock "$action" "$team" "$device" "$state"
fi

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

report() {
    local message="$1"
    printf '%s %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S %z')" "$message" > "$status_file"
    if [[ "$action" != --refresh ]]; then printf '%s\n' "$message" >&2; fi
}

epoch() {
    /bin/date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" '+%s'
}

device_ready() {
    /usr/bin/xcrun devicectl device info lockState --device "$device" --timeout 12 --json-output - \
        2> "$state/device.log" | /usr/bin/python3 -c '
import json
import sys

try:
    result = json.load(sys.stdin)["result"]
except (KeyError, ValueError):
    sys.exit(1)
sys.exit(result.get("unlockedSinceBoot") is not True)
'
}

now="$(/bin/date '+%s')"
previous_expiry=0
if [[ -r "$expiry_file" ]]; then
    if ! previous_expiry="$(epoch "$(<"$expiry_file")")"; then
        report 'Не читается дата последней установки. Нужна проверка состояния.'
        exit 1
    fi
fi

if [[ "$action" == --refresh ]] && (( previous_expiry - now > 48 * 60 * 60 )); then
    report 'Подпись действует. Обновление пока не требуется.'
    exit 0
fi

products="$state/DerivedData/Build/Products/Debug-iphoneos"
app="$products/Финансы.app"

reuse_build=false
if [[ "$action" == --install-built ]]; then
    reuse_build=true
elif [[ "$action" == --refresh && -s "$built_expiry_file" && -r "$app/embedded.mobileprovision" ]]; then
    if built_expiry="$(epoch "$(<"$built_expiry_file")")" && (( built_expiry > now && built_expiry > previous_expiry )); then
        reuse_build=true
    fi
fi

if [[ "$action" == --refresh ]]; then
    if [[ "$reuse_build" == true ]] && ! device_ready; then
        report 'Сборка готова. Установка ждёт доступный iPhone, разблокированный хотя бы раз после перезапуска.'
        exit 0
    fi
    if [[ "$reuse_build" == false ]] && (( previous_expiry == 0 )); then
        report 'Сначала нужна проверенная сборка из проекта.'
        exit 0
    fi
fi

if [[ "$reuse_build" == false ]]; then
    if [[ "$action" == --refresh && -s "$attempt_file" ]]; then
        read -r last_attempt < "$attempt_file"
        if [[ "$last_attempt" =~ ^[0-9]+$ ]] && (( now - last_attempt < 60 * 60 )); then
            report 'Повторю запрос новой подписи после паузы.'
            exit 0
        fi
    fi
    printf '%s\n' "$now" > "$attempt_file"
    : > "$built_expiry_file"
    report 'Готовлю подписанную сборку «Финансов».'
    archive="${TMPDIR:-/private/tmp}/Finances-Build-Archive"
    mkdir -p "$archive"
    stage="$(/usr/bin/mktemp -d "${TMPDIR:-/private/tmp}/finances-iphone-signing.XXXXXX")"
    trap '/bin/mv "$stage" "$archive/"' EXIT
    mkdir -p "$stage/Finances.xcodeproj/xcshareddata/xcschemes"
    /bin/cp -R "$project/Sources" "$project/Resources" "$project/Tests" "$stage/"
    /bin/cp "$project/Package.swift" "$stage/"
    /bin/cp "$project/Finances.xcodeproj/xcshareddata/xcschemes/FinancesiPhone.xcscheme" \
        "$stage/Finances.xcodeproj/xcshareddata/xcschemes/"

    /usr/bin/python3 - "$project/Finances.xcodeproj/project.pbxproj" \
        "$stage/Finances.xcodeproj/project.pbxproj" "$team" "$bundle" <<'PY'
from pathlib import Path
import plistlib
import subprocess
import sys

original, staged, team, bundle = sys.argv[1:]
project = plistlib.loads(subprocess.check_output(["/usr/bin/plutil", "-convert", "xml1", "-o", "-", original]))
objects = project["objects"]
root = objects[project["rootObject"]]
target_id, = (target for target in root["targets"] if objects[target]["name"] == "FinancesiPhone")
target_attributes = root.get("attributes", {}).get("TargetAttributes", {}).get(target_id, {})
target_attributes.get("SystemCapabilities", {}).pop("com.apple.iCloud", None)

configurations = objects[objects[target_id]["buildConfigurationList"]]["buildConfigurations"]
for configuration in configurations:
    settings = objects[configuration]["buildSettings"]
    settings.pop("CODE_SIGN_ENTITLEMENTS", None)
    settings.update(CODE_SIGN_STYLE="Automatic", DEVELOPMENT_TEAM=team, PRODUCT_BUNDLE_IDENTIFIER=bundle)

Path(staged).write_bytes(plistlib.dumps(project, sort_keys=False))
PY

    info="$stage/Resources/iOS/Info.plist"
    if /usr/bin/plutil -type FinanceCloudSyncAvailable "$info" >/dev/null 2>&1; then
        /usr/bin/plutil -replace FinanceCloudSyncAvailable -bool NO "$info"
    fi

    if ! /usr/bin/xcodebuild -project "$stage/Finances.xcodeproj" -scheme FinancesiPhone \
        -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$state/DerivedData" \
        -allowProvisioningUpdates build > "$state/build.log" 2>&1; then
        report "Xcode не собрал подписанное приложение. Подробности в $state/build.log"
        exit 1
    fi
fi

if ! expiry="$(/usr/bin/security cms -D -i "$app/embedded.mobileprovision" 2> "$state/signing.log" | \
    /usr/bin/python3 -c '
import plistlib
import sys

team, bundle, device = sys.argv[1:]
profile = plistlib.loads(sys.stdin.buffer.read())
expected = team + "." + bundle
if (profile["Entitlements"]["application-identifier"] != expected
    or team not in profile["TeamIdentifier"]
    or device.upper() not in {identifier.upper() for identifier in profile["ProvisionedDevices"]}):
    sys.exit("Профиль выпущен для другой сборки, команды или устройства.")
print(profile["ExpirationDate"].strftime("%Y-%m-%dT%H:%M:%SZ"))
' "$team" "$bundle" "$device" 2>> "$state/signing.log")" || \
    ! /usr/bin/codesign --verify --deep --strict "$app" >> "$state/signing.log" 2>&1 || \
    ! identity="$(/usr/bin/codesign -d --verbose=4 "$app" 2>&1)" || \
    ! /usr/bin/grep -Fxq "Identifier=$bundle" <<< "$identity" || \
    ! /usr/bin/grep -Fxq "TeamIdentifier=$team" <<< "$identity"; then
    : > "$built_expiry_file"
    report "Не прошла проверка подписи. Подробности в $state/signing.log"
    exit 1
fi

new_expiry="$(epoch "$expiry")"
if (( new_expiry <= $(/bin/date '+%s') )); then
    report 'Xcode вернул просроченный профиль. Сборку не устанавливаю.'
    exit 1
fi
printf '%s\n' "$expiry" > "$built_expiry_file"

if [[ "$action" == --build-only ]]; then
    report "Проверена подписанная сборка. Срок подписи по UTC $expiry."
    printf '%s\n' "$app"
    exit 0
fi

if [[ "$action" == --refresh ]] && (( new_expiry <= previous_expiry )); then
    report 'Xcode пока вернул прежний профиль. Повторю при следующем запуске.'
    exit 0
fi

if ! device_ready; then
    report 'Сборка готова. Установка ждёт доступный iPhone, разблокированный хотя бы раз после перезапуска.'
    if [[ "$action" == --refresh ]]; then exit 0; fi
    exit 75
fi

if ! /usr/bin/xcrun devicectl device install app --device "$device" --timeout 90 "$app" \
    > "$state/install.log" 2>&1; then
    if /usr/bin/grep -Fq 'com.apple.dt.CoreDeviceError error 10003' "$state/install.log"; then
        report 'Xcode ждёт разблокировки iPhone перед установкой.'
        if [[ "$action" == --refresh ]]; then exit 0; fi
        exit 75
    fi
    report "iPhone не подтвердил установку. Подробности в $state/install.log"
    exit 1
fi

replacement="$(/usr/bin/mktemp "$state/.expiry.XXXXXX")"
printf '%s\n' "$expiry" > "$replacement"
/bin/mv -f "$replacement" "$expiry_file"
report "«Финансы» обновлены на iPhone. Срок подписи по UTC $expiry."
