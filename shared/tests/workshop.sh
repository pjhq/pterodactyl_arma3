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
workshop=Steam/steamapps/workshop
if flock -n "$workshop/.update.lock" true; then exit 98; fi
[[ $(cat "$workshop/appworkshop_107410.acf") == original ]]
echo "$*" >> invocations
[[ $1 == +@fDownloadRateImprovementToAddAnotherConnection && $2 == 1 ]]
shift 2
[[ $5 == +force_install_dir && $7 == +login && ${10} == +* ]]
if [[ ${10} == +app_update ]]; then
    [[ $6 == /home/container && ${11} == 233780 ]]
    if [[ ${SCENARIO:-} == login_only ]]; then
        echo 'Waiting for user info...OK'
        exit 0
    fi
    echo "Success! App '233780' fully installed."
    exit 0
fi
[[ $6 == /home/container/Steam ]]
if [[ ${SCENARIO:-} == partial ]]; then
    echo 'Success. Downloaded item 11'
    echo 'Success. Downloaded item 222'
    exit 0
fi
if [[ ${SCENARIO:-} == failed ]]; then
    echo 'ERROR! Download item 22 failed (Failure).' >&2
fi
if [[ ! -e retried ]]; then
    touch retried
    printf 'Downloading item 11 ...'
    mkdir -p steamcmd/logs
    cat >> steamcmd/logs/workshop_log.txt <<'LOG'
[2026-12-29 07:58:51] [AppID 107410] Starting Workshop download job (requested item 22 )
[2026-12-29 07:58:52] [AppID 107410] Download item 22 result : OK
[2026-12-29 07:58:52] [AppID 107410] Starting Workshop download job (requested item 11 )
LOG
    echo 'Current download rate: 219.685 Mbps' >> steamcmd/logs/content_log.txt
    sleep 2
    echo 'ERROR! Timeout downloading item 11' >&2
    exit 0
fi
shift 9
while [[ $1 != +quit ]]; do
    [[ $1 == +workshop_download_item && $2 == 107410 ]]
    dir="$workshop/content/107410/$3"
    if [[ ! -d $dir ]]; then
        mkdir -p "$dir/Keys" "$dir/Addons"
        echo "$3" > "$dir/Keys/Key $3.BIKEY"
        echo data > "$dir/Addons/Test.PBO"
    fi
    echo "Success. Downloaded item $3 to \"$dir\" (100 bytes)"
    shift 3
    if [[ $1 == validate ]]; then shift; fi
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
export MOD_FILE=modlist.html MODIFICATIONS='@11;vn;@custom;mods/11' SERVERMODS='33;@22' OPTIONALMODS='@44;11'
if [[ -z ${STARTUP:-} ]]; then
    export STARTUP='./{{SERVER_BINARY}} -profiles=./serverprofiles -cfg=./cfg/network.cfg -config=./cfg/server.cfg -mod={{CLIENT_MODS}} -serverMod={{SERVERMODS}} {{STARTUP_PARAMS}}'
fi
/entrypoint.sh | tee startup.log
grep -Fx '[WORKSHOP] Downloading item 22.' startup.log
grep -Fx '[WORKSHOP] Item 22 downloaded successfully.' startup.log
grep -Fx '[WORKSHOP] Downloading item 11.' startup.log
grep -Fx '[WORKSHOP] Steam download rate: 219.685 Mbps' startup.log
[[ $(wc -l < invocations) == 3 ]]
[[ $(grep -Fc '+workshop_download_item 107410 11 +workshop_download_item 107410 22 +workshop_download_item 107410 33 +workshop_download_item 107410 44 +quit' invocations) == 2 ]]
grep -Fx -- '-mod=mods/11;vn;@custom;mods/22;' server.args
grep -Fx -- '-mod=mods/11;vn;@custom;mods/22;' client.args
grep -Fx -- '-serverMod=mods/33;mods/22;' server.args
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
grep -Fxq '[WARNING] Invalid launcher preset: invalid.html. Using manual mods.' invalid.log
grep -Fxq -- '-mod=mods/22;' server.args

# Each update type can run alone, including its own validation flag.
UPDATE_MODS=1 MODIFICATIONS=55 VALIDATE_MODS=1 /entrypoint.sh
[[ $(wc -l < invocations) == 4 && -f mods/55/addons/test.pbo ]]
tail -n 1 invocations | grep -Fq '+workshop_download_item 107410 55 validate +quit'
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
        grep -Fxq '[ERROR] SteamCMD did not confirm Workshop items: 22' failure.log
    fi
    [[ ! -e server.args && ! -e client.args && ! -e 'keys/ws_107410_key 11.bikey' ]]
    flock -n "$workshop/.update.lock" true
done
count=$(wc -l < invocations)
/entrypoint.sh
[[ -f server.args && $(wc -l < invocations) == "$count" ]]
if MODIFICATIONS=99 /entrypoint.sh; then exit 1; fi
flock -n "$workshop/.update.lock" true
[[ -f 'keys/ws_107410_key 22.bikey' ]]
rm cfg/server.cfg server.args
if /entrypoint.sh; then exit 1; fi
[[ ! -e server.args ]]
touch cfg/server.cfg
unlink mods
mkdir mods
if /entrypoint.sh; then exit 1; fi
[[ -d mods && ! -L mods ]]
echo 'Workshop integration checks passed.'
