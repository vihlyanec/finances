#!/bin/bash

set -euo pipefail
umask 077

project="$(cd "$(dirname "$0")/.." && pwd -P)"
bundle="local.vihlyanec.finances.dev"
action="${1:---help}"
location="$HOME/Library/Application Support/Finances/iPhoneRefresh"
job="$HOME/Library/LaunchAgents/local.vihlyanec.finances.iphone-refresh.plist"

if [[ "$action" == --help ]]; then
    cat <<'HELP'
Для настроенного задания на Mac:

  --status        Показать срок подписи и результат последней попытки.
  --retry         Повторить продление сейчас из сохранённой версии приложения.

Для проекта: refresh-iphone.sh КОМАНДА TEAM_ID DEVICE_UDID [ПАПКА_СОСТОЯНИЯ]

  --install-now   Собрать и обновить «Финансы» на iPhone.
  --build-only    Собрать подписанное приложение для установки позже.
  --install-built Установить последнюю проверенную сборку без пересборки.
  --refresh       Попробовать обновить подпись, когда до её окончания осталось 48 часов.
HELP
    exit 0
fi

if [[ "$action" == --retry && $# == 1 ]]; then
    team="$(/usr/bin/plutil -extract ProgramArguments.3 raw -o - "$job")"
    device="$(/usr/bin/plutil -extract ProgramArguments.4 raw -o - "$job")"
    export FINANCES_RETRY_NOW=1
    exec /bin/bash "$location/Project/Scripts/refresh-iphone.sh" --refresh "$team" "$device" "$location/State"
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
if [[ "$action" == --status && $# == 1 ]]; then
    state="$location/State"
elif [[ ! "$team" =~ ^[A-Z0-9]{10}$ || ! "$device" =~ ^[A-Fa-f0-9-]{24,40}$ || "$state" != /* ]]; then
    printf 'Нужны Team ID из Xcode, UDID iPhone и абсолютный путь к папке состояния.\n' >&2
    exit 64
fi

expiry_file="$state/installed-expiry.txt"
status_file="$state/last-status.txt"
built_expiry_file="$state/built-expiry.txt"
attempt_file="$state/last-build-attempt.txt"
epoch() {
    /bin/date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" '+%s'
}

if [[ "$action" == --status ]]; then
    if [[ -r "$expiry_file" ]] && expiry="$(epoch "$(<"$expiry_file")")"; then
        description='Подпись действует до'
        if (( expiry <= $(/bin/date +%s) )); then description='Срок подписи истёк'; fi
        printf '%s %s\n' "$description" "$(/bin/date -r "$expiry" '+%d.%m.%Y %H:%M %Z')"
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
    local message="$1" reason="${2:-}" last=0 notice title
    printf '%s %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S %z')" "$message" > "$status_file"
    if [[ "$action" != --refresh || "${FINANCES_RETRY_NOW:-}" == 1 ]]; then
        printf '%s\n' "$message" >&2
        return 0
    fi
    [[ -n "$reason" ]] || return 0
    # Give the phone time to reconnect on its own before asking for help.
    if [[ "$reason" == device ]] && (( previous_expiry - now > 86400 )); then return 0; fi
    notice="$state/notified-$reason.txt"
    if [[ -s "$notice" ]]; then last="$(<"$notice")"; fi
    if [[ "$last" =~ ^[0-9]+$ ]] && (( now >= last && now - last < 86400 )); then return 0; fi
    title='Финансы на iPhone'
    if (( previous_expiry > now )); then
        title+=" · до $(/bin/date -r "$previous_expiry" '+%d.%m %H:%M')"
    elif (( previous_expiry > 0 )); then
        title+=' · подпись истекла'
    fi
    if /usr/bin/osascript - "$title" "$message" <<'APPLESCRIPT'
on run argv
    display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
    then
        printf '%s\n' "$now" > "$notice"
    fi
    return 0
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
        previous_expiry=0
        report 'Не читается дата последней установки. Проверь файл installed-expiry.txt.' state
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

if [[ "$reuse_build" == false ]]; then
    if [[ "$action" == --refresh && "${FINANCES_RETRY_NOW:-}" != 1 && -s "$attempt_file" &&
          ! "$project/Scripts/refresh-iphone.sh" -nt "$attempt_file" ]]; then
        last_attempt="$(<"$attempt_file")"
        if [[ "$last_attempt" =~ ^[0-9]+$ ]] && (( now >= last_attempt && now - last_attempt < 3600 )); then
            # Leave the actionable error visible between build attempts.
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
    /bin/cp -cR "$project/Sources" "$project/Resources" "$project/Tests" "$stage/"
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
fi

build_app() {
    if ! /usr/bin/xcodebuild -project "$stage/Finances.xcodeproj" -scheme FinancesiPhone \
        -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$state/DerivedData" \
        -allowProvisioningUpdates build > "$state/build.log" 2>&1; then
        if /usr/bin/grep -Eiq 'No Accounts:|No account for team|session has expired|authentication credentials|log in again' "$state/build.log"; then
            report 'В Xcode открой Settings → Apple Accounts и войди в прежнюю учётную запись Apple.' account
        else
            report 'Xcode не смог собрать приложение. Проверь ошибку в журнале build.log.' build
        fi
        exit 1
    fi
}

verify_app() {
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
        report 'Подпись не прошла проверку. Подробности в журнале signing.log.' signing
        exit 1
    fi
    new_expiry="$(epoch "$expiry")"
}

if [[ "$reuse_build" == false ]]; then build_app; fi
verify_app

# Xcode can reuse an eligible profile instead of requesting an extension.
# Retry once without the exact profile just verified. Never overwrite a new
# profile that Xcode puts in its place, even if the second build fails.
if [[ "$action" == --refresh && "$reuse_build" == false ]] && (( new_expiry <= previous_expiry )); then
    for cached in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/"*.mobileprovision \
                  "$HOME/Library/MobileDevice/Provisioning Profiles/"*.mobileprovision; do
        [[ -f "$cached" && ! -L "$cached" ]] || continue
        /usr/bin/cmp -s "$cached" "$app/embedded.mobileprovision" || continue
        saved="$stage/original.mobileprovision"
        restore_profile() {
            if [[ -f "$saved" ]]; then /bin/mv -n "$saved" "$cached"; fi
        }
        trap 'restore_profile; /bin/mv "$stage" "$archive/"' EXIT
        /bin/mv "$cached" "$saved"
        build_app
        restore_profile
        trap '/bin/mv "$stage" "$archive/"' EXIT
        verify_app
        break
    done
fi

if (( new_expiry <= $(/bin/date '+%s') )); then
    report 'Xcode вернул просроченный профиль. Проверь учётную запись в Xcode.' signing
    exit 1
fi
printf '%s\n' "$expiry" > "$built_expiry_file"

if [[ "$action" == --build-only ]]; then
    report "Проверена подписанная сборка. Срок подписи по UTC $expiry."
    printf '%s\n' "$app"
    exit 0
fi

if [[ "$action" == --refresh ]] && (( new_expiry <= previous_expiry )); then
    report 'Xcode вернул прежний профиль. Проверь учётную запись в Xcode → Settings → Apple Accounts.' profile
    exit 0
fi

if ! device_ready; then
    report 'Сборка готова. Подключи iPhone к Mac и разблокируй его для установки.' device
    if [[ "$action" == --refresh ]]; then exit 0; fi
    exit 75
fi

if ! /usr/bin/xcrun devicectl device install app --device "$device" --timeout 90 "$app" \
    > "$state/install.log" 2>&1; then
    if /usr/bin/grep -Fq 'com.apple.dt.CoreDeviceError error 10003' "$state/install.log"; then
        report 'Разблокируй iPhone, чтобы Xcode установил обновление.' device
        if [[ "$action" == --refresh ]]; then exit 0; fi
        exit 75
    fi
    report 'iPhone не подтвердил установку. Подключи его кабелем и проверь журнал install.log.' install
    exit 1
fi

replacement="$(/usr/bin/mktemp "$state/.expiry.XXXXXX")"
printf '%s\n' "$expiry" > "$replacement"
/bin/mv -f "$replacement" "$expiry_file"
report "«Финансы» обновлены на iPhone. Срок подписи по UTC $expiry."
