FROM        debian:trixie-slim

LABEL       author="nobodyshome" maintainer="contact@nobodyshome.uk"

LABEL       org.opencontainers.image.title="Arma 3 (Shared Workshop)"
LABEL       org.opencontainers.image.authors="nobodyshome <contact@nobodyshome.uk>"
LABEL       org.opencontainers.image.source="https://github.com/pjhq/pterodactyl_arma3"
LABEL       org.opencontainers.image.licenses=MIT

## SteamCMD and the 32-bit Arma binary need i386 libraries on amd64.
ARG         DEBIAN_FRONTEND=noninteractive
RUN         test "$(dpkg --print-architecture)" = amd64 \
            && dpkg --add-architecture i386 \
            && apt-get update \
            && apt-get upgrade -y \
            && apt-get install -y --no-install-recommends \
                curl \
                tzdata \
                locales \
                iproute2 \
                net-tools \
                gettext-base \
                ca-certificates \
                jq \
                util-linux \
                libssl3t64 \
                lib32gcc-s1 \
                libsdl2-2.0-0 \
                libsdl2-2.0-0:i386 \
                libstdc++6 \
                libstdc++6:i386 \
                lib32stdc++6 \
                libnss-wrapper \
                libnss-wrapper:i386 \
                libtbb12 \
                libtbb12:i386 \
                libtbbmalloc2 \
                libtbbmalloc2:i386 \
                tini \
            && test -x /sbin/ifconfig \
            && rm -rf /var/lib/apt/lists/*

## Configure locale
RUN         sed -i 's/^# en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen \
            && locale-gen
ENV         LANG=en_US.UTF-8

## Prepare NSS Wrapper for the entrypoint as a workaround for Arma 3 requiring a valid UID
ADD         passwd.template /passwd.template

## Setup user and working directory
RUN         useradd -m -d /home/container -s /bin/bash container
USER        container
ENV         USER=container HOME=/home/container
WORKDIR     /home/container

## Install the shared Workshop entrypoint
COPY        --chown=container:container ./entrypoint.sh ./workshop.sh ./workshop-state.sh ./workshop-session.sh ./steam-versions.sh /
RUN         chmod +x /entrypoint.sh && command -v flock && command -v mountpoint

## Start with Tini to pass future stop signals correctly
STOPSIGNAL  SIGINT
ENTRYPOINT  ["/usr/bin/tini", "-g", "--"]
CMD         ["/entrypoint.sh"]
