import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PKG = ROOT / "packages" / "bc250-atmos"


class Bc250Atmos(unittest.TestCase):
    def test_every_source_file_is_there_and_listed(self):
        text = (PKG / "PKGBUILD").read_text()
        listed = set(re.findall(r"'([^']+)'", re.search(r"^source=\((.*?)\)", text, re.S | re.M).group(1)))
        there = {p.name for p in PKG.iterdir()} - {"PKGBUILD", "bc250-atmos.install"}
        self.assertEqual(listed, there)
        self.assertEqual(text.count("'SKIP'"), len(listed))

    def test_no_encoder_files_are_shipped(self):
        for path in PKG.rglob("*"):
            self.assertNotIn(path.suffix.lower(), {".dll", ".exe", ".msixbundle", ".msix", ".bin"}, path)

    def test_it_is_opt_in(self):
        self.assertNotIn("bc250-atmos", (ROOT / "packages/linux-cachyos-bc250-meta/PKGBUILD").read_text())
        self.assertNotIn("systemctl enable", (PKG / "bc250-atmos.install").read_text())

    def test_the_readme_names_the_trademarks(self):
        self.assertIn("not made, approved or supported by Dolby", (PKG / "README.md").read_text())

    def test_the_scripts_parse(self):
        for path in PKG.iterdir():
            if path.read_bytes().startswith(b"#!/bin/bash"):
                with self.subTest(path=path.name):
                    subprocess.run(["bash", "-n", str(path)], check=True)

    def test_the_component_is_wired_into_ci(self):
        for path, needle in (
            ("scripts/ci-build.sh", "build-bc250-atmos-package.sh"),
            ("scripts/source-fingerprint.sh", "bc250-atmos)"),
            ("scripts/finalize-repository.sh", "bc250-atmos-info.env"),
            (".github/workflows/build-release.yml", '"bc250-atmos:$BUILD_BC250_ATMOS"'),
            (".github/workflows/build-release.yml", "-e BC250_ATMOS_FINGERPRINT"),
        ):
            with self.subTest(path=path):
                self.assertIn(needle, (ROOT / path).read_text())


if __name__ == "__main__":
    unittest.main()
