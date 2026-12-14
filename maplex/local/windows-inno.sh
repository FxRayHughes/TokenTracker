#!/usr/bin/env bash
# x64 Inno Setup runs in isolated Wine, including on Apple Silicon Docker.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
stage=${1:?stage}; out=${2:?output}; version=${3:?version}; nodever=${4:?Node version}
ctx=${stage%/*}/iscc
mkdir -p "$ctx"
(
  cd "$ctx"
  if ! [[ -f i386.deb ]]; then
    curl -fsSL --retry 3 -o i386.deb "https://${DEBIAN_MIRROR:-deb.debian.org}/debian/pool/main/w/wine/libwine_8.0~repack-4_i386.deb"
  fi
  check() { echo '8a5a6711c3766a6e5fb74f280ba0e3551e719ce94538d901fdbd1f8f9920b3f0  inno.exe' | shasum -a 256 -c -; }
  if ! [[ -f inno.exe ]] || ! check; then
    curl -fsSL --retry 3 -o inno.exe https://github.com/jrsoftware/issrc/releases/download/is-7_1_1/innosetup-7.1.1-x64.exe
    check
  fi
  docker build --platform linux/amd64 --build-arg DEBIAN_MIRROR="${DEBIAN_MIRROR:-deb.debian.org}" \
    -f "$here/windows-inno.Dockerfile" -t maplex-iscc:7.1.1 .
)
docker run --rm --platform linux/amd64 --network none -v "$stage:/work" -e NODEVER="$nodever" -e VERSION="$version" \
  maplex-iscc:7.1.1 sh -ec '
    Xvfb :77 >/dev/null 2>&1 &
    /usr/lib/wine/wine64 publish/EmbeddedServer/node.exe -e "process.exit(process.versions.node===process.env.NODEVER?0:1)"
    # Inno 7 defaults to an x86 bootstrapper. Match the win-x64 payload.
    sed "/^\[Setup\]/a SetupArchitecture=x64" installer/TokenTracker.iss > installer/TokenTracker-x64.iss
    /usr/lib/wine/wine64 C:\\Inno\\ISCC.exe /Q "/DMyAppVersion=$VERSION" installer\\TokenTracker-x64.iss
    wineserver -w
    /usr/lib/wine/wine64 "installer/Output/TokenTracker-Setup-v$VERSION.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /DIR=C:\\Smoke
    for f in TokenTracker.exe TokenTracker.dll WebView2Loader.dll EmbeddedServer/node.exe EmbeddedServer/tokentracker/bin/tracker.js EmbeddedServer/tokentracker/dashboard/dist/index.html EmbeddedServer/tokentracker/dashboard/dist/pet.html EmbeddedServer/tokentracker/dashboard/dist/quota.html; do
      cmp "/opt/wine/drive_c/Smoke/$f" "publish/$f"
    done
  '
setup=$stage/installer/Output/TokenTracker-Setup-v$version.exe
[[ -s $setup ]]
cp "$setup" "$out/TokenTracker-Setup.exe"
file "$out/TokenTracker-Setup.exe"
