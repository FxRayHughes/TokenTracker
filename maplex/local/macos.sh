#!/usr/bin/env bash
# Build from a dedicated, already patched macOS checkout. No global installs or Finder automation.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
src=$(cd "${1:?patched checkout}" && pwd -P)
mkdir -p "${2:?output directory}"
out=$(cd "$2" && pwd -P)
version=${3:?release version}
cd "$src"
node "$here/../verify-versions.cjs" . "$(node -p 'require("./package.json").version')" "$version"
xcodebuild -version
export CI=true
export VITE_INSFORGE_BASE_URL=https://insforge.maplex.top
export VITE_INSFORGE_ANON_KEY=anon_ccd53a08643fee52b46be47046ce44c69d0cd34b
npm ci --prefix dashboard --no-audit --no-fund
npm run dashboard:build
tools="$src/TokenTrackerBar/build/tools"
mkdir -p "$tools"
fetch() {
  local url=$1 digest=$2 file="$tools/${1##*/}"
  if [[ ! -f $file ]] || [[ $(shasum -a 256 "$file" | cut -d' ' -f1) != "$digest" ]]; then
    curl --retry 3 -fLsS "$url" -o "$file"
  fi
  printf '%s  %s\n' "$digest" "$file" | shasum -a 256 -c -
}
fetch https://nodejs.org/dist/v22.22.2/node-v22.22.2-darwin-arm64.tar.gz db4b275b83736df67533529a18cc55de2549a8329ace6c7bcc68f8d22d3c9000
fetch https://nodejs.org/dist/v22.22.2/node-v22.22.2-darwin-x64.tar.gz 12a6abb9c2902cf48a21120da13f87fde1ed1b71a13330712949e8db818708ba
NODE_CACHE_DIR="$tools" bash TokenTrackerBar/scripts/bundle-node.sh
cd TokenTrackerBar
# Use a verified Homebrew bottle on Apple Silicon; never mutate a global installation.
if [[ $(uname -m) == arm64 ]]; then
  digest=8ddb4a526bcecce56489d315d8931a2cfa90c70fb9770ff553ce12411b665036
  if [[ ! -f $tools/xcodegen.tgz ]]; then
    curl --retry 3 -fsSL -H 'Authorization: Bearer QQ==' "https://ghcr.io/v2/homebrew/core/xcodegen/blobs/sha256:$digest" -o "$tools/xcodegen.tgz"
  fi
  printf '%s  %s\n' "$digest" "$tools/xcodegen.tgz" | shasum -a 256 -c -
  tar -xzf "$tools/xcodegen.tgz" -C "$tools"
  "$tools/xcodegen/2.49.1/bin/xcodegen" generate
else
  xcodegen generate
fi
ruby scripts/patch-pbxproj-icon.rb
xcodebuild -quiet -scheme TokenTrackerBar -configuration Release -derivedDataPath build/DerivedData \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -solver-expression-time-threshold=120' clean build
app="$PWD/build/DerivedData/Build/Products/Release/TokenTracker.app"
widget="$app/Contents/PlugIns/TokenTrackerWidget.appex"
server="$app/Contents/Resources/EmbeddedServer"
for binary in "$app/Contents/MacOS/TokenTracker" "$widget/Contents/MacOS/TokenTrackerWidget" "$server/node"; do
  lipo -info "$binary"
  archs=" $(lipo -archs "$binary") "
  [[ $archs == *' arm64 '* && $archs == *' x86_64 '* ]]
done
[[ $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") == "$version" ]]
[[ -f "$server/tokentracker/dashboard/dist/index.html" ]]
python3 - "$server" <<'PY'
from pathlib import Path
import subprocess, sys
for p in Path(sys.argv[1]).rglob('*'):
    if p.is_file() and not p.is_symlink() and (p.name == 'node' or p.suffix in ('.dylib', '.so', '.node')):
        subprocess.run(['codesign','--force','--timestamp=none','--sign','-',str(p)],check=True)
PY
codesign --force --timestamp=none --entitlements TokenTrackerWidget/TokenTrackerWidget.entitlements --sign - "$widget"
codesign --force --timestamp=none --entitlements TokenTrackerBar/TokenTrackerBar.entitlements --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
[[ $(codesign -d --entitlements - --xml "$widget" | plutil -extract 'com\.apple\.security\.app-sandbox' raw -) == true ]]
# Write the background and icon positions directly to .DS_Store, never opening Finder.
[[ -x "$tools/dmg/bin/python" ]] || /usr/bin/python3 -m venv "$tools/dmg"
"$tools/dmg/bin/python" -m pip install --disable-pip-version-check dmgbuild==1.6.5 ds_store==1.3.1 mac_alias==2.2.2
image="$PWD/build/TokenTrackerBar.dmg"
"$tools/dmg/bin/python" - "$image" "$app" "$PWD/scripts/dmg-background.png" <<'PY'
import dmgbuild,sys
dmgbuild.build_dmg(sys.argv[1], 'TokenTracker', settings={
    'format':'ULMO', 'files':[sys.argv[2]], 'symlinks':{'Applications':'/Applications'},
    'background':sys.argv[3], 'window_rect':((200,120),(660,400)), 'icon_size':128,
    'icon_locations':{'TokenTracker.app':(170,180),'Applications':(490,180)},
})
PY
hdiutil verify "$image"
mount=$(mktemp -d)
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image"
trap 'hdiutil detach "$mount"' EXIT
codesign --verify --deep --strict --verbose=2 "$mount/TokenTracker.app"
[[ $(readlink "$mount/Applications") == /Applications && -f "$mount/.DS_Store" ]]
hdiutil detach "$mount"
trap - EXIT
cp "$image" "$out/TokenTrackerBar.dmg"
shasum -a 256 "$out/TokenTrackerBar.dmg"
