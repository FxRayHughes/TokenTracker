ARG BASE=rust:slim-bookworm
FROM ${BASE}
ARG MIRROR=deb.debian.org
RUN set -eux; \
    sed -i "s|http://deb.debian.org|https://$MIRROR|g" /etc/apt/sources.list.d/debian.sources; \
    apt-get -o Acquire::Retries=3 update; \
    DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
    ca-certificates curl git xz-utils python3 build-essential file patchelf squashfs-tools \
    libwebkit2gtk-4.1-dev libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev \
    pkg-config desktop-file-utils fuse3 rpm cpio wget unzip libssl-dev
ARG NODE=20.20.2
RUN set -eux; tarball="node-v$NODE-linux-x64.tar.xz"; \
    curl -fsSL --retry 4 "https://nodejs.org/dist/v$NODE/$tarball" -o "$tarball"; \
    curl -fsSL --retry 4 "https://nodejs.org/dist/v$NODE/SHASUMS256.txt" -o SHASUMS256.txt; \
    grep " $tarball$" SHASUMS256.txt | sha256sum -c -; \
    tar -xJf "$tarball" --strip-components=1 -C /usr/local; node -v
ENV APPIMAGE_EXTRACT_AND_RUN=1 NO_STRIP=1 CI=true npm_config_audit=false npm_config_fund=false
