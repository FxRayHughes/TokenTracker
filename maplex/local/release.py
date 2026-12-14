#!/usr/bin/env python3
"""Local release driver. Builds never publish; only `publish` can make a draft live."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[2]
LOCAL = ROOT / 'maplex/local'
FORK = 'FxRayHughes/TokenTracker'
UPSTREAM = 'xiufengsun/TokenTracker'
PACKAGES = {
    'macos': ['TokenTrackerBar.dmg'],
    'windows': ['TokenTracker-Setup.exe', 'TokenTracker-win-x64.zip'],
    'linux': ['TokenTracker-linux-x86_64.' + ext for ext in ('AppImage', 'deb', 'rpm')],
}


def check(ok, message):
    if not ok:
        raise SystemExit(message)


def read(*cmd):
    return sp.check_output(cmd, text=True, cwd=ROOT).strip()


def run(*cmd, **kwargs):
    sp.run(cmd, cwd=ROOT, check=True, **kwargs)


def version_tuple(version):
    check(re.fullmatch(r'\d+\.\d+\.\d+(?:\.[1-9]\d*)?', version), 'Expected X.Y.Z or X.Y.Z.N')
    return tuple(map(int, version.split('.')))


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def hashes(folder, platform):
    result = {}
    for name in PACKAGES[platform]:
        path = folder / name
        check(path.is_file() and not path.is_symlink() and path.stat().st_size > 1024**2,
              f'Missing or truncated package: {path}')
        result[name] = digest(path)
    return result


def record(folder, platform, identity):
    receipt = dict(identity, files=hashes(folder, platform))
    (folder / 'build.json').write_text(json.dumps(receipt, indent=2) + '\n')


def build(out, platform, identity):
    folder = out / platform
    folder.mkdir(parents=True, exist_ok=True)
    check(not any(folder.iterdir()), f'Use a fresh output directory: {folder}')
    with tempfile.TemporaryDirectory(prefix='src-', dir=out) as tmp:
        src = Path(tmp)
        run('git', 'init', '-q', src)
        # Reuse a local tag only if it matches the upstream commit resolved by gh.
        tag = f"refs/tags/v{identity['base']}"
        source = f'https://github.com/{UPSTREAM}.git'
        for cache in (ROOT / '.work').glob('tt-*'):
            if not (cache / '.git').exists():
                continue
            rev = sp.run(['git', '-C', cache, 'rev-parse', '-q', '--verify', tag + '^{commit}'],
                         text=True, stdout=sp.PIPE)
            if rev.returncode == 0 and rev.stdout.strip() == identity['upstream']:
                source = str(cache)
                break
        run('git', '-C', src, 'fetch', '--depth=1', source, tag)
        run('git', '-C', src, 'checkout', '-q', '--detach', 'FETCH_HEAD')
        check(read('git', '-C', src, 'rev-parse', 'HEAD') == identity['upstream'], 'Upstream tag moved')
        run('bash', ROOT / 'maplex/apply-patches.sh', src,
            env=dict(os.environ, MAPLEX_RELEASE_VERSION=identity['version']))
        run('node', ROOT / 'maplex/verify-versions.cjs', src, identity['base'], identity['version'])
        run('bash', LOCAL / (platform + '.sh'), src, folder, identity['version'])
        record(folder, platform, identity)


def prepare(out, identity, highlights):
    files = {}
    for platform in PACKAGES:
        folder = out / platform
        receipt = folder / 'build.json'
        check(receipt.is_file(), f'No verified {platform} build in {folder}')
        actual = hashes(folder, platform)
        check(json.loads(receipt.read_text()) == dict(identity, files=actual),
              f'{platform}: mismatched source, version or checksum')
        files.update({name: folder / name for name in actual})
    sums = ''.join(f'{digest(files[name])}  {name}\n' for name in sorted(files))
    (out / 'SHA256SUMS').write_text(sums)
    body = f"""TokenTracker v{identity['version']} — maplex 自托管版

{highlights.strip()}

## 构建信息

- 上游：[v{identity['base']}](https://github.com/{UPSTREAM}/releases/tag/v{identity['base']}) (`{identity['upstream'][:12]}`)
- maplex：[`{identity['overlay'][:12]}`](https://github.com/{FORK}/commit/{identity['overlay']}) · [网页版](https://tokentracker.maplex.top) · 默认后端 https://insforge.maplex.top
- macOS 使用临时签名，未经 Apple 公证；Windows 安装包未签名。请从本发布页下载并核对 SHA-256。

<!-- sha256sums -->
### SHA-256 checksums

```
{sums}```
"""
    (out / 'notes.md').write_text(body)
    files['SHA256SUMS'] = out / 'SHA256SUMS'
    return files


def latest(repo):
    return read('gh', 'api', f'repos/{repo}/releases/latest', '--jq', '.tag_name').removeprefix('v')


def publish(out, identity, files):
    version = identity['version']
    tag = 'v' + version
    sha = identity['overlay']
    check(version_tuple(version) > version_tuple(latest(FORK)), 'Not newer than the current release')
    check(read('gh', 'api', f'repos/{FORK}/commits/maplex', '--jq', '.sha') == sha,
          'Push the exact maplex commit before publishing')
    refs = [ref for ref in json.loads(read('gh', 'api', f'repos/{FORK}/git/matching-refs/tags/{tag}'))
            if ref['ref'] == 'refs/tags/' + tag]
    args = ['--repo', FORK]
    if not refs:
        run('gh', 'api', '-X', 'POST', f'repos/{FORK}/git/refs', '-f', 'ref=refs/tags/' + tag, '-f', 'sha=' + sha)
        run('gh', 'release', 'create', tag, *args, '--verify-tag', '--draft', '--title', tag,
            '--notes-file', out / 'notes.md')
    else:
        check(refs[0]['object']['sha'] == sha, 'Refusing to move an existing release tag')

    def draft():
        info = json.loads(read('gh', 'release', 'view', tag, *args, '--json', 'isDraft,assets,tagName,body'))
        check(info['isDraft'] and info['tagName'] == tag, 'Expected an unpublished matching draft')
        check(read('gh', 'api', f'repos/{FORK}/git/ref/tags/{tag}', '--jq', '.object.sha') == sha,
              'Draft tag changed')
        return info

    initial = draft()
    existing = {a['name']: a for a in initial['assets']}
    check(existing.keys() <= files.keys(), 'Unexpected assets in draft')
    for name, path in files.items():
        if name in existing:
            check(existing[name].get('digest') == 'sha256:' + digest(path), f'Conflicting draft asset: {name}')
        else:
            run('gh', 'release', 'upload', tag, path, *args)
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        run('gh', 'release', 'download', tag, *args, '--dir', tmp)
        for name, path in files.items():
            check(digest(Path(tmp) / name) == digest(path), f'Download mismatch: {name}')
    if initial['body'].replace('\r\n', '\n').strip() != (out / 'notes.md').read_text().strip():
        draft()
        run('gh', 'release', 'edit', tag, *args, '--notes-file', out / 'notes.md')
    info = draft()
    check(info['body'].replace('\r\n', '\n').strip() == (out / 'notes.md').read_text().strip(), 'Release notes mismatch')
    check({a['name']: a.get('digest') for a in info['assets']} ==
          {n: 'sha256:' + digest(p) for n, p in files.items()}, 'Remote assets changed')
    check(version_tuple(version) > version_tuple(latest(FORK)), 'Latest release changed')
    run('gh', 'release', 'edit', tag, *args, '--draft=false', '--latest')
    check(latest(FORK) == version, 'Check published release status manually')


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('action', choices=['check', 'build', 'verify', 'publish'])
    cli.add_argument('version', nargs='?')
    cli.add_argument('--platform', choices=list(PACKAGES))
    cli.add_argument('--out', type=Path)
    args = cli.parse_args()
    if args.action == 'check':
        print('upstream:', latest(UPSTREAM), 'maplex:', latest(FORK))
        return
    check(args.version, 'Specify a version')
    version = args.version.removeprefix('v')
    version_tuple(version)
    base = '.'.join(version.split('.')[:3])
    check(not args.platform or args.action == 'build', '--platform is for build only')
    check(read('git', 'branch', '--show-current') == 'maplex' and not read('git', 'status', '--porcelain'),
          'Use a clean maplex checkout')
    notes = ROOT / f'maplex/notes/{version}.md'
    check(notes.is_file() and notes.read_text().strip(), f'Write highlights first: {notes}')
    identity = dict(version=version, base=base, overlay=read('git', 'rev-parse', 'HEAD'),
                    upstream=read('gh', 'api', f'repos/{UPSTREAM}/commits/v{base}', '--jq', '.sha'))
    out = (args.out or ROOT / '.work/releases' / version).resolve()
    if args.action == 'build':
        for platform in ([args.platform] if args.platform else PACKAGES):
            build(out, platform, identity)
    else:
        files = prepare(out, identity, notes.read_text())
        if args.action == 'publish':
            publish(out, identity, files)
    print(args.action, version, out)


if __name__ == '__main__':
    main()
