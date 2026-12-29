# Arma 3 (Shared Workshop)

Run several Arma 3 dedicated servers on one Pterodactyl Wings node with a single copy of each Steam Workshop item. Each server chooses its own mods and keeps its own game files, SteamCMD installation, profiles and signing keys. The servers share the Workshop content and Steam's update manifest.

We built and tested this setup internally at PJHQ for our own servers. It was designed around our environment. You're welcome to copy, adapt or use it for yours.

> **Share a cache only between servers owned by the same user that run mostly the same mods.** Every attached server can change files the others load. Updates happen in place, so coordinate restarts when servers need to run the same mod versions.

[Quick start](#quick-start) · [Mods](#mods) · [Updates](#updates) · [Server settings](#server-settings) · [Troubleshooting](#troubleshooting) · [Build and test](#build-and-test)

## Quick start

### 1. Prepare the Wings node — once per node

On the Linux `amd64` host, choose a folder for Workshop mods. `/mnt/steam/workshop` is an example. You can use any suitable location; use the same absolute path in Wings and the Panel mount's **Source**.

Use the UID and GID Wings uses for game servers. The [official Wings Compose example](https://github.com/pterodactyl/wings/blob/develop/docker-compose.example.yml) defaults to `988:988`. If your node uses different IDs, substitute them below. The host doesn't need a `pterodactyl` user.

```sh
sudo mkdir -p /mnt/steam/workshop
sudo chown 988:988 /mnt/steam/workshop
sudo chmod 750 /mnt/steam/workshop
```

Find the Wings `config.yml`:

- **Bare metal:** The [standard installation](https://pterodactyl.io/wings/1.0/installing.html) uses `/etc/pterodactyl/config.yml`.
- **Docker:** Check the Wings service's `volumes` in your Compose file. For example, `./wings-config:/etc/pterodactyl` means you edit `./wings-config/config.yml` on the host. Also mount the Workshop folder into Wings at the same path, e.g. `- /mnt/steam/workshop:/mnt/steam/workshop`.

Add the folder to `allowed_mounts` in `config.yml`. Keep existing entries.

```yaml
allowed_mounts:
  - /mnt/steam/workshop
```

Apply the changes:

- **Bare metal:** `sudo systemctl restart wings`
- **Docker Compose:** From the Compose directory, run `docker compose up -d wings` if you changed `volumes`, or `docker compose restart wings` for a `config.yml` change alone.
- **Standalone Docker:** `docker restart <container-name>` for a config change. If you added a bind mount, recreate the container with the new mount.

### 2. Create the Panel mount — once per node

Import [the Shared egg](egg-arma3-shared.json) once under **Admin → Nests**. Go to **Admin → Mounts → Create New**:

| Field | Value |
| --- | --- |
| Name | `Arma 3 Workshop - Node 1` |
| Source | `/mnt/steam/workshop` |
| Target | `/home/container/Steam/steamapps/workshop` |
| Read Only | `False` |
| User Mountable | `False` |

**Save the mount, then complete both assignments** under **Admin → Mounts → Arma 3 Workshop - Node 1**:

1. Under **Eggs**, select the imported **Arma 3 (Shared Workshop)** egg and add it.
2. Under **Nodes**, select your Wings node and add it.
3. Confirm both the egg and the node appear in their respective lists. You still need to attach the mount to each server below.

### 3. Install and attach — repeat for every server

1. Create the server on Node 1 with the Shared egg, [unique UDP ports](#ports-and-rcon) and [Steam credentials](#steam-account). Disable automatic startup after installation.
2. Use `ghcr.io/pjhq/pterodactyl_arma3:shared`. If [built locally](#build-and-test), select `~ghcr.io/pjhq/pterodactyl_arma3:shared`.
3. After installation, open **Admin → Servers → your server → Mounts**. Click **+** beside `Arma 3 Workshop - Node 1` and confirm **Mounted**.
4. Set [your mods](#mods) and start the server. Every server needs the same writable mount, even with downloads disabled.

The egg hides `Steam/`, `steamapps/`, `steamcmd/`, `.steam/` and the `mods` link from the Panel file manager and SFTP. Processes inside the container still have access.

### 4. Verify sharing and locking

Example: set `MODIFICATIONS=450814997` (CBA_A3) on three servers. Each server's `mods/` link points to the same directory:

```text
Server A (UPDATE_MODS=1) ─┐
Server B (UPDATE_MODS=0) ─┼─→ /mnt/steam/workshop/content/107410/
Server C (UPDATE_MODS=0) ─┘   └── 450814997/  (CBA_A3)
```

Start A first. While A holds the lock, start B and C. Their consoles should show `Waiting for shared update lock...`, then `Lock acquired.` one at a time. All three should launch with `-mod=mods/450814997;` using one copy of CBA.

### Steam account

Set `STEAM_USER` and `STEAM_PASS` before installation. Use a dedicated Steam account that can sign in without an interactive Steam Guard challenge. Keep both fields hidden and administrator-controlled. Anyone with access to the server environment may be able to read them.

The dedicated server installer uses a real account. The account needs to own Arma 3 for automatic Workshop downloads. To use only local mods or a cache populated by another server, set `UPDATE_MODS=0`.

## Mods

Use semicolon-separated entries. `450814997`, `@450814997` and `mods/450814997` select the same Workshop item. Use folder names such as `@custom` for uploaded mods or `vn` for installed Creator DLC.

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

The console shows the current Workshop ID and Steam's reported download rate. After 90 seconds without a report, a waiting message confirms SteamCMD is still running. It doesn't guarantee data is transferring.

**Large downloads can continue after SteamCMD reports a five-minute command timeout.** Leave the server running. The updater keeps the same SteamCMD session and shared lock open, checks `workshop_status` every 15 seconds and shows percentages when Steam provides byte counts. It waits for a fresh success record for that item, installed status and files in `content/` before requesting the next item. Stopping the server can discard partial downloads.

Five minutes without observed progress or two hours on one item ends the attempt. Recoverable failures retry from the first unconfirmed item. Account, subscription and disk errors stop startup immediately. A command timeout alone doesn't consume a retry.

The two automatic update switches are independent. Both default to `1`. When both are enabled, startup checks the dedicated server (`233780`), then checks all selected Workshop items (`107410`) in a separate SteamCMD session. Steam keeps its download state in `appworkshop_107410.acf` inside the shared mount.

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
| `PERSISTENT` | `1` | Keeps supported missions running after players leave. To start a mission automatically, also add `-autoInit` to `STARTUP_PARAMS`. |
| `VERIFY_SIGNATURES` | `2` | Leave at `2` to check client mods against the server's signing keys. `0` disables verification, allowing anyone who can join to load any mod, including unsigned or unapproved mods. `1` is rejected. |
| `BATTLEYE` | `0` | Disabled by default. Set to `1` to enable BattlEye anti-cheat and support for BattlEye RCON. |
| `DISABLE_VON` | `0` | Allow in-game voice chat. Set to `1` to disable it. |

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
| Missing or unwritable mount | Check the server's mount assignment, exact target and write permissions for the Wings runtime UID/GID. A directory alone fails the mount check. |
| Startup waits before updating | Another server may hold `.update.lock`. Check its console before intervening. |
| SteamCMD did not confirm an update | Check the server console for login, game ownership or disk space errors. Node admins can also read `steamcmd/steamcmd.log` in the server volume. |
| Missing or empty Workshop item | Verify the ID and populate the cache with downloads enabled. Include optional items in this check. |
| Filename or key conflict | Compare the reported files before changing them. Startup stops if lowercasing would overwrite another path or two different keys share a filename. |

## Build and test

The [runtime image](docker/Dockerfile) uses Debian 13 (`trixie-slim`) on `linux/amd64`, with i386 libraries for SteamCMD and 32-bit Arma. The [Workshop session helper](docker/workshop.py) uses the image's minimal Python 3 runtime. The egg runs installation separately in `ghcr.io/pterodactyl/installers:debian_bookworm`.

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
