#!/bin/bash
set -euo pipefail
source "${BASH_SOURCE[0]%/*}/../docker/steam-versions.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
GAME_ID=107410
STEAMCMD_APPID=233780
WORKSHOP_DIR=$work
CONTENT_DIR=$work/content
mkdir -p content/{11,22,44} steamapps
printf '11\t123\tExample Mod\n' > metadata

workshop() {
    {
        printf '"AppWorkshop"\n{\n"appid" "107410"\n"WorkshopItemsInstalled"\n{\n'
        printf '"11"\n{\n"manifest" "%s"\n}\n' "$1"
        printf '"22"\n{\n"manifest" "42"\n}\n'
        if [[ $2 == after ]]; then
            printf '"33"\n{\n"manifest" "3"\n}\n"44"\n{\n"manifest" "4"\n}\n'
        fi
        printf '}\n"WorkshopItemDetails"\n{\n"11"\n{\n"manifest" "777"\n}\n}\n}\n'
    } > appworkshop_107410.acf
}

# Stand in for the whole SteamCMD session, including retries and shutdown.
bash() {
    [[ $1 == /workshop-session.sh && $WORKSHOP_METADATA == "$work/metadata" ]] || return 1
    workshop 18446744073709551614 after
    [[ ${fail:-0} == 0 ]]
}
workshop 18446744073709551613 before
track_workshop_update 11 22 33 44 > actual
[[ $(<actual) == '[WORKSHOP] [UPDATE] Updated item 11 (Example Mod).
[WORKSHOP] [UPDATE] Unchanged item 22.
[WORKSHOP] [UPDATE] Installed item 33.
[WORKSHOP] [UPDATE] Unknown item 44.' ]]
: > metadata
workshop 1 before
track_workshop_update 11 > actual
[[ $(<actual) == '[WORKSHOP] [UPDATE] Updated item 11.' ]]
printf '"extra"\n' >> appworkshop_107410.acf
track_workshop_update 11 > actual
[[ $(<actual) == '[WORKSHOP] [UPDATE] Unknown item 11.' ]]
if fail=1 track_workshop_update 11 > actual; then exit 1; fi
[[ ! -s actual ]]

run_steamcmd() {
    printf '"AppState"\r\n{\r\n\t"appid"\t"233780"\r\n\t"buildid"\t"%s"\r\n"UserConfig"\r\n{\r\n"buildid" "999"\r\n}\r\n}\r\n' "$build" > steamapps/appmanifest_233780.acf
}
build=123
track_server_update > actual
[[ $(<actual) == '[WORKSHOP] [SERVER] Unknown server app 233780.' ]]
track_server_update validate > actual
[[ $(<actual) == '[WORKSHOP] [SERVER] Unchanged server app 233780.' ]]
build=124
track_server_update > actual
[[ $(<actual) == '[WORKSHOP] [SERVER] Updated server app 233780.' ]]
echo 'Steam version tests passed.'
