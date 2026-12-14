#!/usr/bin/env bash
# Runs only in the disposable amd64 build container from linux.sh.
set -euo pipefail
version=$1
[[ $(uname -m) == x86_64 && $CARGO_TARGET_DIR == /target && -f /input/package.json ]]
mkdir /work
cd /work
tar -C /input --exclude=.git --exclude=node_modules --exclude=target --exclude=EmbeddedServer -cf - . | tar -xf -
node /verify-versions.cjs . "$(node -p 'require("./package.json").version')" "$version"
# Retain only Cargo's compilation cache: never pick a previous release's artifacts.
if [[ -d /target/release/bundle ]]; then
  [[ $(realpath /target/release/bundle) == /target/release/bundle ]]
  rm -rf -- /target/release/bundle
fi
npm ci
npm ci --prefix dashboard
TOKENTRACKER_BUILD_PET=1 VITE_INSFORGE_BASE_URL=https://insforge.maplex.top \
  VITE_INSFORGE_ANON_KEY=anon_ccd53a08643fee52b46be47046ce44c69d0cd34b npm run dashboard:build
npm ci --prefix TokenTrackerLinux
npm --prefix TokenTrackerLinux run bundle:node
npm --prefix TokenTrackerLinux run build
shopt -s nullglob
verify() {
  local ext=$1; shift
  [[ $# == 1 ]] || { echo "Expected one $ext package; got $#" >&2; exit 1; }
  local pkg=$1 tree=/tmp/$ext
  mkdir "$tree"
  case $ext in
    AppImage) (cd "$tree" && "$pkg" --appimage-extract >/dev/null); tree+=/squashfs-root ;;
    deb) dpkg-deb -x "$pkg" "$tree" ;;
    rpm)
      rpm -K "$pkg"
      [[ $(rpm -qp --qf '%{ARCH}' "$pkg") == x86_64 ]]
      # Some rpm2cpio builds return 1 at the trailer even after cpio has
      # extracted all files. Check the actual manifest and cpio status.
      (cd "$tree"; set +o pipefail; rpm2cpio "$pkg" | cpio -idm --quiet)
      rpm -qpl "$pkg" | while IFS= read -r entry; do [[ -e $tree$entry ]]; done
      ;;
  esac
  local bin="$tree/usr/bin/tokentracker-linux" node required desktop
  [[ -x $bin ]]; file "$bin" | grep -F 'x86-64'
  node=$(find "$tree/usr/lib" -type f -path '*/EmbeddedServer/node' -print -quit)
  [[ -x $node && $("$node" -p process.arch) == x64 ]]
  for required in bin/tracker.js package.json dashboard/dist/index.html dashboard/dist/pet.html; do
    [[ -s ${node%/*}/tokentracker/$required ]]
  done
  if [[ $ext != AppImage ]]; then
    for required in metadata.json extension.js stylesheet.css; do
      [[ -s $tree/usr/share/gnome-shell/extensions/tokentracker@tokentracker.cc/$required ]]
    done
    desktop="$tree/usr/share/applications/TokenTracker.desktop"
    grep -Fxq 'MimeType=x-scheme-handler/tokentracker;' "$desktop"
    grep -Fxq 'Exec=tokentracker-linux %u' "$desktop"
  fi
  cp "$pkg" "/work/TokenTracker-linux-x86_64.$ext"
}
verify AppImage /target/release/bundle/appimage/*.AppImage
verify deb /target/release/bundle/deb/*.deb
verify rpm /target/release/bundle/rpm/*.rpm
sha256sum TokenTracker-linux-x86_64.*
cp TokenTracker-linux-x86_64.* /output/
