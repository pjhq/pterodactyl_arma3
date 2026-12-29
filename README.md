# Arma 3 for Pterodactyl

Shared Workshop lets multiple Arma 3 servers on one Wings node use a single copy of each Steam Workshop mod. Each server keeps its own mod list, missions, profiles and signing keys.

**[Read the Shared Workshop guide](shared/README.md)** · [Pterodactyl egg](shared/egg-arma3-shared.json) · [GitHub Packages](https://github.com/pjhq/pterodactyl_arma3/pkgs/container/pterodactyl_arma3)

## Documentation

- **Install:** [Quick start and mount setup](shared/README.md#quick-start) · [Steam account](shared/README.md#steam-account)
- **Configure:** [Mods and presets](shared/README.md#mods) · [Server settings](shared/README.md#server-settings) · [Ports and RCON](shared/README.md#ports-and-rcon)
- **Maintain:** [Updates and coordinated restarts](shared/README.md#updates) · [Troubleshooting](shared/README.md#troubleshooting)
- **Develop:** [Build and test](shared/README.md#build-and-test) · [Publishing](shared/README.md#publishing)

> Share the writable Workshop directory only between trusted servers. Updates can change files that running servers are using.

## Repository files

[Docker image and scripts](shared/docker/) · [Default configurations](config/) · [Offline tests](shared/tests/)
