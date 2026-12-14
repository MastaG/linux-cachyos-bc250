import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PKG = ROOT / "packages" / "q36-git"
WORKFLOW = ROOT / ".github" / "workflows" / "build-release.yml"
COMMIT_A = "a" * 40
COMMIT_B = "b" * 40


def fingerprint(root, commit):
    return subprocess.run(
        [str(root / "scripts" / "source-fingerprint.sh"), "q36-git"],
        check=True, capture_output=True, text=True,
        env={**os.environ, "Q36_COMMIT": commit},
    ).stdout.strip()


class PkgbuildTests(unittest.TestCase):
    def setUp(self):
        self.text = (PKG / "PKGBUILD").read_text()

    def test_builds_upstream_main_and_can_be_pinned(self):
        # The build script pins the resolved commit by rewriting exactly this line.
        self.assertEqual(len(re.findall(r"^_commit=main$", self.text, re.M)), 1)
        self.assertIn("git+https://github.com/Ninnix/q36.git#commit=${_commit}", self.text)
        build = (ROOT / "scripts" / "build-q36-git-package.sh").read_text()
        self.assertIn("^_commit=main\\$/_commit=${Q36_COMMIT}/", build)

    def test_builds_the_bc250_target_for_zen2(self):
        self.assertIn("-march=znver2 -mtune=znver2 -mno-rdseed -mno-xsaves", self.text)
        self.assertIn('make vulkan-bc250 NATIVE_CPU_FLAG="$_cpuflags"', self.text)
        self.assertNotIn("native", self.text.split("build() {")[1].split("package() {")[0])
        # makepkg's own flags would replace the Makefile's -O3 -ffast-math set.
        self.assertIn("unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS", self.text)

    def test_ships_programs_shaders_and_licence_but_not_the_test_binary(self):
        package = self.text.split("package() {")[1]
        for name in ("q36", "q36-server", "q36-agent", "q36-bench", "q36-eval"):
            self.assertRegex(package, rf"\b{name}\b")
        self.assertNotIn("q36_test", package)
        self.assertIn('vulkan/*.spv "$pkgdir/usr/lib/q36/vulkan/"', package)
        self.assertIn("/usr/bin/q36-download-model", package)
        self.assertIn("usr/share/licenses/$pkgname/LICENSE", package)

    def test_shader_patch_falls_back_to_the_packaged_directory(self):
        patch = (PKG / "q36-shader-root.patch").read_text()
        self.assertIn("q36-shader-root.patch", self.text)
        self.assertIn('getenv("Q36_SHADER_ROOT")', patch)
        self.assertIn('"/usr/lib/q36"', patch)
        # A source tree still wins: the fallback is only taken when the
        # directory the program was started from has no compiled shaders.
        self.assertIn("vulkan/matmul_f32.spv", patch)

    def test_download_script_edit_fails_when_upstream_changes(self):
        prepare = self.text.split("prepare() {")[1].split("build() {")[0]
        self.assertIn("return 1", prepare)
        self.assertIn("${XDG_DATA_HOME:-$HOME/.local/share}/q36", prepare)

    def test_package_is_not_in_the_meta_package(self):
        meta = (ROOT / "packages" / "linux-cachyos-bc250-meta" / "PKGBUILD").read_text()
        self.assertNotIn("q36", meta)


class WiringTests(unittest.TestCase):
    def test_fingerprint_follows_the_upstream_commit(self):
        self.assertEqual(fingerprint(ROOT, COMMIT_A), fingerprint(ROOT, COMMIT_A))
        self.assertNotEqual(fingerprint(ROOT, COMMIT_A), fingerprint(ROOT, COMMIT_B))

    def test_fingerprint_follows_the_packaging(self):
        with tempfile.TemporaryDirectory() as tmp:
            copy = Path(tmp)
            for part in ("scripts", "packages/q36-git"):
                shutil.copytree(ROOT / part, copy / part)
            before = fingerprint(copy, COMMIT_A)
            pkgbuild = copy / "packages" / "q36-git" / "PKGBUILD"
            pkgbuild.write_text(pkgbuild.read_text().replace("pkgrel=1", "pkgrel=2"))
            self.assertNotEqual(before, fingerprint(copy, COMMIT_A))

    def test_fingerprint_rejects_a_bad_commit(self):
        result = subprocess.run(
            [str(ROOT / "scripts" / "source-fingerprint.sh"), "q36-git"],
            capture_output=True, text=True, env={**os.environ, "Q36_COMMIT": "main"},
        )
        self.assertNotEqual(result.returncode, 0)

    def test_nightly_build_resolves_builds_and_publishes_it(self):
        nightly = WORKFLOW.read_text()
        self.assertIn("./scripts/resolve-q36.sh", nightly)
        self.assertIn("Q36_COMMIT: ${{ steps.q36.outputs.commit }}", nightly)
        self.assertIn("-e Q36_COMMIT", nightly)
        self.assertIn("-e Q36_FINGERPRINT", nightly)
        self.assertIn('"q36-git:$BUILD_Q36"', nightly)
        self.assertIn("previous_value q36-git-info.env Q36_FINGERPRINT", nightly)
        self.assertIn("q36-git)", (ROOT / "scripts" / "ci-build.sh").read_text())

    def test_a_failed_build_cannot_block_the_other_components(self):
        # It follows upstream main, so it is optional like bc250-pytorch: not in
        # the metadata every release must have, and not in the aggregate.
        finalize = (ROOT / "scripts" / "finalize-repository.sh").read_text()
        required = finalize.split("required_metadata=(")[1].split(")")[0]
        optional = finalize.split("optional_metadata=(")[1].split(")")[0]
        self.assertNotIn("q36", required)
        self.assertIn("q36-git-info.env", optional)
        nightly = WORKFLOW.read_text()
        self.assertNotIn("q36", nightly.split("required=(")[1].split(")")[0])
        self.assertNotIn("$q36", nightly.split('aggregate="$(printf')[1].split("sha256sum")[0])


if __name__ == "__main__":
    unittest.main()
