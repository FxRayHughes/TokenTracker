import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import release as r


class LocalRelease(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)
        self.identity = dict(version='1.5.53', base='1.5.53', upstream='a' * 40, overlay='b' * 40)
        for platform, names in r.PACKAGES.items():
            d = self.out / platform
            d.mkdir()
            for name in names:
                (d / name).write_bytes(name.encode() + bytes(1024**2))
            r.record(d, platform, self.identity)

    def prepare(self):
        return r.prepare(self.out, self.identity, '## 重要更新')

    def test_subrelease(self):
        self.assertLess(r.version_tuple('1.5.53'), r.version_tuple('1.5.53.1'))
        self.assertLess(r.version_tuple('1.5.53.11'), r.version_tuple('1.5.54'))
        for value in ('1.5', '1.5.53.0', '../1.5.53', '1.5.53-beta'):
            with self.assertRaises(SystemExit):
                r.version_tuple(value)

    def test_incomplete_or_modified_packages(self):
        path = self.out / 'windows/TokenTracker-Setup.exe'
        with path.open('ab') as stream:
            stream.write(b'changed')
        with self.assertRaisesRegex(SystemExit, 'checksum'):
            self.prepare()
        path.unlink()
        with self.assertRaisesRegex(SystemExit, 'Missing'):
            self.prepare()

    def test_wrong_commit(self):
        self.identity['overlay'] = 'c' * 40
        with self.assertRaisesRegex(SystemExit, 'mismatched'):
            self.prepare()

    def test_draft_gate(self):
        files = self.prepare()
        self.assertEqual(len(files), 7)
        self.assertEqual(len(files['SHA256SUMS'].read_text().splitlines()), 6)
        self.assertIn('重要更新', (self.out / 'notes.md').read_text())
        sha = self.identity['overlay']
        for mode in ('ok', 'public', 'corrupt', 'wrong-tag', 'wrong-notes', 'partial', 'wrong-size'):
            remote = {}
            live = False

            def read(*cmd):
                if 'matching-refs' in cmd[2]:
                    return json.dumps([dict(ref='refs/tags/v1.5.53', object=dict(sha='wrong'))] if mode == 'wrong-tag' else [])
                if cmd[:3] == ('gh', 'release', 'view'):
                    return json.dumps(dict(isDraft=mode != 'public', tagName='v1.5.53',
                        assets=[dict(name=n, digest='bad' if mode == 'corrupt' else 'sha256:' + r.digest(p),
                                     state='starter' if mode == 'partial' else 'uploaded',
                                     size=1 if mode == 'wrong-size' else p.stat().st_size) for n, p in remote.items()],
                        body='oops' if mode == 'wrong-notes' else (self.out / 'notes.md').read_text()))
                return sha

            def run(*cmd):
                nonlocal live
                if cmd[2] == 'upload':
                    remote[cmd[4].name] = cmd[4]
                self.assertNotIn('download', cmd)
                if '--draft=false' in cmd:
                    live = True

            with patch.object(r, 'read', read), patch.object(r, 'run', run), patch.object(r, 'latest', lambda _: '1.5.53' if live else '1.5.24'):
                if mode == 'ok':
                    r.publish(self.out, self.identity, files)
                else:
                    with self.assertRaises(SystemExit):
                        r.publish(self.out, self.identity, files)
                self.assertEqual(live, mode == 'ok')


if __name__ == '__main__':
    unittest.main()
