# TokenTracker — maplex self-hosted builds

This branch (`maplex`, the default branch of this fork) contains **no TokenTracker source**.
It is a patch series (`maplex/patches/*.patch`, Spigot/Paper style) that every release applies on top of an upstream tag with `git am -3`.

| Item | Value |
| --- | --- |
| Backend (InsForge) | https://insforge.maplex.top |
| Dashboard / login callback | https://tokentracker.maplex.top |
| Client auto-update source | GitHub Releases of `FxRayHughes/TokenTracker` |
| Upstream | `xiufengsun/TokenTracker` (only read from, never auto-installed) |

## What the patches change

- CLI and embedded server:
  - The default backend, anon key and dashboard URL point to maplex.
  - Edge functions go through `<backend>/functions/<slug>`.
  - Configs pinned to the official backend fall back to maplex.
- Dashboard (web and the copy embedded in every desktop app):
  - The same defaults apply.
  - PostHog analytics is disabled.
  - Official-only paid and public-profile features are disabled.
  - Download, release and star links point to this fork.
- Auto-updaters:
  - macOS `UpdateChecker.swift` and Windows `UpdateReleaseClient.cs` read this fork's releases.
  - Linux has no auto-updater upstream.
- Leaderboard extras, each switchable in Settings → 官方排行榜:
  - An official (tokentracker.cc) leaderboard tab, read-only.
  - Your own Maplex totals inserted into it as a local preview.
  - "Preview as": me, a guest or any user id, without switching the app account.
  - The server-side relay that uploads your summed Maplex usage to an official account (`maplex/server`).
- GitHub tokens: `gh*_` tokens are treated as opaque, so the new stateless JWT format (`ghs_…`, two dots, ~520 chars) is accepted.
- UI copy (`maplex/copy/`): our copy.csv rows and zh/zh-TW strings are appended by `maplex/finalize.cjs` instead of a patch, because upstream appends to those files every release and a patch hunk at their end conflicts each time. It fails if upstream starts defining one of our keys differently.
- Safety net (`maplex/finalize.cjs`): fails if any shipped source still references the official backend.

Backend URL, anon key and dashboard URL are written directly in patch 0001.

## Working on the patches

```sh
maplex/rebuild-patches.sh v1.4.9          # worktree ../../tt-1.4.9, git am -3 the series, re-export
# on conflict: fix in the worktree, git add, git am --continue, re-run the same command
# to change a patch: commit (or --fixup + rebase -i --autosquash) in the worktree, then
maplex/rebuild-patches.sh v1.4.9 --export-only
```

`rerere` is enabled in the worktree, so a resolved conflict replays on the next upstream bump. Commit the updated `patches/` and push.

## How releases happen

The maintainer runs builds locally. There is no scheduled workflow or GitHub Actions dependency. GitHub still hosts the sources and Releases used by installed clients. Use Python 3.10+, Git, Node.js, npm and an authenticated `gh` on the build Mac. See the platform scripts in `maplex/local/` for native and container requirements.

- macOS: full Xcode with the macOS SDK, Ruby and Python with `venv`. The builder checks both Intel and Apple Silicon slices and verifies the signed app inside the disk image.
- Windows: Docker with amd64 emulation, the .NET SDK image and Wine/Inno Setup. Linux: Docker with amd64 emulation, Rust and WebKitGTK. Keep the container engine running and allow enough free disk for the toolchains and Cargo cache.
- A matching upstream checkout under `.work/tt-*` can supply local Git objects; the commit is checked against GitHub. To test publication without uploading anything, run `python3 -B maplex/local/test_release.py`.

```sh
python3 maplex/local/release.py check
# Review the upstream delta, test the patches and write maplex/notes/1.5.53.md.
# Commit those changes and push the clean maplex branch before publishing.
python3 maplex/local/release.py build 1.5.53
python3 maplex/local/release.py verify 1.5.53
# Inspect .work/releases/1.5.53/notes.md and SHA256SUMS before publishing.
python3 maplex/local/release.py publish 1.5.53
```

`build --platform macos|windows|linux` runs just one builder. Each gets its own fresh checkout of the pinned upstream tag. Outputs and per-platform source/checksum receipts live under `.work/releases/<version>/`. Move a failed platform directory aside before rebuilding it. Use `--out <path>` consistently to select another output root. Never mix receipts from different commits.

Only `publish` changes GitHub. It requires a newer version and six verified packages: universal ad-hoc signed DMG, Windows x64 installer and ZIP, and Linux x86_64 AppImage, deb and rpm. It pins the tag to the overlay commit, uploads to a draft and checks GitHub's upload status, size and SHA-256 against all seven local assets including `SHA256SUMS`. It publishes with the reviewed notes without downloading the files again. Rerun after a network interruption to resume a matching draft. A conflicting asset, mismatched tag, orphan tag or existing public release stops publication; inspect it rather than moving a tag or overwriting a published asset.

### maplex sub-releases (client-only fixes between upstream versions)

When the overlay changes but upstream has not released, publish **`vX.Y.Z.N`** on top of upstream `vX.Y.Z`:

```sh
python3 maplex/local/release.py build 1.4.5.1
python3 maplex/local/release.py verify 1.4.5.1
python3 maplex/local/release.py publish 1.4.5.1
```

- Only the versions the updaters compare get the 4th part: macOS `MARKETING_VERSION`, Windows `<Version>`, and the dashboard's displayed version. npm and Linux keep `X.Y.Z` because those only accept semver.
- `1.4.5` < `1.4.5.1` < `1.4.6`. Installed apps update to the sub-release, and upstream's next version still updates everyone normally.
- `check` reports upstream and fork versions without triggering any build.
- Never rebuild an already published version: clients never re-download the same version number.
- `maplex/verify-versions.cjs` enforces this split.

If a patch stops applying after an upstream change, run `maplex/rebuild-patches.sh <new tag>`, resolve, push the re-exported patches, and re-run.

## Server side

See [`maplex/server/README.md`](maplex/server/README.md): SQL shims, the official-leaderboard bridge, the deploy script and the InsForge override.

## Server dashboard

```bash
git clone --depth 1 -b v1.5.6 https://github.com/xiufengsun/TokenTracker && cd TokenTracker
bash /path/to/maplex/apply-patches.sh . && npm ci --prefix dashboard
VITE_INSFORGE_BASE_URL=https://insforge.maplex.top VITE_INSFORGE_ANON_KEY=anon_ccd53a08643fee52b46be47046ce44c69d0cd34b npm run dashboard:build
# upload dashboard/dist/* to /opt/1panel/www/sites/tokentracker.maplex.top/index/
```
