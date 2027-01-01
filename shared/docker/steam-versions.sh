#!/bin/bash
# Read Steam's line-oriented ACF format. Ignore remote WorkshopItemDetails
# and nested depot/target builds. Never convert 64-bit manifest IDs to numbers.
read_versions() {
    local file=$1 root=$2 app=$3
    local -n versions=$4
    local line pending='' key value id depth=0 closed=0 section=0
    local field='^"([^"]+)"([[:space:]]+"(.*)")?$'
    local -a path=()
    local -A found=()
    versions=()
    [[ -f $file && -r $file ]] || return 1
    while IFS=$' \t' read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        [[ -n $line ]] || continue
        (( !closed )) || return 1
        if [[ -n $pending ]]; then
            [[ $line == '{' ]] || return 1
            path[depth]=$pending
            (( ++depth ))
            if [[ $depth == 2 && $pending == WorkshopItemsInstalled ]]; then
                (( !section )) || return 1
                section=1
            fi
            pending=''
        elif [[ $line == '}' ]]; then
            (( depth > 0 )) || return 1
            depth=$((depth - 1))
            if (( !depth )); then closed=1; fi
        else
            [[ $line =~ $field ]] || return 1
            key=${BASH_REMATCH[1]}
            value=${BASH_REMATCH[3]}
            if [[ -z ${BASH_REMATCH[2]} ]]; then
                (( depth )) || [[ $key == "$root" ]] || return 1
                pending=$key
                continue
            fi
            (( depth )) || return 1
            if [[ $depth == 1 && $key == appid ]]; then
                [[ $value == "$app" ]] || return 1
                continue
            elif [[ $root == AppState && $depth == 1 && $key == buildid ]]; then
                id=$app
            elif [[ $root == AppWorkshop && $depth == 3 &&
                    ${path[1]} == WorkshopItemsInstalled && $key == manifest ]]; then
                id=${path[2]}
            else
                continue
            fi
            [[ $id =~ ^[1-9][0-9]*$ && ! ${found[$id]+exists} ]] || return 1
            [[ $value =~ ^[1-9][0-9]*$ ]] || value=unknown
            found[$id]=$value
        fi
    done < "$file"
    (( closed )) && [[ $root == AppState || $section == 1 ]] || return 1
    for id in "${!found[@]}"; do versions[$id]=${found[$id]}; done
}

report_version() {
    local label=$1 old=$2 new=$3 result=unknown
    if [[ $new =~ ^[1-9][0-9]*$ ]]; then
        if [[ $old == absent ]]; then
            result=installed
        elif [[ $old == "$new" ]]; then
            result=unchanged
        elif [[ $old =~ ^[1-9][0-9]*$ ]]; then
            result=updated
        fi
    fi
    printf '[WORKSHOP] %s %s %s.\n' "$label" "${result^}" "$4"
}

track_server_update() {
    local app=$STEAMCMD_APPID file="./steamapps/appmanifest_$STEAMCMD_APPID.acf"
    local -A before=() after=()
    [[ $app =~ ^[1-9][0-9]*$ ]] || return 1
    read_versions "$file" AppState "$app" before || :
    run_steamcmd /home/container +app_update "$app" "$@" || return 1
    read_versions "$file" AppState "$app" after || :
    report_version '[SERVER]' "${before[$app]-}" "${after[$app]-}" "server app $app"
}

track_workshop_update() {
    local file="$WORKSHOP_DIR/appworkshop_$GAME_ID.acf" id stamp title
    local -A before=() after=() titles=()
    if read_versions "$file" AppWorkshop "$GAME_ID" before || [[ ! -e $file ]]; then
        for id in "$@"; do
            if [[ ! -e $CONTENT_DIR/$id && ! ${before[$id]+exists} ]]; then
                before[$id]=absent
            fi
        done
    fi
    WORKSHOP_METADATA="$work/metadata" bash /workshop-session.sh "$@" || return 1
    read_versions "$file" AppWorkshop "$GAME_ID" after || :
    while IFS=$'\t' read -r id stamp title; do
        [[ -n $id && -n $title ]] && titles[$id]=" ($title)"
    done < "$work/metadata"
    for id in "$@"; do
        report_version '[UPDATE]' "${before[$id]-}" "${after[$id]-}" "item $id${titles[$id]-}"
    done
}
