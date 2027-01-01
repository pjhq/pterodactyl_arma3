#!/bin/bash
# Run only in a disposable image with an empty tmpfs Workshop (see ../README.md).
set -euo pipefail
cd /home/container

# The fake game below runs as Bash, so check both sets of runtime libraries
# separately. SteamCMD itself needs the 32-bit loader even on 64-bit servers.
[[ $(dpkg --print-architecture) == amd64 && -x /lib/ld-linux.so.2 ]]
for arch in x86_64 i386; do
    for lib in libnss_wrapper.so libSDL2-2.0.so.0 libtbb.so.12 libtbbmalloc.so.2 libstdc++.so.6; do
        if [[ ! -r /usr/lib/$arch-linux-gnu/$lib ]]; then
            echo "Missing $arch library: $lib" >&2
            exit 1
        fi
    done
done

workshop=Steam/steamapps/workshop
[[ $(findmnt -n -o FSTYPE --mountpoint "$workshop") == tmpfs && ! -e steamcmd ]]
mkdir steamcmd keys cfg
cat > steamcmd/curl <<'EOF'
#!/bin/bash
if [[ ${!#} == https://api.steampowered.com/* ]]; then
    if [[ ${STATE_TEST:-} == 1 ]]; then
        echo '{"response":{"publishedfiledetails":[{"publishedfileid":"22","result":1,"time_updated":123},{"publishedfileid":"33","result":1,"time_updated":234}]}}'
        exit 0
    fi
    [[ $* == *'itemcount=4&publishedfileids[0]=11&publishedfileids[1]=22'* ]] || exit 22
    echo '{"response":{"publishedfiledetails":[{"publishedfileid":"22","result":1,"title":"Example\nMod"},{"publishedfileid":"11","result":9}]}}'
else
    exec /usr/bin/curl "$@"
fi
EOF
chmod +x steamcmd/curl
export PATH="$PWD/steamcmd:$PATH"
# Every SteamCMD launch should inherit the container's allowed CPUs.
grep '^Cpus_allowed_list:' /proc/self/status > expected-affinity
mkfifo client.ready
touch cfg/server.cfg keys/a3.bikey keys/manual.bikey
echo 'MaxMsgSend = 128;' > /tmp/network.cfg
export CFG_NETWORK_URL=file:///tmp/network.cfg
echo original > "$workshop/appworkshop_107410.acf"
cat > modlist.html <<'EOF'
Created by Arma 3 Launcher
<a href="https://steamcommunity.com/sharedfiles/filedetails/?id=22&appid=107410">Mod</a>
<a href="https://steamcommunity.com/sharedfiles/filedetails/?id=11">Duplicate</a>
EOF
cat > steamcmd/steamcmd.sh <<'EOF'
#!/bin/bash
set -eu
cd /home/container
grep '^Cpus_allowed_list:' /proc/self/status | cmp - expected-affinity
workshop=Steam/steamapps/workshop
if flock -n "$workshop/.update.lock" true; then exit 98; fi
[[ $(cat "$workshop/appworkshop_107410.acf") == original ]]
echo "$*" >> invocations
[[ $5 == +force_install_dir && $7 == +login ]]
if [[ ${10:-} == +app_update ]]; then
    [[ $2 == 1 ]]
    [[ $6 == /home/container && ${11} == 233780 ]]
    if [[ ${SCENARIO:-} == login_only ]]; then
        echo 'Waiting for user info...OK'
        exit 0
    fi
    echo "Success! App '233780' fully installed."
    exit 0
fi
[[ $6 == /home/container/Steam && $2 == 0 && $# == 9 ]]
mkdir -p steamcmd/logs
log=steamcmd/logs/workshop_log.txt
echo 'Waiting for user info...OK'
while printf '\nSteam>\033[0m' && read -r cmd app id flag; do
    echo "$cmd $app $id $flag" >> commands
    [[ $cmd != quit ]] || exit 0
    [[ $app == 107410 ]]
    if [[ ${SCENARIO:-} == stale ]]; then
        if [[ $cmd == workshop_status ]]; then
            echo '- Item 22 : installed (100 bytes),'
        else
            echo '[AppID 107410] Download item 222 result : OK' >> "$log"
            echo '[AppID 108600] Download item 22 result : OK' >> "$log"
            echo 'ERROR! Timeout downloading item 22'
        fi
        continue
    fi
    if [[ ${SCENARIO:-} == cancel ]]; then
        kill -TERM "$PPID"
        continue
    fi
    if [[ $cmd == workshop_status ]]; then
        [[ ${pending:-} == 11 ]]
        if [[ ! -f progress ]]; then
            echo '- Item 11 : downloading, updated required( 16558313520/16832048672 bytes ),'
            touch progress
            printf '[AppID 107410] Download item 11 result : ' >> "$log"
            sleep 1
            echo OK >> "$log"
        else
            echo '- Item 11 : installed (100 bytes),'
            pending=''
        fi
        continue
    fi
    [[ $cmd == workshop_download_item && -z ${pending:-} ]]
    if [[ $id == 22 ]]; then
        case ${SCENARIO:-} in
            partial) echo 'Success. Downloaded item 222'; continue ;;
            failed) echo 'ERROR! Download item 22 failed (Failure).'; continue ;;
            denied) echo 'ERROR! No subscription'; continue ;;
        esac
        if [[ ! -e retried ]]; then
            touch retried
            echo 'ERROR! Download item 22 failed (Failure).'
            continue
        fi
    fi
    dir="$workshop/content/107410/$id"
    if [[ ! -d $dir ]]; then
        mkdir -p "$dir/Keys" "$dir/Addons"
        echo "$id" > "$dir/Keys/Key $id.BIKEY"
        echo data > "$dir/Addons/Test.PBO"
    fi
    if [[ $id == 11 && ! -e progress ]]; then
        pending=11
        echo 'Current download rate: 219.685 Mbps' >> steamcmd/logs/content_log.txt
        echo 'ERROR! Timeout downloading item 11'
    else
        echo "Success. Downloaded item $id to \"$dir\" (100 bytes)"
    fi
done
EOF
cat > arma3server_x64 <<'EOF'
#!/bin/bash
set -eu
flock -sn Steam/steamapps/workshop/.update.lock true
if [[ $1 == -client ]]; then
    printf '%s\n' "$@" > client.args
    echo ready > client.ready
else
    if [[ $HC_NUM == 1 ]]; then
        read -r -t 5 ready <> client.ready
    fi
    printf '%s\n' "$@" > server.args
fi
EOF
chmod +x steamcmd/steamcmd.sh arma3server_x64
export SERVER_BINARY=arma3server_x64 SERVER_PORT=2302 UPDATE_SERVER=1 VALIDATE_SERVER=0
export STEAMCMD_APPID=233780 STEAMCMD_ATTEMPTS=2 STEAM_USER=test STEAM_PASS=test
export UPDATE_MODS=1 MODS_LOWERCASE=0 STARTUP_PARAMS=-noLogs HC_NUM=1
mkdir -p server_mods/@pjhq_admin
export MOD_FILE=modlist.html MODIFICATIONS='@11;vn;@custom;mods/11' SERVERMODS='33;@22;server_mods/@pjhq_admin;./server_mods/@pjhq_admin' OPTIONALMODS='@44;11'
if [[ -z ${STARTUP:-} ]]; then
    export STARTUP='./{{SERVER_BINARY}} -profiles=./serverprofiles -cfg=./cfg/network.cfg -config=./cfg/server.cfg -mod={{CLIENT_MODS}} -serverMod={{SERVERMODS}} {{STARTUP_PARAMS}}'
fi
/entrypoint.sh | tee startup.log
grep -F 'FULL PASS — 4/4 items: missing workshop_state.json' startup.log
grep -F 'FULL PASS complete' startup.log
grep -Fx '[WORKSHOP] [LOCK] Lock acquired.' startup.log
grep -Fx '[WORKSHOP] [SERVER] Checking server app 233780...' startup.log
grep -Fx '[WORKSHOP] [CHECK] Checking 4 items in one SteamCMD session.' startup.log
grep -Fx '[WORKSHOP] [DOWNLOAD] Downloading item 22 (Example Mod).' startup.log
grep -Fx '[WORKSHOP] [DOWNLOAD] Item 22 (Example Mod) downloaded successfully. (2/4)' startup.log
grep -Fx '[WORKSHOP] [DOWNLOAD] Item 44 downloaded successfully. (4/4)' startup.log
grep -Fx '[WORKSHOP] [DOWNLOAD] Downloading item 11.' startup.log
grep -Fx '[WORKSHOP] [DOWNLOAD] Steam download rate: 219.685 Mbps' startup.log
grep -F '16.56/16.83 GB (98.4%)' startup.log
[[ $(wc -l < invocations) == 3 ]]
[[ $(awk '/^workshop_download_item/ {print $3}' commands | paste -sd, -) == 11,22,22,33,44 ]]
[[ $(grep -c '^quit' commands) == 2 ]]
grep -Fx -- '-mod=mods/11;vn;@custom;mods/22;' server.args
grep -Fx -- '-mod=mods/11;vn;@custom;mods/22;' client.args
grep -Fx -- '-serverMod=mods/33;mods/22;server_mods/@pjhq_admin;' server.args
grep -Fx -- '-profiles=./serverprofiles' server.args
grep -Fx -- '-profiles=./serverprofiles' client.args
grep -Fx -- '-cfg=./cfg/network.cfg' server.args
grep -Fx -- '-config=./cfg/server.cfg' server.args
cmp /tmp/network.cfg cfg/network.cfg
[[ ! -e network.cfg && ! -e server.cfg && ! -e serverprofile ]]
[[ $(readlink mods) == "$workshop/content/107410" ]]
link=$(stat -c %i mods)
for id in 11 22 33 44; do
    [[ -f mods/$id/addons/test.pbo && ! -e @$id ]]
    cmp "mods/$id/keys/key $id.bikey" "keys/ws_107410_key $id.bikey"
done

# Change selection with updates off. Optional contents survive, but keys
# for unselected items disappear. Cached items supply missing local keys.
rm 'keys/ws_107410_key 22.bikey'
export HC_NUM=0 MOD_FILE='' MODIFICATIONS=22 SERVERMODS='' OPTIONALMODS='' UPDATE_SERVER=0 UPDATE_MODS=0
mkdir -p serverprofiles/home/{Player,HC1}
CLEAR_CACHE=1 STARTUP_PARAMS='' /entrypoint.sh
[[ -d serverprofiles/home/Player && ! -e serverprofiles/home/HC1 ]]
compgen -G 'serverprofiles/rpt/arma3server_*.rpt' >/dev/null
[[ $(wc -l < invocations) == 3 && $(stat -c %i mods) == "$link" ]]
[[ -f 'keys/ws_107410_key 22.bikey' && -f keys/manual.bikey && -f keys/a3.bikey ]]
[[ ! -e 'keys/ws_107410_key 44.bikey' && -f mods/44/addons/test.pbo ]]

# Missing presets are optional. Only an existing invalid preset should warn.
MOD_FILE=missing.html /entrypoint.sh > missing.log 2>&1
if grep -Fq 'launcher preset' missing.log; then exit 1; fi
grep -Fxq -- '-mod=mods/22;' server.args
echo 'Not a launcher preset' > invalid.html
MOD_FILE=invalid.html /entrypoint.sh > invalid.log 2>&1
    grep -Fxq '[WORKSHOP] [WARNING] Invalid launcher preset: invalid.html. Using manual mods.' invalid.log
grep -Fxq -- '-mod=mods/22;' server.args

# Each update type can run alone, including its own validation flag.
UPDATE_MODS=1 MODIFICATIONS=55 VALIDATE_MODS=1 /entrypoint.sh
[[ $(wc -l < invocations) == 4 && -f mods/55/addons/test.pbo ]]
grep -Fxq 'workshop_download_item 107410 55 validate' commands
UPDATE_SERVER=1 VALIDATE_SERVER=1 /entrypoint.sh
[[ $(wc -l < invocations) == 5 ]]
tail -n 1 invocations | grep -Fq '+app_update 233780 validate +quit'
[[ $(cat "$workshop/appworkshop_107410.acf") == original ]]

# A zero exit status, cached files and a different ID sharing the same
# prefix must not conceal an unconfirmed or failed download.
for scenario in partial failed login_only; do
    rm -f server.args client.args
    if SCENARIO=$scenario STEAMCMD_ATTEMPTS=1 UPDATE_SERVER=1 UPDATE_MODS=1 HC_NUM=1 MODIFICATIONS='11;22' \
        /entrypoint.sh > failure.log 2>&1; then
        echo "Unexpected startup: $scenario" >&2
        exit 1
    fi
    grep -Fq 'Server startup cancelled' failure.log
    if [[ $scenario == partial ]]; then
        grep -Fxq '[WORKSHOP] [ERROR] SteamCMD did not confirm Workshop item 22' failure.log
    fi
    [[ ! -e server.args && ! -e client.args && ! -e 'keys/ws_107410_key 11.bikey' ]]
    flock -n "$workshop/.update.lock" true
done
# An existing successful log and cached files must not complete a new timeout.
echo '[AppID 107410] Download item 22 result : OK' >> steamcmd/logs/workshop_log.txt
sed 's/^stall=300$/stall=2/' /workshop-session.sh > short-session.sh
if SCENARIO=stale STEAMCMD_ATTEMPTS=1 flock "$workshop/.update.lock" \
    timeout 10 bash short-session.sh 22 > stale.log 2>&1; then exit 1; fi
grep -Fq 'Item 22 stalled' stale.log
for scenario in denied cancel; do
    before=$(wc -l < invocations)
    if SCENARIO=$scenario UPDATE_MODS=1 /entrypoint.sh > failure.log 2>&1; then exit 1; fi
    [[ $(wc -l < invocations) == $((before+1)) && ! -e server.args ]]
    tail -1 commands | grep -q '^quit'
    flock -n "$workshop/.update.lock" true
done
count=$(wc -l < invocations)
/entrypoint.sh
[[ -f server.args && $(wc -l < invocations) == "$count" ]]
if MODIFICATIONS=99 /entrypoint.sh; then exit 1; fi
flock -n "$workshop/.update.lock" true
[[ -f 'keys/ws_107410_key 22.bikey' ]]
(
    export STATE_TEST=1 UPDATE_MODS=1 MODIFICATIONS='22;33'
    state=workshop_state.json
    edit_state() {
        jq "$1" "$state" > edited.json
        mv edited.json "$state"
    }
    echo invalid > "$state"
    /entrypoint.sh > state.log
    grep -F 'FULL PASS — 2/2 items: invalid' state.log
    jq -e '.items["22"].time_updated == 123 and .last_update == .last_full_update' "$state"
    : > commands
    /entrypoint.sh > state.log
    grep -F 'skipping Workshop SteamCMD' state.log
    [[ ! -s commands ]]
    edit_state '.items["22"].time_updated = 122'
    cp "$state" saved.json
    if SCENARIO=failed STEAMCMD_ATTEMPTS=1 /entrypoint.sh > state.log 2>&1; then exit 1; fi
    cmp saved.json "$state"
    : > commands
    /entrypoint.sh > state.log
    grep -F 'Incremental update — 1/2' state.log
    [[ $(awk '/^workshop_download_item/ {print $3}' commands) == 22 ]]
    rm -r mods/33
    : > commands
    /entrypoint.sh > state.log
    [[ $(awk '/^workshop_download_item/ {print $3}' commands) == 33 ]]
    edit_state '.last_full_update -= 864000'
    /entrypoint.sh > state.log
    grep -F 'FULL PASS — 2/2 items: at least 10 days' state.log
    edit_state '.last_start -= 432000 | .last_update = .last_start | .last_full_update = .last_start'
    cp "$state" old.json
    /entrypoint.sh > state.log
    grep -F 'FULL PASS — 2/2 items: at least 5 days' state.log
    mv old.json "$state"
    UPDATE_MODS=0 /entrypoint.sh > state.log
    jq -e '.full_pending' "$state"
    /entrypoint.sh > state.log
    grep -F 'FULL PASS — 2/2 items: full pass pending' state.log
    STATE_TEST=0 /entrypoint.sh > state.log
    grep -F 'FULL PASS — 2/2 items: Steam metadata unavailable' state.log
)
rm cfg/server.cfg server.args
if /entrypoint.sh; then exit 1; fi
[[ ! -e server.args ]]
touch cfg/server.cfg
unlink mods
mkdir mods
if /entrypoint.sh; then exit 1; fi
[[ -d mods && ! -L mods ]]
echo 'Workshop integration checks passed.'
