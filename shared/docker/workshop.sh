#!/bin/bash
# Sourced by entrypoint.sh from /home/container.

GAME_ID=107410
WORKSHOP_DIR=/home/container/Steam/steamapps/workshop
CONTENT_DIR="$WORKSHOP_DIR/content/$GAME_ID"
declare -a workshop_ids=() local_mods=()
declare -A workshop_seen=()

# Follow only new records from this attempt. SteamCMD's console can lag behind
# its log files. Keep diagnostics separate from the log used to verify success.
workshop_progress() {
    local LC_ALL=C file size line item='' last=$SECONDS
    local start='Starting Workshop download job \(requested item ([0-9]+)[[:space:]]*\)'
    local done='Download item ([0-9]+) result[[:space:]]*:[[:space:]]*OK'
    local rate='[Dd]ownload rate: ([0-9.]+ [KMGT]?bps)'
    while sleep 1; do
        for file in "${!offsets[@]}"; do
            [[ -f $file ]] || continue
            size=$(stat -Lc %s "$file" 2>/dev/null) || continue
            ((size < offsets[$file])) && offsets[$file]=0
            ((size > offsets[$file])) || continue
            while IFS= read -r line; do
                ((offsets[$file]+=${#line}+1))
                if [[ $line =~ $start ]]; then
                    item=${BASH_REMATCH[1]}
                    printf '\n[WORKSHOP] Downloading item %s.\n' "$item"
                elif [[ $line =~ $done ]]; then
                    printf '\n[WORKSHOP] Item %s downloaded successfully.\n' "${BASH_REMATCH[1]}"
                    item=''
                elif [[ $line =~ $rate ]]; then
                    printf '\n[WORKSHOP] Steam download rate: %s\n' "${BASH_REMATCH[1]}"
                else
                    continue
                fi
                last=$SECONDS
            done < <(tail -c "+$((offsets[$file]+1))" "$file" 2>/dev/null)
        done
        if ((SECONDS - last >= 90)); then
            printf '\n[WORKSHOP] Waiting for SteamCMD%s. No new Steam progress report in 90s.\n' "${item:+ on item $item}"
            last=$SECONDS
        fi
    done
}

# Keep the launch order for each role, but only download each ID once.
parse_mods() {
    local role=$1 list=$2 entry id result=''
    local -a entries
    local -A seen=()
    IFS=';' read -ra entries <<< "$list"
    for entry in "${entries[@]}"; do
        [[ -n $entry ]] || continue
        if [[ $entry =~ ^(@|(\./)?mods/)?([1-9][0-9]*)$ ]]; then
            id=${BASH_REMATCH[3]}
            if [[ ! ${workshop_seen[$id]+present} ]]; then
                workshop_ids+=("$id")
                workshop_seen[$id]=1
            fi
            entry="mods/$id"
        elif [[ $role == OPTIONALMODS || $entry == Steam || $entry == mods ||
                ! $entry =~ ^@?[[:alnum:]_][[:alnum:]_.+-]*$ ]]; then
            echo "[ERROR] Invalid $role entry: $entry" >&2
            return 1
        else
            local_mods+=("$entry")
        fi
        if [[ ! ${seen[$entry]+present} ]]; then
            result+="$entry;"
            seen[$entry]=1
        fi
    done
    printf -v "$role" '%s' "$result"
}

collect_mods() {
    local client_list="${MODIFICATIONS};" id
    if [[ -n $MOD_FILE && -e $MOD_FILE ]]; then
        if [[ -f $MOD_FILE ]] && grep -q 'Created by Arma 3 Launcher' -- "$MOD_FILE"; then
            while read -r id; do
                client_list+="${id#*id=};"
            done < <(grep -oE '[?&]id=[1-9][0-9]*' -- "$MOD_FILE")
        else
            echo "[WARNING] Invalid launcher preset: $MOD_FILE. Using manual mods."
        fi
    fi
    parse_mods CLIENT_MODS "$client_list" || return 1
    parse_mods SERVERMODS "$SERVERMODS" || return 1
    parse_mods OPTIONALMODS "$OPTIONALMODS" || return 1
}

check_workshop() {
    command -v flock >/dev/null && command -v mountpoint >/dev/null || {
        echo "[ERROR] Shared Workshop requires util-linux (flock and mountpoint)." >&2
        return 1
    }
    if ! mountpoint -q "$WORKSHOP_DIR" || [[ ! -w $WORKSHOP_DIR ]]; then
        echo "[ERROR] Missing or unwritable shared mount: $WORKSHOP_DIR" >&2
        return 1
    fi
    if [[ -e mods || -L mods ]]; then
        if [[ ! -L mods || $(readlink -m mods) != "$CONTENT_DIR" ]]; then
            echo "[ERROR] /home/container/mods conflicts with the Workshop link. Leaving it untouched." >&2
            return 1
        fi
    fi
}

# Linux Arma expects lowercase paths. Rename within the item only, under
# the same lock as SteamCMD. Never silently discard conflicting files.
lowercase_mod() {
    local root=$1 src name dst
    local LC_ALL=C
    find "$root" -mindepth 1 -depth -name '*[A-Z]*' -print0 > "$work/uppercase" || return 1
    while IFS= read -r -d '' src; do
        name=${src##*/}
        dst=${src%/*}/${name,,}
        if [[ -e $dst || -L $dst ]]; then
            [[ $src -ef $dst ]] && continue
            echo "[ERROR] Case conflict: $src and $dst" >&2
            return 1
        fi
        mv -T -- "$src" "$dst" || return 1
    done < "$work/uppercase"
}

# Stage only this server's configured keys, including optional-only items.
# Reserve a prefix so old managed keys can be retired without touching
# manually installed keys or the base game's keys.
sync_keys() {
    local id key name target
    local stage="$work/keys"
    mkdir -p "$stage" ./keys || return 1
    for id in "${workshop_ids[@]}"; do
        find "$CONTENT_DIR/$id" -type f -iname '*.bikey' -print0 > "$work/keyfiles" || return 1
        while IFS= read -r -d '' key; do
            name=${key##*/}
            case ${name,,} in a3.bikey|a3c.bikey) continue ;; esac
            target="$stage/ws_107410_${name,,}"
            if [[ -f $target ]]; then
                cmp -s -- "$key" "$target" || {
                    echo "[ERROR] Conflicting Workshop keys: $name" >&2
                    return 1
                }
            else
                cp -- "$key" "$target" || return 1
            fi
        done < "$work/keyfiles"
    done
    for key in "$stage"/*.bikey; do
        [[ -f $key ]] || continue
        cp --remove-destination -- "$key" ./keys/ || return 1
    done
    for key in ./keys/ws_107410_*.bikey; do
        [[ -f $key && ! -f $stage/${key##*/} ]] || continue
        rm -- "$key" || return 1
    done
}

prepare_workshop() (
    echo "[WORKSHOP] Waiting for shared update lock..."
    flock -x 200 || exit 1
    echo "[WORKSHOP] Lock acquired."
    work=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$work"' EXIT
    mkdir -p "$CONTENT_DIR" || exit 1

    # Serialize the game login too, since servers may use the same account.
    if [[ $UPDATE_SERVER == 1 ]]; then
        update_server || exit 1
    fi
    if [[ $UPDATE_MODS == 1 && ${#workshop_ids[@]} -gt 0 ]]; then
        args=()
        for id in "${workshop_ids[@]}"; do
            args+=(+workshop_download_item "$GAME_ID" "$id")
            if [[ $VALIDATE_MODS == 1 ]]; then
                args+=(validate)
            fi
        done
        echo "[WORKSHOP] Checking ${#workshop_ids[@]} items in one SteamCMD session."
        run_steamcmd /home/container/Steam "${args[@]}" || exit 1
    fi

    for id in "${workshop_ids[@]}"; do
        item="$CONTENT_DIR/$id"
        if [[ ! -d $item || -z $(find "$item" -type f -print -quit) ]]; then
            echo "[ERROR] Missing or empty Workshop item: $id" >&2
            exit 1
        fi
        if [[ $MODS_LOWERCASE == 1 || $UPDATE_MODS == 1 ]]; then
            lowercase_mod "$item" || exit 1
        fi
    done
    if [[ $MODS_LOWERCASE == 1 ]]; then
        for item in "${local_mods[@]}"; do
            lowercase_mod "./$item" || exit 1
        done
    fi
    sync_keys || exit 1
) 200>>"$WORKSHOP_DIR/.update.lock"
