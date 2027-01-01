# Workshop update state

The [startup script](docker/workshop-state.sh) runs under the shared lock.

## State

Store `/home/container/workshop_state.json` per server. Servers can select
different items and restart independently. A full pass on A must never advance
B's timers. This can mean an extra SteamCMD check for overlapping items.
Steam's manifest and content remain shared.

Example after a successful full pass (UTC Unix seconds):

```json
{
  "version": 1,
  "last_start": 1796000000,
  "last_update": 1796000000,
  "last_full_update": 1796000000,
  "items": {
    "450814997": {"time_updated": 1795538806},
    "463939057": {"time_updated": 1795857104}
  }
}
```

`last_start` records the previous successful startup preparation, including
cached-only starts. `last_update` records the start of the last successful
Workshop batch. Capture the cutoff before fetching metadata so a release
during a long download is eligible next time. Per-item timestamps catch
delayed API results even when the release predates the cutoff.

## Startup under `.update.lock`

1. Read state before changing timestamps. With `UPDATE_MODS=0` or no IDs,
   skip the API and Workshop SteamCMD. Preserve update dates. If a five-day
   gap occurs on a skipped start, persist `full_pending: true` until the next
   successful full pass.
2. Choose **FULL PASS** for missing, malformed, unsupported or future-dated
   state, pending full pass, `VALIDATE_MODS=1`, at least 10 days since the
   last full pass, or at least 5 days since the previous server start.
   Compare elapsed seconds (86400 per day). Evaluate only at startup.
3. Fetch titles and `time_updated` together once for the deduplicated client,
   server and optional IDs. Reuse titles in the downloader. A failed request
   triggers a full pass. Always include individual missing or private results
   and leave their timestamps unknown.
4. Full passes submit every configured ID to SteamCMD. Keep validation
   controlled by `VALIDATE_MODS`. Otherwise select new IDs, missing or empty
   installs, unknown timestamps, and items newer than `last_update` or changed
   since their saved Steam timestamp. Preserve order. Skip Workshop login when
   nothing qualifies. Verify files and sync keys for the entire configured list.
5. After successful preparation, write a temporary file beside the state file
   and atomically replace it. Keep only configured IDs after enabled checks.
   Advance `last_update` only for a completed nonempty batch and
   `last_full_update` only for a completed full pass. On failure leave previous
   state intact so the next start retries. Never delete shared mod content.

## Console

Announce mode, reason and count before SteamCMD. Report completion only after
saving state. Examples from different starts:

```text
[WORKSHOP] [CHECK] FULL PASS — 42/42 items: at least 10 days since last full update.
[WORKSHOP] [CHECK] FULL PASS complete — 42/42 items checked.
[WORKSHOP] [CHECK] FULL PASS — 42/42 items: at least 5 days since previous server start.
[WORKSHOP] [CHECK] FULL PASS — 42/42 items: Steam metadata unavailable.
[WORKSHOP] [CHECK] Incremental update — 2/42 items.
[WORKSHOP] [CHECK] Up to date — 0/42 items; skipping Workshop SteamCMD.
```

## Offline acceptance tests

The [integration tests](tests/workshop.sh) use a fake API, recorded SteamCMD
commands and edited timestamps to exercise startup decisions without credentials.
