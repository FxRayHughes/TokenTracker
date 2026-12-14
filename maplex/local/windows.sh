#!/usr/bin/env bash
# Build both Windows assets on macOS using Linux .NET and Wine containers.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=${1:?patched checkout}; out=${2:?asset directory}; version=${3:?release version}
[[ $root = /* && $out = /* && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
cd "$root"
node "$here/../verify-versions.cjs" . "$(node -p 'require("./package.json").version')" "$version"
win=$PWD/TokenTrackerWin
cache=$PWD/.win-cache
mkdir -p "$cache" "$out"
# Never reuse a publish tree: dotnet publish does not clear obsolete files.
stage=$(mktemp -d "$cache/stage.XXXXXXXX")
pub=$stage/publish
mkdir -p "$pub"
npm ci --prefix dashboard --no-audit --no-fund
VITE_INSFORGE_BASE_URL=https://insforge.maplex.top \
VITE_INSFORGE_ANON_KEY=anon_ccd53a08643fee52b46be47046ce44c69d0cd34b \
TOKENTRACKER_BUILD_PET=1 npm run dashboard:build

docker run --rm -v "$win:/src" -v "$cache:/cache" -e NUGET_PACKAGES=/cache/nuget -w /src \
  mcr.microsoft.com/dotnet/sdk:8.0 dotnet publish TokenTrackerWin.csproj -p:EnableWindowsTargeting=true \
  -c Release -r win-x64 --self-contained true -o "/cache/${stage##*/}/publish"
nodever=$(awk -F"'" '/^\$ExpectedNodeVersion = /{print $2}' "$win/scripts/bundle-node.ps1")
[[ $nodever =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
archive=node-v$nodever-win-x64.zip
(
  cd "$cache"
  curl -fsSL --retry 3 -o SHASUMS256.txt "https://nodejs.org/dist/v$nodever/SHASUMS256.txt"
  check() { awk -v name="$archive" '$2==name' SHASUMS256.txt | shasum -a 256 -c -; }
  if ! [[ -s $archive ]] || ! check; then
    curl -fsSL --retry 3 -O "https://nodejs.org/dist/v$nodever/$archive"
    check
  fi
)
embed=$pub/EmbeddedServer
tt=$embed/tokentracker
mkdir -p "$tt/bin" "$tt/dashboard"
unzip -p "$cache/$archive" "${archive%.zip}/node.exe" > "$embed/node.exe"
cp bin/tracker.js "$tt/bin/"
cp -R src package.json package-lock.json "$tt/"
cp -R dashboard/dist "$tt/dashboard/"
npm ci --prefix "$tt" --omit=dev --omit=optional --ignore-scripts --no-bin-links --os=win32 --cpu=x64 --no-audit --no-fund
node scripts/trim-embedded-deps.cjs "$tt/node_modules"
for f in "$pub/TokenTracker.exe" "$pub/WebView2Loader.dll" "$embed/node.exe" "$tt/bin/tracker.js" "$tt/dashboard/dist/"{index,quota,pet}.html; do
  [[ -s $f ]] || { echo "Missing $f" >&2; exit 1; }
done
cp -R "$win/installer" "$win/assets" "$stage/"
(cd "$pub" && zip -q -r "$stage/TokenTracker-win-x64.zip" .)
unzip -tq "$stage/TokenTracker-win-x64.zip"
cp "$stage/TokenTracker-win-x64.zip" "$out/"
bash "$here/windows-inno.sh" "$stage" "$out" "$version" "$nodever"
