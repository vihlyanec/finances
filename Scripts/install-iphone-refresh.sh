#!/bin/bash

set -euo pipefail
umask 077

project="$(cd "$(dirname "$0")/.." && pwd)"
location="$HOME/Library/Application Support/Finances/iPhoneRefresh"
agents="$HOME/Library/LaunchAgents"
label="local.vihlyanec.finances.iphone-refresh"
domain="gui/$(/usr/bin/id -u)"
plist="$agents/$label.plist"

source_project="$project"
if [[ $# == 1 && "$1" == --update-agent ]]; then
    # Keep the exact release used by the phone, including its build settings.
    source_project="$location/Project"
    team="$(/usr/bin/plutil -extract ProgramArguments.3 raw -o - "$plist")"
    device="$(/usr/bin/plutil -extract ProgramArguments.4 raw -o - "$plist")"
    set -- "$team" "$device"
fi
if [[ $# != 2 || ! "$1" =~ ^[A-Z0-9]{10}$ || ! "$2" =~ ^[0-9A-Fa-f-]{24,40}$ ]]; then
    printf 'Использование: %s <Team ID> <UDID iPhone> или %s --update-agent\n' "$0" "$0" >&2
    exit 64
fi

/bin/mkdir -p "$location/State" "$location/Archive" "$agents"
staged="$(/usr/bin/mktemp -d "$location/Archive/setup.XXXXXX")"

/usr/bin/python3 - "$source_project" "$location" "$staged" "$label" "$1" "$2" "$project" <<'PY'
from pathlib import Path
import plistlib
import shutil
import sys

project, location, staged = map(Path, sys.argv[1:4])
label, team, device, scripts_project = sys.argv[4:]
snapshot = staged / 'Project'
snapshot.mkdir()
for name in ('Finances.xcodeproj', 'Sources', 'Resources', 'Tests'):
    shutil.copytree(project / name, snapshot / name,
                    ignore=shutil.ignore_patterns('xcuserdata', '.DS_Store'))
shutil.copy2(project / 'Package.swift', snapshot / 'Package.swift')
(snapshot / 'Scripts').mkdir()
shutil.copy2(Path(scripts_project) / 'Scripts/refresh-iphone.sh', snapshot / 'Scripts/refresh-iphone.sh')

state = location / 'State'
job = {
    'Label': label,
    'ProgramArguments': ['/bin/bash', str(location / 'Project/Scripts/refresh-iphone.sh'),
                         '--refresh', team, device, str(state)],
    # Calendar events missed during sleep are combined into one run on wake.
    'StartCalendarInterval': [{'Minute': minute} for minute in range(0, 60, 15)],
    'StandardErrorPath': str(state / 'agent.log'),
    'RunAtLoad': True,
    'ProcessType': 'Background',
}
with (staged / 'agent.plist').open('wb') as file:
    plistlib.dump(job, file)
PY

/usr/bin/plutil -lint "$staged/agent.plist"
/bin/bash -n "$staged/Project/Scripts/refresh-iphone.sh"
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "$domain/$label"
fi

if [[ -e "$location/Project" || -e "$plist" ]]; then
    previous="$staged/previous"
    /bin/mkdir "$previous"
    if [[ -e "$location/Project" ]]; then /bin/mv "$location/Project" "$previous/Project"; fi
    if [[ -e "$plist" ]]; then /bin/mv "$plist" "$previous/$label.plist"; fi
fi

/bin/mv "$staged/Project" "$location/Project"
/bin/mv "$staged/agent.plist" "$plist"
if ! /bin/launchctl bootstrap "$domain" "$plist"; then
    /bin/mv "$location/Project" "$staged/Project"
    /bin/mv "$plist" "$staged/agent.plist"
    if [[ -n "${previous:-}" ]]; then
        if [[ -e "$previous/Project" ]]; then /bin/mv "$previous/Project" "$location/Project"; fi
        if [[ -e "$previous/$label.plist" ]]; then
            /bin/mv "$previous/$label.plist" "$plist"
            /bin/launchctl bootstrap "$domain" "$plist"
        fi
    fi
    exit 1
fi

/bin/launchctl print "$domain/$label" >/dev/null
printf 'Обновление подписи настроено. Состояние: %s\n' "$location/State"
