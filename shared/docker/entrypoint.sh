#!/bin/bash

## File: Pterodactyl Arma 3 Image - entrypoint.sh
## Author: nobodyshome
## Original author: David Wolfe (Red-Thirten)
## Contributors: Aussie Server Hosts (https://aussieserverhosts.com/), Stephen White (SilK)
## License: MIT License

cd /home/container || exit 1
source /workshop.sh || exit 1

# A successful login or a pre-existing cache directory cannot confirm an update.
confirm_downloads() {
    local log=$1 operation=$2 id line
    if [[ $operation == +app_update ]]; then
        if ! grep -Eiq "Success[.!] App '$STEAMCMD_APPID' (fully installed|already up to date)" "$log"; then
            echo "[ERROR] SteamCMD did not confirm server app $STEAMCMD_APPID." >&2
            return 1
        fi
        return 0
    fi

    local -A confirmed=()
    local -a missing=()
    while IFS= read -r line; do
        confirmed[${line##* }]=1
    done < <(grep -Eio 'Success[.!] Downloaded item [0-9]+' "$log")
    for id in "${workshop_ids[@]}"; do
        if [[ ! ${confirmed[$id]+present} ]]; then
            missing+=("$id")
        fi
    done
    if ((${#missing[@]})); then
        echo "[ERROR] SteamCMD did not confirm Workshop items: ${missing[*]}" >&2
        return 1
    fi
}

# One login per operation. Start each retry with a fresh log: a timeout
# from an earlier attempt must not make a successful retry look like a failure.
run_steamcmd() {
    local install_dir=$1 attempt log=./steamcmd/steamcmd.log
    local -a status
    local file monitor=''
    local -A offsets=()
    # Relative indices respect Wings CPU pinning, including sparse CPU sets.
    local steam_cpus=+0
    if grep -Eq '^Cpus_allowed_list:.*[,-]' /proc/self/status; then
        steam_cpus=+0-1
    fi
    shift
    for ((attempt=1; attempt<=STEAMCMD_ATTEMPTS; attempt++)); do
        if ((attempt > 1)); then
            echo "[UPDATE] Retrying SteamCMD ($attempt/$STEAMCMD_ATTEMPTS)..."
            sleep 3
        fi
        if [[ $1 == +workshop_download_item ]]; then
            for file in {Steam,steamcmd}/logs/{workshop,content}_log.txt; do
                offsets[$file]=$(stat -Lc %s "$file" 2>/dev/null || echo 0)
            done
            workshop_progress 200>&- &
            monitor=$!
        fi
        numactl --physcpubind="$steam_cpus" ./steamcmd/steamcmd.sh \
            +@fDownloadRateImprovementToAddAnotherConnection 1 \
            +@ShutdownOnFailedCommand 1 +@NoPromptForPassword 1 \
            +force_install_dir "$install_dir" +login "$STEAM_USER" "$STEAM_PASS" \
            "$@" +quit </dev/null 2>&1 | tee "$log"
        status=("${PIPESTATUS[@]}")
        if [[ -n $monitor ]]; then
            kill "$monitor" 2>/dev/null || :
            wait "$monitor" 2>/dev/null || :
        fi
        ((status[1] == 0)) || return 1
        if grep -Eiq 'invalid password|password check for AppId|two.factor|steam guard code|no subscription|failed to log ?in|login failed|0x(202|212|606)\b' "$log"; then
            echo "[ERROR] SteamCMD reported an account, subscription or disk error. Check $log." >&2
            return 1
        fi
        # SteamCMD sometimes reports item failures while returning zero.
        if ((status[0] == 0)) &&
            ! grep -Eiq 'ERROR!|failed to download item|timeout downloading item|FAILED \(|failure downloading item' "$log" &&
            confirm_downloads "$log" "$1"; then
            return 0
        fi
    done
    echo "[ERROR] SteamCMD update failed. Server startup cancelled. Check $log." >&2
    return 1
}

update_server() {
    local -a flags=()
    if [[ -n $STEAMCMD_EXTRA_FLAGS ]]; then
        read -ra flags <<< "$STEAMCMD_EXTRA_FLAGS"
    elif [[ $CDLC == 1 ]]; then
        flags=(-beta creatordlc)
    fi
    if [[ $VALIDATE_SERVER == 1 ]]; then
        flags+=(validate)
    fi
    echo "[UPDATE] Checking server app $STEAMCMD_APPID..."
    run_steamcmd /home/container +app_update "$STEAMCMD_APPID" "${flags[@]}"
}

if [[ -z $VALIDATE_SERVER || -z $STARTUP || -z $UPDATE_SERVER || -z $UPDATE_MODS ]]; then
    echo "[ERROR] Missing startup settings. Check the installed Arma 3 egg." >&2
    exit 1
fi

collect_mods || exit 1
check_workshop || exit 1
prepare_workshop || exit 1

# This relative link lives on the persistent server volume.
if [[ ! -L mods ]]; then
    ln -sT "Steam/steamapps/workshop/content/$GAME_ID" mods || exit 1
fi
if [[ ! mods -ef $CONTENT_DIR ]]; then
    echo "[ERROR] The mods symlink does not resolve to $CONTENT_DIR." >&2
    exit 1
fi

if [[ ! -x ./$SERVER_BINARY ]]; then
    echo "[ERROR] Missing or non-executable Arma 3 server binary: $SERVER_BINARY" >&2
    exit 1
fi

LOG_FILE="./serverprofiles/rpt/arma3server_$(date '+%m_%d_%Y_%H%M%S').rpt"
mkdir -p ./serverprofiles/rpt || exit 1

if [[ $CLEAR_CACHE == 1 ]]; then
    echo "[STARTUP] Clearing headless client profiles..."
    for profileDir in ./serverprofiles/home/*; do
        [[ $profileDir == ./serverprofiles/home/Player ]] && continue
        rm -rf -- "$profileDir"
    done
fi

if [[ ! -f ./cfg/server.cfg ]]; then
    echo "[ERROR] Missing cfg/server.cfg. Check the server installation." >&2
    exit 1
fi
if [[ ! -f ./cfg/network.cfg ]]; then
    echo "[STARTUP] Downloading missing cfg/network.cfg..."
    curl -fsSL --remove-on-error "$CFG_NETWORK_URL" -o ./cfg/network.cfg || exit 1
fi

# NSS wrapper allows Wings to supply a different runtime UID/GID.
INTERNAL_IP=$(ip route get 1 2>/dev/null | awk '{print $(NF-2);exit}')
USER_ID=$(id -u)
GROUP_ID=$(id -g)
export INTERNAL_IP USER_ID GROUP_ID
NSS_WRAPPER_PASSWD=$(mktemp) || exit 1
export NSS_WRAPPER_PASSWD NSS_WRAPPER_GROUP=/etc/group
envsubst < /passwd.template > "$NSS_WRAPPER_PASSWD" || exit 1
if [[ $SERVER_BINARY == *x64* ]]; then
    export LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libnss_wrapper.so
else
    export LD_PRELOAD=/usr/lib/i386-linux-gnu/libnss_wrapper.so
fi

# Expand the Panel's {{VARIABLE}} placeholders without evaluating shell code.
# Support escaped quotes around mod lists from the original egg as well.
export CLIENT_MODS SERVERMODS
template=$(sed -E 's/\\"(\{\{(CLIENT_MODS|SERVERMODS)\}\})\\"/\1/g; s/\{\{([[:alnum:]_]+)\}\}/${\1}/g' <<< "$STARTUP")
read -ra command <<< "$(envsubst <<< "$template")"
read -ra extra_params <<< "$STARTUP_PARAMS"

for ((i=1; i<=HC_NUM; i++)); do
    client=("./$SERVER_BINARY" -client -connect=127.0.0.1 "-port=$SERVER_PORT"
        "-password=$SERVER_PASSWORD" -profiles=./serverprofiles -bepath=./battleye
        "-mod=$CLIENT_MODS" "${extra_params[@]}")
    if [[ $HC_HIDE == 1 ]]; then
        "${client[@]}" >/dev/null 2>&1 &
    else
        "${client[@]}" &
    fi
    echo "[STARTUP] Headless client $i launched."
done

echo "[STARTUP] ${command[*]}"
if [[ $STARTUP_PARAMS == *-noLogs* ]]; then
    exec "${command[@]}"
else
    set -o pipefail
    "${command[@]}" 2>&1 | tee -a "$LOG_FILE"
fi
