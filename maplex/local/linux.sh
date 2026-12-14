#!/usr/bin/env bash
# bash maplex/local/linux.sh /absolute/patched-checkout /absolute/output X.Y.Z
set -euo pipefail
src=${1:?patched checkout required}; out=${2:?output directory required}; version=${3:?release version required}
[[ $src == /* && $out == /* && -f $src/TokenTrackerLinux/src-tauri/Cargo.lock && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || exit 2
here=$(cd "$(dirname "$0")" && pwd -P)
mkdir -p "$out"
# Version the toolchain separately from the disposable checkout. A cached
# image works without registry access, even when using a different mirror.
image="maplex-linux:bookworm-$(shasum -a 256 "$here/linux.Dockerfile" | cut -c1-12)"
if [[ ${MAPLEX_REBUILD_LINUX_IMAGE:-0} == 1 ]] || ! docker image inspect "$image" >/dev/null 2>&1; then
  docker build --platform linux/amd64 --build-arg BASE="${MAPLEX_RUST_IMAGE:-rust:slim-bookworm}" \
    --build-arg MIRROR="${MAPLEX_DEBIAN_MIRROR:-deb.debian.org}" -t "$image" -f "$here/linux.Dockerfile" "$here"
fi
docker run --rm --platform linux/amd64 -v "$src:/input:ro" -v "$out:/output" \
  -v "$here/../verify-versions.cjs:/verify-versions.cjs:ro" -v "$here/linux-build.sh:/linux-build.sh:ro" \
  -v tt-maplex-cargo-registry:/usr/local/cargo/registry -v tt-maplex-linux-target:/target \
  -v tt-maplex-linux-npm:/root/.npm -v tt-maplex-linux-tauri:/root/.cache/tauri \
  -e CARGO_BUILD_JOBS="${MAPLEX_LINUX_JOBS:-5}" -e CARGO_HTTP_MULTIPLEXING=false \
  -e CARGO_TARGET_DIR=/target -e CARGO_HTTP_TIMEOUT=90 "$image" bash /linux-build.sh "$version"
