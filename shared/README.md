# Arma 3 (Shared Workshop)

Run several Arma 3 dedicated servers on one Pterodactyl Wings node with a single copy of each Steam Workshop item. Each server chooses its own mods and keeps its own game files, SteamCMD installation, profiles and signing keys. The servers share the Workshop content and Steam's update manifest.

We built and tested this setup internally at PJHQ for our own servers. It was designed around our environment. You're welcome to copy, adapt or use it for yours.

> **Share a cache only between servers owned by the same user that run mostly the same mods.** Every attached server can change files the others load. Updates happen in place, so coordinate restarts when servers need to run the same mod versions.

[Quick start](#quick-start) · [Mods](#mods) · [Updates](#updates) · [Server settings](#server-settings) · [Troubleshooting](#troubleshooting) · [Build and test](#build-and-test)

## Quick start

You need admin access to the Pterodactyl Panel and shell access to a Linux `amd64` Wings node. The example uses two servers on **Node 1**. You can start with just Server A and add Server B later.

### Steam account

Every installation requires a valid Steam account, even if you disable updates. Use a dedicated account that can sign in without an interactive Steam Guard challenge. **The account downloading Workshop items must own Arma 3.** Servers using only cached or local mods can set `UPDATE_MODS=0`.

Enter `STEAM_USER` and `STEAM_PASS` as an administrator when creating each server. Keep both fields hidden and administrator-controlled. Anyone with access to the server environment may be able to read them.

### 1. Prepare the Wings node — once per node

Find the active Wings `config.yml`:

- **Bare metal:** The [standard installation](https://pterodactyl.io/wings/1.0/installing.html) uses `/etc/pterodactyl/config.yml`.
- **Docker:** Check the Wings container's volume mappings. For example, `./wings-config:/etc/pterodactyl` means you edit `./wings-config/config.yml` on the host.

Choose a dedicated folder on the host with enough space for all distinct Workshop items. Use the game server UID and GID from `system.user.uid` and `system.user.gid` in the active Wings config. For Docker, check `WINGS_UID` and `WINGS_GID` in the container environment. The [official Compose example](https://github.com/pterodactyl/wings/blob/develop/docker-compose.example.yml) uses `988:988`.

Run these commands **on the host**, substituting your path and IDs:

```sh
sudo mkdir -p /mnt/steam/workshop
sudo chown 988:988 /mnt/steam/workshop
sudo chmod 750 /mnt/steam/workshop
```

In `config.yml`, add the host path to the top-level `allowed_mounts` list. Replace `allowed_mounts: []` if empty, or append to the existing list.

```yaml
allowed_mounts:
  - /mnt/steam/workshop
```

**If Wings runs in Docker**, also bind the host folder into the Wings container at the same absolute path. For Compose, add this line under the Wings service's existing `volumes:`:

```yaml
- /mnt/steam/workshop:/mnt/steam/workshop
```

Apply the changes:

- **Bare metal:** `sudo systemctl restart wings`
- **Docker Compose:** From the Compose directory, run `docker compose up -d wings` if you changed `volumes`, or `docker compose restart wings` for a `config.yml` change alone.
- **Standalone Docker:** `docker restart <container-name>` for a config change. If you added a bind mount, recreate the container with the new mount.

### 2. Import the egg and create the Panel mount

**Once per Panel:** Download [egg-arma3-shared.json](egg-arma3-shared.json) using **Download raw file** on GitHub. In **Admin → Nests → Import Egg**, upload the JSON file, choose the destination nest and select **Import**.

**Once per node:** Go to **Admin → Mounts → Create New**. Use the same **Source** path you added to `allowed_mounts`. Keep the **Target** exactly as shown, including the capital `S` in `Steam`.

| Field | Value |
| --- | --- |
| Name | `Arma 3 Workshop - Node 1` |
| Source | `/mnt/steam/workshop` |
| Target | `/home/container/Steam/steamapps/workshop` |
| Read Only | `False` |
| User Mountable | `False` |

Select **Create**, then open **Admin → Mounts → Arma 3 Workshop - Node 1**:

1. **Add Eggs** → **Arma 3 (Shared Workshop)** → **Add**.
2. **Add Nodes** → **Node 1** → **Add**.

Check that both appear in their lists. This makes the mount available to matching servers. You still need to attach it to each one.

### 3. Install and attach — repeat for every server

Under **Admin → Nodes → Node 1 → Allocation**, add a separate set of [UDP ports](#ports-and-rcon) for each server. Allow them through the host firewall and forward them if the node is behind NAT.

| Example | Default Allocation | Additional Allocation(s) |
| --- | --- | --- |
| Server A | `2302` | `2303`, `2304`, `2306` |
| Server B | `2312` | `2313`, `2314`, `2316` |

1. Open **Admin → Servers → Create New**. Set the name and owner. **Uncheck Start Server when Installed** so you can attach the mount before the first start.
2. Select **Node 1**, assign the ports above and set [resource limits](#server-settings). Start with `3072` MiB of memory and allow disk space for a full game installation per server.
3. Select your nest and **Arma 3 (Shared Workshop)**. Leave **Skip Egg Install Script** unchecked. Keep the default Docker image `ghcr.io/pjhq/pterodactyl_arma3:shared`. If you [built it locally](#build-and-test) on the node, enter `~ghcr.io/pjhq/pterodactyl_arma3:shared` as the custom image.
4. Under **Service Variables**, replace the **Steam Username** and **Steam Password** placeholders with your [Steam credentials](#steam-account). Select **Create Server** and wait for installation to finish.
5. Open **Admin → Servers → your server → Mounts**. Click **+** beside `Arma 3 Workshop - Node 1` and confirm **Mounted**.

Every server needs the writable mount, even with both update switches off. The installer creates an empty Workshop directory; startup checks that a writable filesystem is mounted there.

The egg hides `Steam/`, `steamapps/`, `steamcmd/`, `.steam/` and the `mods` link from the Panel file manager and SFTP. Processes inside the container still have access.

### 4. Verify sharing on first start

Use CBA_A3 as a test item. In each server's **Startup** tab, enter the values below. Leave the other mod fields blank for this test.

| Startup field | Server A | Server B |
| --- | --- | --- |
| [Mods] Additional Mods (`MODIFICATIONS`) | `450814997` | `450814997` |
| [Updates] Automatic Mod Updates (`UPDATE_MODS`) | `1` | `0` |

1. **Start A first.** Look for `-mod=mods/450814997;` in the `[STARTUP]` command, then `Host identity created.` in the console. On the node, the mod files should be in `/mnt/steam/workshop/content/107410/450814997/`.
2. **Start B.** Look for the same launch argument and ready message. With Workshop downloads disabled, B can only start if it finds the cached item. It can still check for game updates.

Every start prints `Waiting for shared update lock...` followed by `Lock acquired.` If two servers start together, the second waits until the first finishes preparing the files.

Now set [your own mods](#mods) and restart. If B needs items that A never downloads, enable `UPDATE_MODS` on B with an account that owns Arma 3, or populate those items from another server first.

## Mods

Separate entries with semicolons and omit spaces. `450814997`, `@450814997` and `mods/450814997` select the same Workshop item. `MODIFICATIONS` and `SERVERMODS` accept local paths relative to the server root, such as `@custom`, `server_mods/@pjhq_admin`, `./packs/core/@custom` or `vn` for installed Creator DLC. Keep local mods outside `Steam/` and `mods/` and avoid symlinked parent directories.

| Egg variable | What it does |
| --- | --- |
| `MODIFICATIONS` | Loads mods through `-mod` on the server and its headless clients. |
| `MOD_FILE` | Blank by default. To append Workshop IDs from an Arma 3 Launcher HTML preset, upload it to the server root and enter its filename, e.g. `modlist.html`. |
| `SERVERMODS` | Loads server-only mods through `-serverMod`. |
| `OPTIONALMODS` | Collects Workshop signing keys without adding those items to either launch list. |

For example, with `vn` and `@custom` installed locally and no preset:

```ini
MODIFICATIONS=@450814997;vn;463939057;
SERVERMODS=@custom;
OPTIONALMODS=123456789;
```

Replace `123456789` with the desired optional item's ID. The resulting server arguments are:

```text
-mod=mods/450814997;vn;mods/463939057; -serverMod=@custom;
```

Manual entries come first. The first occurrence in each list determines load order. Startup silently skips missing presets and warns about invalid ones. In both cases, manual mods still load. SteamCMD checks each distinct Workshop ID once per batch, even if it appears in multiple lists.

On every start, the server synchronises Workshop `.bikey` files into its own `keys/` directory. Reserve `keys/ws_107410_*.bikey` for the entrypoint. Removing an item retires any managed keys no longer needed by that server. The shared files remain available to other servers.

## Updates

The Bash downloader uses `curl` and `jq` to look up titles and update timestamps in batches of up to 100 IDs via Steam's public API. The console shows `Downloading item 450814997 (CBA_A3).` and includes the title again on success. Missing titles or API failures leave the ID alone.

Each server keeps [its own update history](WORKSHOP_STATE.md) in `/home/container/workshop_state.json`. On startup, SteamCMD checks new, missing, empty or changed items and those without a reliable timestamp. If everything is current, startup skips the Workshop SteamCMD session.

**To force a full pass**, delete `workshop_state.json` while the server is stopped and start it with `UPDATE_MODS=1`. A missing or invalid file, 10 days since the last full pass, 5 days since the previous start, a failed API request or `VALIDATE_MODS=1` triggers a `FULL PASS` message with the reason and item count. This checks all configured items; SteamCMD only validates files if requested. These checks run at startup and never restart a running server.

The console also shows Steam's reported download rate. After 90 seconds without a report, a waiting message confirms SteamCMD is still running. It doesn't guarantee data is transferring.

**Large downloads can continue after SteamCMD reports a five-minute command timeout.** Leave the server running. The updater keeps the same SteamCMD session and shared lock open, checks `workshop_status` every 15 seconds and shows percentages when Steam provides byte counts. It waits for a fresh success record for that item, installed status and files in `content/` before requesting the next item. Stopping the server can discard partial downloads.

Five minutes without observed progress or two hours on one item ends the attempt. Recoverable failures retry from the first unconfirmed item. Account, subscription and disk errors stop startup immediately. A command timeout alone doesn't consume a retry.

The two automatic update switches are independent. Both default to `1`. When both are enabled, startup checks the dedicated server (`233780`) first, then starts a separate SteamCMD session for Workshop items (`107410`) if needed. Steam keeps its download state in `appworkshop_107410.acf` inside the shared mount.

After a successful SteamCMD session, startup compares installed Workshop manifest IDs or the server's `steamapps/appmanifest_233780.acf` build ID with their values before the first attempt. Use these lines for update notifications:

```text
[WORKSHOP] [UPDATE] Updated item 450814997 (CBA_A3).
[WORKSHOP] [UPDATE] Updated item 450814997.
[WORKSHOP] [SERVER] Updated server app 233780.
```

Console consumers should match `[WORKSHOP] [UPDATE] Updated item ` for changed mods. `[DOWNLOAD]` tracks progress, `[CHECK]` covers selection and counts, `[LOCK]` tracks shared access, and `[SERVER]` covers the dedicated server build. Other script messages use `[STARTUP]`, `[WARNING]` or `[ERROR]` after `[WORKSHOP]`. SteamCMD and Arma output passes through unchanged.

The title is optional. `Unchanged` includes validation and repairs that preserve the version. `Installed` means a new Workshop item had neither a prior entry nor a content directory. `Unknown` means the comparison was inconclusive, including a missing prior server build. Skipped items emit no result. Only the server that changes a shared item reports its update. Run `bash shared/tests/steam-versions.sh` from the repository root for offline checks.

| `UPDATE_SERVER` | `UPDATE_MODS` | Startup behaviour |
| --- | --- | --- |
| `1` | `1` | Update the game and selected Workshop mods. |
| `1` | `0` | Update the game and use cached mods. |
| `0` | `1` | Keep the installed game and update selected Workshop mods. |
| `0` | `0` | Skip SteamCMD and use installed files and cached mods. |

`UPDATE_MODS=0` only skips this server's downloads. Other servers attached to the same Workshop directory can still update its contents.

| Setting | Default | Effect |
| --- | --- | --- |
| `STEAMCMD_ATTEMPTS` | `3` | Maximum sessions per operation (game update or Workshop batch), including the first attempt. |
| `VALIDATE_SERVER` | `0` | Set to `1` to validate the dedicated server files during updates. |
| `VALIDATE_MODS` | `0` | Set to `1` to validate every selected Workshop item. This can slow startup considerably. |
| `MODS_LOWERCASE` | `0` | Workshop updates already lowercase selected items for Linux. Set to `1` to process local mods and cached items even when downloads are skipped. |

Startup takes an exclusive `flock` on `workshop/.update.lock` while updating, checking cached items, preparing filenames and copying keys. Other starts sharing that mount wait their turn. Keep the lock file in place and have any external updater acquire the same lock.

The lock is released before Arma launches. **Running servers can see files change during another server's update.** For a coordinated rollout, stop all servers using the affected mods, update with one server, then start the others. Skipping downloads still requires every selected Workshop item to be present and non-empty.

## Server settings

Edit these settings in the Panel's **Startup** tab. The [egg](egg-arma3-shared.json) applies them to `cfg/server.cfg` at each start, replacing manual edits to these lines. Keep the setting names at the start of their lines.

| Panel variable | Default | Effect |
| --- | --- | --- |
| `SERVER_NAME` | `Arma 3 Server` | Name shown in the server browser. |
| `MAX_PLAYERS` | `32` | Player slots, including headless clients. |
| `SERVER_PASSWORD` | Empty | Join password. Leave blank for public access. |
| `PERSISTENT` | `0` | Set to `1` to keep supported missions running after players leave. To start a mission automatically, also add `-autoInit` to `STARTUP_PARAMS`. |
| `VERIFY_SIGNATURES` | `2` | Leave at `2` to check client mods against the server's signing keys. `0` disables verification, allowing anyone who can join to load any mod, including unsigned or unapproved mods. `1` is rejected. |
| `BATTLEYE` | `0` | Disabled by default. Set to `1` to enable BattlEye anti-cheat and support for BattlEye RCON. |
| `DISABLE_VON` | `1` | Disables in-game voice chat. Set to `0` to allow it. |

Use a single line without double quotes for the server name and join password. The join password is visible to users with access to these Startup settings.

- **Configuration:** Admins can set `CFG_NETWORK_URL` for [network.cfg](../config/network.cfg) and `CFG_SERVER_URL` for [server.cfg](../config/server.cfg) independently. Both default to this repository's `main` branch. Installation preserves existing files in `cfg/`. Startup restores a missing `network.cfg` and stops if `server.cfg` is missing.
- **Resources:** Start with 3 GiB RAM and budget roughly 2 GiB more per headless client. Allow space for each server installation and size the shared volume for all distinct mods. Large missions and AI workloads need additional testing.
- **Binary:** `SERVER_BINARY` defaults to `arma3server_x64`; use `arma3server` for 32-bit.
- **Creator DLC and branches:** `CDLC=1` selects the `creatordlc` branch. Add the relevant folder to `MODIFICATIONS`. Custom `STEAMCMD_EXTRA_FLAGS` take precedence over the automatic branch selection at startup.
- **Headless clients:** `HC_NUM` starts zero to five local clients. Match `SERVER_PASSWORD` to the server password. `HC_HIDE=1` hides client output. `CLEAR_CACHE=1` clears headless client profiles at startup; Workshop content stays in place.
- **Profiles and logging:** The server and headless clients use `-profiles=./serverprofiles`. `STARTUP_PARAMS` defaults to empty, so server console output is saved under `serverprofiles/rpt/`. We recommend adding `-noLogs` to reduce console rate-limit warnings when you don't need logs. See [Arma 3 startup parameters](https://community.bistudio.com/wiki/Arma_3_Startup_Parameters).

### Ports and RCON

Allocate and forward the four required UDP ports for each server. Keep the offsets when changing the main port. Reserve `+3` and avoid overlapping allocations.

| Service | Offset | Default UDP port |
| --- | --- | --- |
| Game and voice | Main | 2302 |
| Steam query | +1 | 2303 |
| Steam | +2 | 2304 |
| BattlEye | +4 | 2306 |
| RCON (optional) | +5 | 2307 |

For RCON, allocate the extra port, restrict access to trusted addresses and set `BATTLEYE=1` in the Panel. Create `battleye/launch/beserver_x64.cfg` (`beserver.cfg` for 32-bit) with your chosen password and port:

```text
RConPassword REPLACE_WITH_A_UNIQUE_PASSWORD
RConPort 2307
```

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Mount missing from **Available Mounts** | Check that the mount lists both the server's egg and its node under **Admin → Mounts**. |
| `Missing or unwritable shared mount` | Confirm **Mounted** on the server, **Read Only: False** on the mount and the exact target `/home/container/Steam/steamapps/workshop`. Check the source against `allowed_mounts` and verify write access for the game server UID/GID. |
| `/home/container/mods conflicts with the Workshop link` | With the server stopped, have the node admin back up and move the conflicting `mods` file, folder or link out of the server root. Startup creates the link automatically. |
| Startup waits before updating | Another server may hold `.update.lock`. Check its console before intervening. |
| SteamCMD did not confirm an update | Check the server console for login, game ownership or disk space errors. Node admins can also read `steamcmd/steamcmd.log` in the server volume. |
| Missing or empty Workshop item | Verify the ID and populate the cache with downloads enabled. Include optional items in this check. |
| Filename or key conflict | Compare the reported files before changing them. Startup stops if lowercasing would overwrite another path or two different keys share a filename. |

## Build and test

The [runtime image](docker/Dockerfile) uses Debian 13 (`trixie-slim`) on `linux/amd64`, with i386 libraries for SteamCMD and 32-bit Arma. The egg runs installation separately in `ghcr.io/pterodactyl/installers:debian_bookworm`.

The [Bash downloader](docker/workshop-session.sh) shows the completed mod count after each success and resumes at the failed item on retry.

From the `shared/` directory on a Linux Docker host with `jq` installed:

```sh
docker build --platform linux/amd64 -t ghcr.io/pjhq/pterodactyl_arma3:shared ./docker

docker run --rm --network none --read-only --user 988:988 \
  --tmpfs /tmp:exec \
  --tmpfs /home/container:uid=988,gid=988,exec \
  --tmpfs /home/container/Steam/steamapps/workshop:uid=988,gid=988 \
  -v "$PWD/tests:/tests:ro" \
  -e "STARTUP=$(jq -er '.startup' egg-arma3-shared.json)" \
  ghcr.io/pjhq/pterodactyl_arma3:shared bash /tests/workshop.sh
```

The [offline test](tests/workshop.sh) uses disposable storage and stand-ins for SteamCMD and Arma. It needs no Steam credentials or game files.

### Publishing

The [Docker workflow](../.github/workflows/docker.yml) builds Shared when a push to `main` changes `shared/docker/`, `shared/egg-arma3-shared.json` or `shared/tests/`. To rebuild manually, select `shared` when running the workflow.

Successful runs on `main` publish `ghcr.io/pjhq/pterodactyl_arma3:shared` to [GitHub Packages](https://github.com/pjhq/pterodactyl_arma3/pkgs/container/pterodactyl_arma3) using the built-in `GITHUB_TOKEN`. Private packages require registry credentials on Wings. To allow anonymous pulls, set the package visibility to **Public** separately from the repository.

## Upstream

This project adapts Pterodactyl's [Arma 3 egg](https://github.com/pterodactyl/game-eggs/tree/main/arma/arma3) and [Arma 3 Docker image](https://github.com/pterodactyl/yolks/tree/master/games/arma3).
