import hashlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'repair-pkgbuild-sums.py'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def b2(data):
    return hashlib.blake2b(data).hexdigest()


class RepairPkgbuildSums(unittest.TestCase):
    def make(self, tmp, stale_at=None, files=4):
        d = Path(tmp)
        blobs = [f'content {i}\n'.encode() for i in range(files)]
        for i, blob in enumerate(blobs):
            (d / f'f{i}.patch').write_bytes(blob)
        shas = [sha(x) for x in blobs]
        b2s = [b2(x) for x in blobs]
        if stale_at is not None:
            shas.insert(stale_at, sha(b'gone'))
            b2s.insert(stale_at, b2(b'gone'))
        src = '\n'.join(f'  "f{i}.patch"' for i in range(files))
        s256 = "sha256sums=('" + "'\n            '".join(shas) + "')\n"
        sb2 = "b2sums=('" + "'\n        '".join(b2s) + "')\n"
        (d / 'PKGBUILD').write_text(f'pkgname=x\nsource=(\n{src}\n)\n{s256}{sb2}', encoding='utf-8')
        return d

    def counts(self, d):
        out = subprocess.run(['bash', '-c', 'source ./PKGBUILD; echo ${#source[@]} ${#sha256sums[@]} ${#b2sums[@]}'],
                             cwd=d, capture_output=True, text=True, check=True).stdout.split()
        return [int(x) for x in out]

    def run_script(self, d):
        return subprocess.run([sys.executable, str(SCRIPT), str(d)], capture_output=True, text=True)

    def test_balanced_pkgbuild_is_left_alone(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = self.make(tmp)
            before = (d / 'PKGBUILD').read_text()
            self.assertEqual(self.run_script(d).returncode, 0)
            self.assertEqual((d / 'PKGBUILD').read_text(), before)

    def test_stale_checksum_is_dropped(self):
        for at in (0, 2, 4):
            with self.subTest(at=at), tempfile.TemporaryDirectory() as tmp:
                d = self.make(tmp, stale_at=at)
                self.assertEqual(self.counts(d), [4, 5, 5])
                r = self.run_script(d)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(self.counts(d), [4, 4, 4])
                self.assertNotIn(sha(b'gone'), (d / 'PKGBUILD').read_text())
                self.assertNotIn(b2(b'gone'), (d / 'PKGBUILD').read_text())

    def test_too_few_checkable_sources_changes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = self.make(tmp, stale_at=1, files=2)
            before = (d / 'PKGBUILD').read_text()
            self.assertEqual(self.run_script(d).returncode, 0)
            self.assertEqual((d / 'PKGBUILD').read_text(), before)


    def make_mr(self, tmp, stale=False, changed=True):
        """The CachyOS mesa case: fixed sources, a removed one whose checksum stayed, then two merge-request
        patches whose content changed since upstream pinned them."""
        d = Path(tmp)
        fixed = [f'fixed {i}\n'.encode() for i in range(4)]
        for i, blob in enumerate(fixed):
            (d / f'f{i}.patch').write_bytes(blob)
        old = [b'mr 1 old\n', b'mr 2 old\n']
        now = [b'mr 1 now\n', b'mr 2 now\n'] if changed else old
        for n, blob in zip((101, 102), now):
            (d / f'{n}.patch').write_bytes(blob)  # makepkg takes a file already in the build directory
        blobs = fixed[:2] + ([b'gone'] if stale else []) + old + fixed[2:]
        src = ['"f0.patch"', '"f1.patch"', 'https://gitlab.example.org/m/m/-/merge_requests/101.patch',
               'https://gitlab.example.org/m/m/-/merge_requests/102.patch', '"f2.patch"', '"f3.patch"']
        s256 = "sha256sums=('" + "'\n            '".join(sha(x) for x in blobs) + "')\n"
        sb2 = "b2sums=('" + "'\n        '".join(b2(x) for x in blobs) + "')\n"
        (d / 'PKGBUILD').write_text('pkgname=x\nsource=(\n  ' + '\n  '.join(src) + f'\n)\n{s256}{sb2}',
                                    encoding='utf-8')
        return d, fixed[:2] + now + fixed[2:]

    def arrays(self, d):
        out = subprocess.run(['bash', '-c', 'source ./PKGBUILD; printf "%s\\n" "${sha256sums[@]}"; echo @@; '
                              'printf "%s\\n" "${b2sums[@]}"'], cwd=d, capture_output=True, text=True,
                             check=True).stdout.split('@@')
        return out[0].split(), out[1].split()

    def test_changed_merge_request_patches_are_pinned(self):
        with tempfile.TemporaryDirectory() as tmp:
            d, blobs = self.make_mr(tmp)
            r = self.run_script(d)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('101.patch', r.stdout)
            self.assertEqual(self.arrays(d), ([sha(x) for x in blobs], [b2(x) for x in blobs]))

    def test_stale_checksum_and_changed_merge_request_patches(self):
        with tempfile.TemporaryDirectory() as tmp:
            d, blobs = self.make_mr(tmp, stale=True)
            self.assertEqual(self.counts(d), [6, 7, 7])
            r = self.run_script(d)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(self.counts(d), [6, 6, 6])
            self.assertEqual(self.arrays(d), ([sha(x) for x in blobs], [b2(x) for x in blobs]))

    def test_unchanged_merge_request_patches_change_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            d, _ = self.make_mr(tmp, changed=False)
            before = (d / 'PKGBUILD').read_text()
            self.assertEqual(self.run_script(d).returncode, 0)
            self.assertEqual((d / 'PKGBUILD').read_text(), before)

    def test_a_changed_fixed_source_still_blocks(self):
        with tempfile.TemporaryDirectory() as tmp:
            d, _ = self.make_mr(tmp, stale=True)
            (d / 'f3.patch').write_bytes(b'tampered\n')
            before = (d / 'PKGBUILD').read_text()
            self.assertEqual(self.run_script(d).returncode, 0)
            self.assertEqual((d / 'PKGBUILD').read_text(), before)

if __name__ == '__main__':
    unittest.main()
