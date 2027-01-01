#!/bin/bash
# Sourced by workshop.sh. All reads and writes happen under the Workshop lock.
state=./workshop_state.json

fetch_metadata() {
    local start i data response
    local -a batch
    for (( start=0; start<${#workshop_ids[@]}; start+=100 )); do
        batch=("${workshop_ids[@]:start:100}")
        data="itemcount=${#batch[@]}"
        for i in "${!batch[@]}"; do
            data+="&publishedfileids[$i]=${batch[i]}"
        done
        response=$(curl -q -fs --max-time 8 --data "$data" \
            https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/) || return 1
        # Only numeric IDs and timestamps enter the selection logic.
        jq -sr '
            if length != 1 or (.[0].response.publishedfiledetails | type) != "array"
            then error("Invalid Steam response") else .[0].response.publishedfiledetails[] end
            | select(.result == 1 and (.publishedfileid | test("^[1-9][0-9]*$")))
            | (.time_updated | if type == "number" and . > 0 and . < 1e11 and . == floor
               then tostring else "0" end) as $stamp
            | (.title | if type == "string" then gsub("[[:cntrl:]\u2028\u2029]"; " ") | .[:160]
               else "" end) as $title
            | .publishedfileid + "\t" + $stamp + "\t" + $title
        ' <<< "$response" >> "$work/metadata" || return 1
    done
}

plan_workshop() {
    local now last_start last_update last_full pending reason='' id stamp title total
    local -A previous=() current=()
    local -a selected=()
    now=$(date +%s) || return 1
    total=${#workshop_ids[@]}
    if [[ ! -f $state ]]; then
        reason="missing workshop_state.json"
    elif ! jq -se --argjson now "$now" '
        def timestamp: type == "number" and . == floor and . > 0 and . <= $now;
        select(length == 1) | .[0] | select(.version == 1 and
          (.last_start | timestamp) and (.last_update | timestamp) and
          (.last_full_update | timestamp) and .last_full_update <= .last_update and
          .last_update <= .last_start and (.items | type == "object") and
          (.full_pending == null or (.full_pending | type == "boolean")) and
          all(.items | to_entries[]; (.key | test("^[1-9][0-9]*$")) and
              (.value.time_updated | . == 0 or timestamp)))
    ' "$state" > "$work/old" 2>/dev/null; then
        reason="invalid workshop_state.json"
    else
        read -r last_start last_update last_full pending < <(
            jq -r '[.last_start,.last_update,.last_full_update,(.full_pending // false)] | @tsv' "$work/old"
        ) || return 1
        if (( now - last_start >= 5*86400 )); then
            reason="at least 5 days since previous server start"
        elif [[ $pending == true ]]; then
            reason="full pass pending from an earlier start"
        elif (( now - last_full >= 10*86400 )); then
            reason="at least 10 days since last full update"
        fi
    fi

    if [[ $UPDATE_MODS != 1 || $total == 0 ]]; then
        # Never create a baseline without checking the selected items.
        [[ -n $last_start ]] || return 0
        jq --argjson now "$now" --arg reason "$reason" \
            '.last_start=$now | .full_pending=($reason != "")' "$work/old" > "$work/next"
        return
    fi
    [[ ${VALIDATE_MODS:-} == 1 ]] && reason="validation requested"
    : > "$work/metadata" || return 1
    if ! fetch_metadata; then
        echo "[WORKSHOP] [WARNING] Steam metadata unavailable; using IDs for unavailable titles." >&2
        reason=${reason:-Steam metadata unavailable}
    fi
    while IFS=$'\t' read -r id stamp title; do
        current[$id]=$stamp
    done < "$work/metadata"
    if [[ -z $reason ]]; then
        jq -r '.items | to_entries[] | [.key,.value.time_updated] | @tsv' "$work/old" > "$work/prior" || return 1
        while read -r id stamp; do previous[$id]=$stamp; done < "$work/prior"
    fi

    for id in "${workshop_ids[@]}"; do
        stamp=${current[$id]:-0}
        if [[ -n $reason || $stamp == 0 || $stamp != "${previous[$id]}" ]] ||
           (( stamp > last_update )) || [[ ! -d $CONTENT_DIR/$id ||
               -z $(find "$CONTENT_DIR/$id" -type f -print -quit) ]]; then
            selected+=("$id")
        fi
        printf '%s\t%s\n' "$id" "$stamp" || return 1
    done > "$work/items" || return 1

    full_count=0
    if [[ -n $reason ]]; then
        echo "[WORKSHOP] [CHECK] FULL PASS — $total/$total items: $reason."
        last_full=$now
        full_count=$total
    elif (( ${#selected[@]} )); then
        echo "[WORKSHOP] [CHECK] Incremental update — ${#selected[@]}/$total items."
    else
        echo "[WORKSHOP] [CHECK] Up to date — 0/$total items; skipping Workshop SteamCMD."
    fi
    if (( ${#selected[@]} )); then
        track_workshop_update "${selected[@]}" || return 1
        last_update=$now
    fi
    jq -Rn --argjson now "$now" --argjson update "$last_update" --argjson full "$last_full" '
        {version:1,last_start:$now,last_update:$update,last_full_update:$full,
         items:(reduce (inputs | split("\t")) as $row
            ({}; .[$row[0]] = {time_updated:($row[1] | tonumber)}))}
    ' < "$work/items" > "$work/next"
}

save_workshop_state() {
    [[ -s $work/next ]] || return 0
    state_tmp=$(mktemp ./workshop_state.json.XXXXXX) || return 1
    cat "$work/next" > "$state_tmp" && mv -fT -- "$state_tmp" "$state" || return 1
    state_tmp=''
    if (( full_count )); then
        echo "[WORKSHOP] [CHECK] FULL PASS complete — $full_count/$full_count items checked."
    fi
}
