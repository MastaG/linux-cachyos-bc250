"""Temporary gamescope + lib32-gamescope: CachyOS's PKGBUILDs, built and published together."""
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GS = ROOT / "packages" / "gamescope"
LIB32 = ROOT / "packages" / "lib32-gamescope"
WORKFLOW = ROOT / ".github" / "workflows" / "build-release.yml"
BUILD = ROOT / "scripts" / "build-gamescope-package.sh"


def field(text, name):
    m = re.search(rf"^{name}=(\S+)$", text, re.M)
    return m.group(1) if m else None


class PkgbuildTests(unittest.TestCase):
    def setUp(self):
        self.gs = (GS / "PKGBUILD").read_text()
        self.lib32 = (LIB32 / "PKGBUILD").read_text()

    def test_both_build_the_same_version(self):
        self.assertEqual(field(self.gs, "pkgname"), "gamescope")
        self.assertEqual(field(self.lib32, "pkgname"), "lib32-gamescope")
        self.assertEqual(field(self.gs, "pkgver"), field(self.lib32, "pkgver"))
        self.assertIn('"gamescope=${pkgver}"', self.lib32)

    def test_each_names_its_cachyos_source_and_how_to_drop_it(self):
        for d in (GS, LIB32):
            with self.subTest(d=d.name):
                note = (d / "UPSTREAM").read_text()
                self.assertRegex(note, rf"CachyOS-PKGBUILDS/tree/[0-9a-f]{{40}}/handheld/{d.name}\n")
                self.assertIn("retired-packages.sh", note)


class BuildScriptTests(unittest.TestCase):
    def setUp(self):
        self.text = BUILD.read_text()

    def test_syntax(self):
        subprocess.run(["bash", "-n", str(BUILD)], check=True)

    def test_gamescope_is_built_and_installed_before_lib32(self):
        self.assertIn("for pkgbase in gamescope lib32-gamescope; do", self.text)
        self.assertIn('sudo pacman -U --noconfirm "${packages[0]}"', self.text)

    def test_only_change_is_wlroots_werror_and_it_fails_loudly(self):
        # CachyOS's PKGBUILD stays byte-for-byte; the copy gets one meson option.
        self.assertNotIn("werror", (GS / "PKGBUILD").read_text())
        self.assertIn("-Dwlroots:werror=false", self.text)
        self.assertIn("no single \"    -Dpipewire=enabled\" line to extend", self.text)
        self.assertEqual((GS / "PKGBUILD").read_text().count("\n    -Dpipewire=enabled\n"), 1)

    def test_debug_packages_are_not_published(self):
        self.assertIn('rm -f -- "$dir/$pkgbase"-debug-*.pkg.tar.zst', self.text)

    def test_copies_only_the_pkgbuild_and_publishes_sidecars(self):
        self.assertIn('cp -- "$ROOT_DIR/packages/$pkgbase/PKGBUILD" "$dir/"', self.text)
        self.assertIn('"$OUT_DIR/$pkgbase-PKGBUILD"', self.text)
        self.assertIn('"$OUT_DIR/$pkgbase.SRCINFO"', self.text)
        self.assertIn("gamescope-info.env", self.text)
        self.assertIn("GAMESCOPE_FINGERPRINT=", self.text)


class WiringTests(unittest.TestCase):
    def test_ci_build_runs_it(self):
        self.assertIn("gamescope)                /workspace/scripts/build-gamescope-package.sh ;;",
                      (ROOT / "scripts" / "ci-build.sh").read_text())

    def test_workflow_builds_it_when_its_fingerprint_changes(self):
        wf = WORKFLOW.read_text()
        self.assertIn('gamescope="$(./scripts/source-fingerprint.sh gamescope)"', wf)
        self.assertIn("previous_value gamescope-info.env GAMESCOPE_FINGERPRINT", wf)
        self.assertIn('"gamescope:$BUILD_GAMESCOPE"', wf)
        self.assertIn("-e BUILD_GAMESCOPE \\", wf)
        self.assertIn("-e GAMESCOPE_FINGERPRINT \\", wf)

    def test_finalize_treats_it_as_optional(self):
        fin = (ROOT / "scripts" / "finalize-repository.sh").read_text()
        optional = fin.split("optional_metadata=(")[1].split(")")[0]
        self.assertIn("gamescope-info.env", optional)
        self.assertIn('pkgbase_count lib32-gamescope', fin)

    def test_fingerprint_covers_both_pkgbuilds(self):
        out = subprocess.run([str(ROOT / "scripts" / "source-fingerprint.sh"), "gamescope"],
                             check=True, capture_output=True, text=True).stdout.strip()
        self.assertRegex(out, r"^[0-9a-f]{64}$")
        fp = (ROOT / "scripts" / "source-fingerprint.sh").read_text()
        self.assertIn('"$ROOT_DIR/packages/lib32-gamescope"/*', fp)


if __name__ == "__main__":
    unittest.main()
