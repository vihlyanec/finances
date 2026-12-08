#!/bin/bash

set -euo pipefail
umask 077

if [[ $# != 2 || ! "$1" =~ ^[A-Z0-9]{10}$ || ! "$2" =~ ^[0-9A-Fa-f-]{20,40}$ ]]; then
    printf 'Использование: %s <Team ID> <UDID iPhone>\n' "$0" >&2
    exit 64
fi

project="$(cd "$(dirname "$0")/.." && pwd)"
location="$HOME/Library/Application Support/Finances/iPhoneRefresh"
agents="$HOME/Library/LaunchAgents"
label="local.vihlyanec.finances.iphone-refresh"
domain="gui/$(/usr/bin/id -u)"
plist="$agents/$label.plist"

/bin/mkdir -p "$location/State" "$agents"
staged="$(/usr/bin/mktemp -d "$location/setup.XXXXXX")"

/usr/bin/python3 - "$project" "$location" "$staged" "$label" "$1" "$2" <<'PY'
from pathlib import Path
import plistlib
import shutil
import sys

project, location, staged = map(Path, sys.argv[1:4])
label, team, device = sys.argv[4:]
snapshot = staged / 'Project'
snapshot.mkdir()
for name in ('Finances.xcodeproj', 'Sources', 'Resources', 'Tests'):
    shutil.copytree(project / name, snapshot / name,
                    ignore=shutil.ignore_patterns('xcuserdata', '.DS_Store'))
shutil.copy2(project / 'Package.swift', snapshot / 'Package.swift')
(snapshot / 'Scripts').mkdir()
shutil.copy2(project / 'Scripts/refresh-iphone.sh', snapshot / 'Scripts/refresh-iphone.sh')

state = location / 'State'
job = {
    'Label': label,
    'ProgramArguments': ['/bin/bash', str(location / 'Project/Scripts/refresh-iphone.sh'),
                         '--refresh', team, device, str(state)],
    'StartInterval': 900,
    'RunAtLoad': True,
    'ProcessType': 'Background',
}
with (staged / 'agent.plist').open('wb') as file:
    plistlib.dump(job, file)
PY

/usr/bin/plutil -lint "$staged/agent.plist"
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "$domain/$label"
fi

if [[ -e "$location/Project" || -e "$plist" ]]; then
    /bin/mkdir -p "$location/Archive"
    previous="$(/usr/bin/mktemp -d "$location/Archive/setup.XXXXXX")"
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
