#!/bin/bash
# Run one batch under the entrypoint's shared Workshop lock.
export LC_ALL=C
root=Steam/steamapps/workshop
logs=({Steam,steamcmd}/logs/{workshop,content}_log.txt)
declare -A inode offset
fatal='invalid password|password check for AppId|two.factor|steam guard code|no subscription|access denied|failed to log ?in|login failed|disk (full|write failure)|not enough disk space|no space left|0x(202|212|606)\b'
rate='[Dd]ownload rate: ([0-9]+([.][0-9]+)?) ([KMGT]?bps)'
stall=300

fail() {
    echo "[WORKSHOP] [ERROR] $1" | tee -a steamcmd/steamcmd.log >&2
    return 1
}

check_fatal() {
    if [[ ${1,,} =~ $fatal ]]; then
        permanent=1
        fail "SteamCMD reported an account, subscription or disk error"
        return 1
    fi
}

check_progress() {
    local file number size line result modified
    modified=$(stat -c %y "$patch" 2>/dev/null)
    if [[ $modified && $modified != "$previous" ]]; then
        previous=$modified
        last=$SECONDS
    fi
    for file in "${logs[@]}"; do
        [[ -f $file ]] || continue
        read -r number size < <(stat -c '%i %s' "$file") || continue
        if [[ ${inode[$file]} != "$number" ]] || (( size < offset[$file] )); then
            inode[$file]=$number
            offset[$file]=0
        fi
        (( size > offset[$file] )) || continue
        # Only advance past complete lines; Steam can split a result across writes.
        while IFS= read -r line; do
            (( offset[$file] += ${#line} + 1 ))
            line=${line%$'\r'}
            if [[ $file == */content_log.txt ]]; then
                if [[ $line =~ $rate ]]; then
                    result="${BASH_REMATCH[1]} ${BASH_REMATCH[3]}"
                    if [[ ${BASH_REMATCH[1]} =~ [1-9] ]]; then
                        echo "[WORKSHOP] [DOWNLOAD] Steam download rate: $result"
                        last=$SECONDS
                        report=$SECONDS
                    fi
                fi
            elif [[ $line == *"[AppID 107410]"* && $line =~ Download\ item\ $id\ result[[:space:]]*:[[:space:]]*(.+) ]]; then
                result=${BASH_REMATCH[1]}
                check_fatal "$result" || return 1
                [[ $result == OK ]] || { fail "Item $id: $result"; return 1; }
                confirmed=1
            fi
        done < <(tail -c "+$((offset[$file]+1))" "$file")
    done
    if (( SECONDS >= deadline || SECONDS - last >= stall )); then
        fail "Item $id stalled or exceeded its time limit"
        return 1
    fi
    if (( SECONDS - report >= 90 )); then
        echo "[WORKSHOP] [DOWNLOAD] Waiting for Steam progress on item $id."
        report=$SECONDS
    fi
    return 0
}

response() {
    local end=$((SECONDS+$1)) chunk rc
    reply=''
    # Steam's prompt has no newline. Keep partial reads when the timer expires.
    while (( SECONDS < end )); do
        IFS= read -r -t 1 -d '>' -u "$output" chunk
        rc=$?
        (( rc == 0 )) && chunk+='>'
        [[ $id ]] && printf '%s' "$chunk" >> steamcmd/steamcmd.log
        reply+=$chunk
        if [[ $chunk ]]; then
            reply=$(sed -E $'s/\033\\[[0-9;]*m//g' <<< "$reply")
            check_fatal "$reply" || return 1
        fi
        if [[ $id ]]; then check_progress || return 1; fi
        [[ $reply == *'Steam>' ]] && return 0
        if (( rc > 0 && rc <= 128 )); then
            fail "SteamCMD exited before its next prompt"
            return 1
        fi
    done
    fail "SteamCMD did not return to its prompt"
}

monitor() {
    local row done_bytes total next level scale precision
    local -a units=(bytes KB MB GB TB PB EB)
    echo "[WORKSHOP] [WARNING] Item $id: command timed out; monitoring the existing job."
    while true; do
        echo 'workshop_status 107410' >&"$input" || return 1
        response 60 || return 1
        row=$(sed -nE "s/^[[:space:]]*-[[:space:]]*Item $id[[:space:]]*:[[:space:]]*//p" <<< "$reply")
        if [[ ! $row || $reply == *ERROR!* ]]; then
            fail "SteamCMD failed to check item $id"
            return 1
        fi
        if [[ $row == installed* && $row != *required* && $row != *downloading* && $confirmed == 1 ]]; then
            return 0
        fi
        if [[ $row =~ ([0-9]+)/([0-9]+)\ bytes ]]; then
            done_bytes=${BASH_REMATCH[1]}
            total=${BASH_REMATCH[2]}
            if (( received < done_bytes && done_bytes <= total )); then
                received=$done_bytes
                last=$SECONDS
                report=$SECONDS
                level=0
                scale=1
                while (( total / scale >= 1000 && level + 1 < ${#units[@]} )); do
                    (( scale *= 1000, ++level ))
                done
                precision=$((level == 0 ? 0 : 2))
                LC_ALL=en_US.UTF-8 printf "[WORKSHOP] [DOWNLOAD] Item %s: %'.*f/%'.*f %s (%s%%)\n" "$id" \
                    "$precision" "${received}e-$((3*level))" "$precision" "${total}e-$((3*level))" "${units[level]}" \
                    "$(awk -v n="$received" -v t="$total" 'BEGIN {printf "%.1f", 100*n/t}')"
            fi
        fi
        next=$((SECONDS+15))
        while (( SECONDS < next )); do
            sleep 1
            check_progress || return 1
            (( confirmed )) && break
        done
    done
}

download() {
    local file last=$SECONDS report=$SECONDS deadline=$((SECONDS+7200))
    local previous confirmed=0 received=0 patch="$root/downloads/state_107410_107410_$id.patch"
    local timeout="ERROR! Timeout downloading item $id" boundary='\b'
    for file in "${logs[@]}"; do
        inode[$file]=''
        offset[$file]=0
        if [[ -f $file ]]; then
            read -r "inode[$file]" "offset[$file]" < <(stat -c '%i %s' "$file")
        fi
    done
    echo "[WORKSHOP] [DOWNLOAD] Downloading item $id${titles[$id]}."
    echo "workshop_download_item 107410 $id$validate" >&"$input" || return 1
    response 7200 || return 1
    if [[ $reply =~ $timeout$boundary && ${reply/"$timeout"/} != *ERROR!* ]]; then
        monitor || return 1
    elif [[ $reply == *ERROR!* || ! $reply =~ Success[.!]\ Downloaded\ item\ $id$boundary ]]; then
        fail "SteamCMD did not confirm Workshop item $id"
        return 1
    fi
    if [[ -z $(find "$root/content/107410/$id" -type f -print -quit) ]]; then
        fail "Missing or empty Workshop item: $id"
        return 1
    fi
    return 0
}

shutdown() {
    [[ $pid ]] || return 0
    local watchdog rc finished
    echo quit >&"$input"
    exec {input}>&-
    cat <&"$output" >/dev/null &
    exec {output}<&-
    sleep 10 &
    watchdog=$!
    wait -n -p finished "$pid" "$watchdog"
    rc=$?
    if [[ $finished == "$watchdog" ]]; then
        kill -KILL -- "-$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
        rc=1
    fi
    kill "$watchdog" 2>/dev/null
    wait "$watchdog" 2>/dev/null
    pid=''
    return "$rc"
}

session() {
    local id=''
    : > steamcmd/steamcmd.log || return 1
    coproc STEAM { exec setsid ./steamcmd/steamcmd.sh \
        +@ShutdownOnFailedCommand 0 +@NoPromptForPassword 1 \
        +force_install_dir /home/container/Steam +login "$STEAM_USER" "$STEAM_PASS" 2>&1; }
    pid=$STEAM_PID
    exec {input}>&"${STEAM[1]}" {output}<&"${STEAM[0]}"
    response 120 || return 1
    if [[ ! $reply =~ Waiting\ for\ user\ info.*OK|Logged\ in\ OK ]]; then
        fail "SteamCMD did not confirm login"
        return 1
    fi
    while (( index < ${#ids[@]} )); do
        id=${ids[index]}
        download || return 1
        (( ++index ))
        echo "[WORKSHOP] [DOWNLOAD] Item $id${titles[$id]} downloaded successfully. ($index/${#ids[@]})"
    done
}

ids=("$@")
declare -A titles=()
while IFS=$'\t' read -r key timestamp title; do
    [[ $key =~ ^[1-9][0-9]*$ && -n $title ]] && titles[$key]=" ($title)"
done < "${WORKSHOP_METADATA:-/dev/null}"
validate=''
[[ ${VALIDATE_MODS:-} == 1 ]] && validate=' validate'
index=0
permanent=0
trap 'exit 1' TERM INT HUP
trap 'shutdown' EXIT
trap '' PIPE
echo "[WORKSHOP] [CHECK] Checking $# items in one SteamCMD session."
for (( attempt=1; attempt<=STEAMCMD_ATTEMPTS; attempt++ )); do
    if (( attempt > 1 )); then
        echo "[WORKSHOP] [DOWNLOAD] Retrying SteamCMD ($attempt/$STEAMCMD_ATTEMPTS)..."
        sleep 3
    fi
    session
    status=$?
    shutdown || status=1
    (( status == 0 )) && exit 0
    (( permanent || index == $# )) && break
done
fail "SteamCMD update failed. Server startup cancelled. Check steamcmd/steamcmd.log."
