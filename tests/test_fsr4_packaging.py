"""Exercise the preparation scripts and archive gate without building packages."""

import importlib.util
import io
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    "driver_check", ROOT / "scripts/check-fsr4-driver.py"
)
driver_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(driver_check)

# Minimal upstream packaging contracts for the renderers. The real scripts run
# unchanged; curl is the only external input replaced by a fixture.
STABLE = """pkgver=26.2.2
pkgrel=2
source=('https://archive.mesa3d.org/mesa-26.2.2.tar.xz')
sha256sums=('unused-in-render-test')
b2sums=('unused-in-render-test')
prepare() {
  :
}
build() {
  :
}
package_vulkan-radeon() {
  depends=(
    glibc
    llvm-libs
  )
}
package_vulkan-intel() {
  depends=(
    glibc
  )
}
"""
GIT = """pkgrel=1
build () {
    if [ -n "$_custom_opt_flags" ]; then
      export CFLAGS="${_custom_opt_flags}"
      export CPPFLAGS="${_custom_opt_flags}"
      export CXXFLAGS="${_custom_opt_flags}"
    fi
}
package_mesa-git() {
  depends=('libdrm' $_llvm 'spirv-tools')
}
"""
NATIVE = """pkgname=proton-cachyos-native
_srctag=11.0-test
pkgrel=3
source=('upstream-source')
b2sums=('unused-in-render-test')
provides=('proton-cachyos' 'proton')
replaces=('proton-cachyos')
prepare() {
    cd proton-cachyos
    git submodule update --init --filter=tree:0 --recursive ${_submodules[@]}
    for rustlib in gst-plugins-rs; do
    pushd $rustlib
        cargo fetch --locked --target x86_64-unknown-linux-gnu
    popd
    done
}
build() {
    local march="nocona"
    local mtune="core-avx2"
    sed -r \\
      -e "s|##DISPLAY_NAME##|proton-cachyos-${_srctag} (native)|" \\
      "${srcdir}/compatibilitytool.vdf.template" > compatibilitytool.vdf
}
"""


CURL_STUB = """#!/usr/bin/env python3
import os, sys
from pathlib import Path
args = sys.argv[1:]
url = args[-1]
# resolve-fakenvapi.sh reads the release API and hashes the asset, both without
# -o, so this stub has to answer on stdout too -- and answer plausibly, because
# the point is to exercise the real resolver's parsing rather than skip it.
if 'api.github.com' in url and url.endswith('/releases/latest'):
    sys.stdout.write(
        '{"tag_name": "v1.4.1", "assets": '
        '[{"name": "fakenvapi-v1.4.1.7z"}]}\\n'
    )
    sys.exit(0)
if url.endswith('.7z') and 'fakenvapi' in url:
    sys.stdout.write('fixture fakenvapi archive\\n')
    sys.exit(0)
output = Path(args[args.index('-o') + 1])
if url.endswith('/PKGBUILD'):
    kind = 'native' if '/proton-cachyos-native/' in url else ('git' if '/mesa-git/' in url else 'stable')
    text = (Path(os.environ['BC250_TEST_UPSTREAM']) / kind).read_text()
elif url.endswith('/customization.cfg'):
    text = '_lib32=true\\n_user_patches="true"\\n_user_patches_no_confirm="true"\\n'
else:
    text = 'fixture for ' + output.name + '\\n'
output.write_text(text)
"""


def offline_env_for(work):
    """The stub curl plus the upstream fixture texts, so the prepare scripts run
    without the network.

    2026-10-24: run 40041532906 went red on one hosted-runner leg and green on
    the other, same commit -- the test that runs
    prepare-proton-cachyos-native-pkgbuild.sh really curls the upstream
    PKGBUILD. The stub answers from the fixtures above; the pinned commit is
    fake, so the resolver is not called either.
    """
    work = Path(work)
    work.mkdir(parents=True, exist_ok=True)
    (work / "stable").write_text(STABLE)
    (work / "git").write_text(GIT)
    (work / "native").write_text(NATIVE)
    commands = work / "bin"
    commands.mkdir(parents=True, exist_ok=True)
    curl = commands / "curl"
    curl.write_text(CURL_STUB)
    curl.chmod(0o755)
    return dict(
        os.environ,
        PATH=str(commands) + ":" + os.environ["PATH"],
        BC250_TEST_UPSTREAM=str(work),
        CACHYOS_MESA_COMMIT="a" * 40,
        MESA_GIT_COMMIT="b" * 40,
        BC250_SKIP_MESA_PREFETCH="1",
    )


class PreparationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="fsr4 packaging ")
        self.addCleanup(self.temporary.cleanup)
        self.work = Path(self.temporary.name)
        self.env = offline_env_for(self.work)

    def test_llvm_linked_packages_are_pinned_to_the_build_llvm(self):
        # 2026-10-01: a Mesa built against LLVM 22 was installed next to llvm-libs 23 and
        # no driver could load. Every LLVM-linked package must carry the pin, and only those.
        for script, variable in (
            ("prepare-mesa-pkgbuild.sh", "MESA_BUILD_DIR"),
            ("prepare-lib32-mesa-pkgbuild.sh", "LIB32_MESA_BUILD_DIR"),
            ("prepare-mesa-git-pkgbuild.sh", "MESA_GIT_BUILD_DIR"),
        ):
            with self.subTest(script=script):
                output = self.work / ("pin-" + script)
                env = dict(self.env, **{variable: str(output)})
                subprocess.run(["bash", str(ROOT / "scripts" / script)], env=env, check=True,
                               capture_output=True, text=True)
                text = (output / "PKGBUILD").read_text()
                self.assertIn("_bc250_pin_llvm() {", text)
                self.assertEqual(text.count("\n  _bc250_pin_llvm\n"), 1)
                if "package_vulkan-intel()" in text:
                    intel = text[text.index("package_vulkan-intel()"):]
                    self.assertNotIn("_bc250_pin_llvm", intel.split("\n}\n", 1)[0])

    def test_every_production_patch_reaches_each_generated_package(self):
        for family, script, variable in (
            ("mesa", "prepare-mesa-pkgbuild.sh", "MESA_BUILD_DIR"),
            ("mesa", "prepare-lib32-mesa-pkgbuild.sh", "LIB32_MESA_BUILD_DIR"),
            ("mesa-git", "prepare-mesa-git-pkgbuild.sh", "MESA_GIT_BUILD_DIR"),
        ):
            with self.subTest(script=script):
                output = self.work / script
                env = dict(self.env, **{variable: str(output)})
                subprocess.run(
                    ["bash", str(ROOT / "scripts" / script)],
                    env=env,
                    check=True,
                    capture_output=True,
                    text=True,
                )
                expected = sorted((ROOT / "patches" / family).glob("*.patch"))
                self.assertGreaterEqual(len(expected), 7)
                if family == "mesa-git":
                    actual = sorted((output / "mesa-userpatches").glob("*.mymesapatch"))
                    self.assertEqual(
                        [p.stem for p in actual], [p.stem for p in expected]
                    )
                else:
                    result = subprocess.check_output(
                        [
                            "bash",
                            "-c",
                            'source "$1"; printf "%s\\n" "${source[@]}"',
                            "_",
                            str(output / "PKGBUILD"),
                        ],
                        text=True,
                    )
                    self.assertEqual(
                        [
                            line
                            for line in result.splitlines()
                            if line.endswith(".patch")
                        ],
                        [p.name for p in expected],
                    )
                    actual = [output / p.name for p in expected]
                for staged, source in zip(actual, expected):
                    self.assertEqual(staged.read_bytes(), source.read_bytes())

    def test_native_payload_failure_stops_build_even_when_errexit_is_suppressed(self):
        output = self.work / "native-build"
        env = dict(self.env, PROTON_CACHYOS_NATIVE_BUILD_DIR=str(output))
        subprocess.run(
            ["bash", str(ROOT / "scripts/prepare-proton-cachyos-native-pkgbuild.sh")],
            env=env,
            check=True,
            capture_output=True,
            text=True,
        )
        (output / "toolmanifest.vdf").write_text('"commandline" "/proton %verb%"\n')
        result = subprocess.run(
            [
                "bash",
                "-c",
                """
source "$1/PKGBUILD"
srcdir="$1"
python3() { return 42; }
install() { printf 'unexpected install\\n' >> "$srcdir/installed-after-failure"; }
# makepkg/pkgfunc callers can suppress errexit this way. The builder failure
# must still be returned before any later install/sed command masks it.
if build; then exit 99; else exit 0; fi
""",
                "_",
                str(output),
            ],
            cwd=output,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((output / "installed-after-failure").exists())


class IntegrityArrayTests(unittest.TestCase):
    """Every source needs an entry in every integrity array makepkg sees.

    makepkg only reports this as "Integrity checks (shaN) differ in size from
    the source array" once it has already downloaded everything, so a one-line
    omission costs a full fetch before it fails -- and it failed exactly that
    way in CI when a source was added without extending sha512sums.
    """

    def test_protonge_template_arrays_all_match_the_source_count(self):
        template = ROOT / "packages/protonge-latest-bc250/PKGBUILD.in"
        with tempfile.TemporaryDirectory() as temporary:
            # The template's @PLACEHOLDERS@ are all inside quotes, so a dummy
            # substitution leaves a file bash can source verbatim.
            text = re.sub(r"@[A-Z0-9_]+@", "dummy", template.read_text())
            pkgbuild = Path(temporary, "PKGBUILD")
            pkgbuild.write_text(text)
            counts = subprocess.check_output(
                [
                    "bash",
                    "-c",
                    'source "$1" >/dev/null 2>&1; '
                    'printf "%s %s %s" "${#source[@]}" "${#sha256sums[@]}" '
                    '"${#sha512sums[@]}"',
                    "_",
                    str(pkgbuild),
                ],
                text=True,
            ).split()
        sources, sha256, sha512 = (int(value) for value in counts)
        self.assertGreater(sources, 0)
        self.assertEqual(sha256, sources, "sha256sums does not cover every source")
        self.assertEqual(sha512, sources, "sha512sums does not cover every source")


class LutrisLayoutTests(unittest.TestCase):
    """Every launcher has to reach the shim, not just Steam.

    Steam and Heroic read toolmanifest.vdf, and so does umu, so the shim is
    honoured by all three. Lutris first decides whether a Proton is usable at
    all by probing for a wine executable in two fixed places, and refuses the
    tool when it finds neither -- which is what protonge-latest-bc250 did,
    because GE's own tree lives under ge/ there.
    """

    #: verbatim from lutris/util/wine/proton.py, Lutris v0.5.22
    @staticmethod
    def lutris_wine_path(tool):
        for candidate in ("dist/bin/wine", "files/bin/wine"):
            path = os.path.join(tool, candidate)
            if os.path.exists(path):
                return path
        raise AssertionError(f"Lutris would refuse {tool}: no wine executable")

    @staticmethod
    def lutris_protonpath(wine_path):
        directory_path = os.path.dirname(wine_path)
        return os.path.dirname(os.path.dirname(directory_path))

    def test_lutris_finds_wine_and_still_lands_on_the_shim(self):
        with tempfile.TemporaryDirectory() as temporary:
            tool = Path(temporary, "protonge-latest-bc250")
            (tool / "ge/files/bin").mkdir(parents=True)
            (tool / "ge/files/bin/wine").write_text("#!/bin/sh\n")
            (tool / "proton").write_text("#!/bin/sh\n")
            (tool / "toolmanifest.vdf").write_text(
                '"manifest"\n{\n  "commandline" "/proton %verb%"\n}\n'
            )
            # what package() lays down
            (tool / "files").symlink_to("ge/files")

            wine = self.lutris_wine_path(str(tool))
            protonpath = self.lutris_protonpath(wine)
            # Lexical, so it must land on the tool root and not inside ge/ --
            # otherwise umu would read GE's own manifest and skip the shim.
            self.assertEqual(Path(protonpath), tool)
            # umu resolves PROTONPATH before reading the manifest beside it.
            self.assertEqual(Path(protonpath).resolve(strict=True), tool.resolve())
            manifest = (tool / "toolmanifest.vdf").read_text()
            command = manifest.split('"commandline"')[1].split('"')[1]
            self.assertEqual(Path(protonpath + command.split()[0]).name, "proton")

    def test_the_package_creates_the_symlink_and_refuses_to_dangle(self):
        pkgbuild = (
            ROOT / "packages/protonge-latest-bc250/PKGBUILD.in"
        ).read_text()
        self.assertIn('ln -s ge/files "$_tool/files"', pkgbuild)
        self.assertIn('[[ ! -x "$_tool/ge/files/bin/wine" ]]', pkgbuild)


class PackageGateTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.work = Path(self.temporary.name)

    def package(self, filename, name, *, bits=64, v4=True, include_driver=True):
        path = self.work / filename
        files = {".PKGINFO": ("pkgname = " + name + "\n").encode()}
        if include_driver:
            header = bytearray(64)
            header[:7] = b"\x7fELF" + bytes([2 if bits == 64 else 1, 1, 1])
            header[16:20] = (3).to_bytes(2, "little") + (
                62 if bits == 64 else 3
            ).to_bytes(2, "little")
            markers = (
                b"\0".join(marker.encode() for marker in driver_check.MARKERS) + b"\0"
            )
            files["usr/lib" + ("32" if bits == 32 else "") + "/libvulkan_radeon.so"] = (
                bytes(header) + (markers if v4 else b"V3 only")
            )
        with tarfile.open(path, "w:gz") as archive:
            for member, data in files.items():
                entry = tarfile.TarInfo(member)
                entry.size = len(data)
                archive.addfile(entry, io.BytesIO(data))
        return path

    def test_old_driver_is_rejected_even_when_named_as_a_new_package(self):
        package = self.package("new-version.pkg.tar.gz", "vulkan-radeon", v4=False)
        with self.assertRaisesRegex(RuntimeError, "missing FSR4 v4 code"):
            driver_check.verify_packages([package], {"vulkan-radeon"})

    def test_both_mesa_git_architectures_are_required_and_verified(self):
        native = self.package("native.pkg.tar.gz", "mesa-git")
        compat = self.package("compat.pkg.tar.gz", "lib32-mesa-git", bits=32)
        expected = {"mesa-git", "lib32-mesa-git"}
        self.assertEqual(
            len(driver_check.verify_packages([native, compat], expected)), 2
        )
        with self.assertRaisesRegex(RuntimeError, "Missing production driver"):
            driver_check.verify_packages([native], expected)
        with self.assertRaisesRegex(RuntimeError, "Duplicate"):
            driver_check.verify_packages([native, native, compat], expected)

    def test_metadata_cannot_substitute_for_the_driver_member(self):
        package = self.package(
            "missing.pkg.tar.gz", "vulkan-radeon", include_driver=False
        )
        with self.assertRaises(subprocess.CalledProcessError):
            driver_check.verify_packages([package], {"vulkan-radeon"})


class NativeToolManifestAndMonoTests(unittest.TestCase):
    """The wine-mono download fallback (both Proton builds) and the native tool's
    visibility in Steam, each lifted verbatim out of the shipped script."""

    RECIPE = (
        "$(SRC)/contrib/$(WINEMONO_TARBALL):\n"
        "\tmkdir -p $(dir $@)\n"
        "\twget --no-use-server-timestamps -O $@ $(MONO_TARBALL_URL) || (rm $@; false)\n"
    )

    def native_pkgbuild(self):
        generated = tempfile.TemporaryDirectory(prefix="fsr4 native pkgbuild ")
        self.addCleanup(generated.cleanup)
        subprocess.run(
            ["bash", str(ROOT / "scripts/prepare-proton-cachyos-native-pkgbuild.sh")],
            env=dict(
                offline_env_for(Path(generated.name) / "stub"),
                PROTON_CACHYOS_NATIVE_BUILD_DIR=str(Path(generated.name) / "native"),
            ),
            check=True,
            capture_output=True,
            text=True,
        )
        return (Path(generated.name) / "native/PKGBUILD").read_text()

    @staticmethod
    def mono_block(text):
        start = text.rindex("\n", 0, text.index("mono_old=")) + 1
        end = re.compile(r"^[ ]*fi$", re.M).search(text, start).end()
        # The PKGBUILD indents it inside prepare(); the script does not.
        return textwrap.dedent(text[start:end]) + "\n"

    def run_block(self, block, makefile, name="Makefile.in"):
        work = tempfile.TemporaryDirectory(prefix="fsr4 mono ")
        self.addCleanup(work.cleanup)
        (Path(work.name) / name).write_text(makefile)
        result = subprocess.run(
            ["bash", "-euo", "pipefail", "-c", 'SRC="$PWD"\n' + block],
            cwd=work.name,
            capture_output=True,
            text=True,
        )
        return result, (Path(work.name) / name).read_text()

    def check_mono(self, block):
        result, edited = self.run_block(block, self.RECIPE)
        self.assertEqual(result.returncode, 0, result.stderr)
        # WineHQ first, GitHub's own URL second, then the archive must be whole.
        self.assertIn("https://dl.winehq.org/wine/wine-mono/$(WINEMONO_VER)/$(WINEMONO_TARBALL)", edited)
        self.assertLess(edited.index("dl.winehq.org"), edited.index("$(MONO_TARBALL_URL))"))
        self.assertIn("xz -t $@ || (rm $@; false)", edited)
        # Nothing here is tied to a wine-mono version.
        self.assertNotRegex(edited, r"wine-mono/\d")
        # A second pass finds nothing to do and changes nothing.
        again, twice = self.run_block(block, edited)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(twice, edited)
        # A recipe CachyOS has reformatted is left exactly as it was.
        other = self.RECIPE.replace("-O $@", "-qO $@")
        untouched, same = self.run_block(block, other)
        self.assertEqual(untouched.returncode, 0, untouched.stderr)
        self.assertEqual(same, other)

    def test_native_package_gets_the_wine_mono_fallback(self):
        self.check_mono(self.mono_block(self.native_pkgbuild()))

    def test_slr_build_gets_the_wine_mono_fallback(self):
        self.check_mono(self.mono_block(
            (ROOT / "scripts/build-proton-runtime-dist.sh").read_text()
        ))

    def test_wine_mono_is_never_overridden_on_make_s_command_line(self):
        # libpcap's Makefile re-runs $(MAKEFLAGS) through the shell, so a
        # variable holding "$(...)" given on the command line is executed
        # (run 39282820983: "Syntax error: ( unexpected" in grammar.h).
        script = (ROOT / "scripts/build-proton-runtime-dist.sh").read_text()
        self.assertNotRegex(script, r"make[^\n]*MONO_TARBALL_URL=")
        self.assertNotRegex(script, r"'MONO_TARBALL_URL=")

    def test_native_fetches_the_steam_audio_submodules(self):
        # 11.0-20261204: upstream's _submodules misses steam-audio/* and
        # nvidia-libs/dxvk-nvapi, so the build stopped at an empty source dir
        # (runs 50000156287 and 50012047411).
        text = self.native_pkgbuild()
        start = text.index("    local _bc250_sm\n")
        end = text.index("    git submodule update ", start)
        block = text[start:end].replace("local _bc250_sm", "_bc250_sm=")
        gitmodules = "".join(
            f'[submodule "{p}"]\n\tpath = {p}\n\turl = https://example.invalid/x.git\n'
            for p in ("wine", "steam-audio/steam-audio", "steam-audio/pffft",
                      "steam-audio/flatbuffers", "vklayers/pyroveil",
                      "nvidia-libs/nvcuda", "nvidia-libs/dxvk-nvapi", "piper")
        )
        for listed, expected in (
            (["wine", "nvidia-libs/nvcuda"],
             ["wine", "nvidia-libs/nvcuda", "steam-audio/steam-audio", "steam-audio/pffft",
              "steam-audio/flatbuffers", "nvidia-libs/dxvk-nvapi"]),
            # Once upstream lists them, nothing is added twice.
            (["wine", "steam-audio/pffft", "steam-audio/steam-audio",
              "steam-audio/flatbuffers", "nvidia-libs/nvcuda", "nvidia-libs/dxvk-nvapi"],
             ["wine", "steam-audio/pffft", "steam-audio/steam-audio",
              "steam-audio/flatbuffers", "nvidia-libs/nvcuda", "nvidia-libs/dxvk-nvapi"]),
        ):
            with self.subTest(listed=listed):
                script = ("cd \"$1\"; _submodules=(" + " ".join(listed) + ")\n"
                          + block + 'printf "%s\\n" "${_submodules[@]}"\n')
                with tempfile.TemporaryDirectory() as tree:
                    (Path(tree) / ".gitmodules").write_text(gitmodules)
                    result = subprocess.run(["bash", "-euo", "pipefail", "-c", script, "x", tree],
                                            capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.split(), expected)
        self.assertEqual(text.count("--get-regexp '^submodule\\.(steam-audio|nvidia-libs)/"), 1)

    def test_native_manifest_is_not_left_unlisted(self):
        text = self.native_pkgbuild()
        start = text.index("sed -i '/\"unlisted\"/d' toolmanifest.vdf")
        end = text.index("return 1; fi\n", start) + len("return 1; fi\n")
        block = "\n".join(line.strip() for line in text[start:end].splitlines())
        manifest = (
            '"manifest"\n{\n  "version" "2"\n'
            '  "commandline" "/bc250-fsr4-proton %verb%"\n'
            '  "unlisted" "1"\n  "use_sessions" "1"\n}\n'
        )
        result, edited = self.run_block(
            "f() {\n" + block + "\n}\nf", manifest, name="toolmanifest.vdf"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("unlisted", edited)
        self.assertIn('"commandline" "/bc250-fsr4-proton %verb%"', edited)
        self.assertIn('"use_sessions" "1"', edited)


if __name__ == "__main__":
    unittest.main()


class KernelPatchSetTests(unittest.TestCase):
    """The two kernel patch sets must not drift apart silently.

    They stay separate directories because each kernel family is prepared from
    its own upstream PKGBUILD and pulled from its own CachyOS tag, and any of
    those can move independently. Since Linux 7.3 became stable -- the stable
    and BORE PKGBUILDs build `cachyos-7.3.1-1`, the RC one `cachyos-7.3-rc6-1`
    -- the two sets are the same twenty-seven patches, so both allow-lists below
    are empty. When 7.2.5 backported the drm/gud change, the stable kernel
    stopped building because its set was missing a patch the RC set had had for
    weeks, and nothing said so until CI went red.

    A set can still legitimately gain length of its own once a carry becomes
    series-specific again, so the same logical patch does not always sit at the
    same number prefix in both directories. Comparison is therefore by content
    name (the part after the `NNNN-`), not by full filename or position.
    """

    STABLE = ROOT / "patches/linux-cachyos"
    RC = ROOT / "patches/linux-cachyos-rc"

    # Patches that legitimately exist in one set only, with the reason.
    # Empty since the 7.3 bump: the CH7218 allowlist and the HF-VSDB fallback
    # used to be RC-only because CachyOS's 7.2/hdmi branch already did that on
    # the stable side, and 7.3 does not -- so all three kernels need them now.
    # amdgpu-dm-rgba8888.patch was stable-only until 7.3.10 took both upstream
    # fixes (7e3c6322940e, 3024a6cb596a) that 7.4 already had.
    STABLE_ONLY = {}
    RC_ONLY = {}

    # Patches in both sets that do something different on purpose, because the
    # two series differ underneath (stable 7.3.1, RC 7.4-rc1), with the reason.
    DIFFERENT_BY_SERIES = {
        "pcon-vrr-hf-vsdb.patch":
            "7.4 parses the AMD VSDB in software and has its own HF-VSDB fallback; "
            "the RC patch only adds the PCON's SDP and VCP-rule part",
        "amdgpu-vm-update-ctx.patch":
            "7.4 adds update-context callers 7.3 does not have (amdgpu_ualink.c, "
            "the amdgpu_gem.c evf error path) and a TLB invalidation fence in "
            "amdgpu_gem_va_update_vm; 7.4-rc7 and 7.3.10's amdgpu_vm_bo_del take adev->notifier_lock "
            "for userptr BOs, which both patches reach through ctx->adev",
        "bc250-gem-va-defer-tlb-flush.patch":
            "7.4-rc7 and 7.3.10 keep the TLB flush sequence in a dma_fence_chain (amdgpu_vm_tlb_flush "
            "takes a chain node and wants the eviction lock): both settles allocate a node and leave the "
            "flush owed if they cannot; the RC takes the lock through amdgpu_vm_begin/end_critical, "
            "7.3 through amdgpu_vm_eviction_lock/unlock",
        "bc250-vm-live-flush.patch":
            "7.3's VMID manager is struct amdgpu_vmid_mgr walked by num_ids (7.4: amdgpu_kq_vmid_mgr "
            "with a vmid_mask)",
        "bc250-vm-live-flush-ack.patch":
            "7.3 has no scoped_guard over the eviction lock here and uses amdgpu_vm_eviction_lock/unlock; "
            "its VMID manager is struct amdgpu_vmid_mgr (7.4: amdgpu_kq_vmid_mgr); the comments on the "
            "fence-chain sequence name the release that brought it (7.4-rc7, 7.3.10)",
        "bc250-gem-huge-fault.patch":
            "7.4's amdgpu_gem_fault holds a runtime-PM reference around the fault, so the RC "
            "patch takes one around the 2 MiB fault too; 7.3's has none",
        "bc250-kfd-align-dword.patch":
            "7.3's VMID manager is struct amdgpu_vmid_mgr bounded by num_ids (7.4: amdgpu_kq_vmid_mgr "
            "with a vmid_mask bitmap)",
        "mm-export-batched-tlb-flush-for-drm.patch":
            "7.4 tests a hugetlb vma with vma_is_hugetlb() (7.3: is_vm_hugetlb_page())",
        "bc250-amdgpu-window-map.patch":
            "7.4 keeps struct amdgpu_vm_update_params in amdgpu_vm_internal.h (the bc250 fields and the "
            "batch struct go there), takes the eviction lock through amdgpu_vm_begin/end_critical, has an "
            "AMDGPU_PL_NPA case in the PTE loop and a UALINK ioctl before ours; since 7.4-rc7 the "
            "job id lives in the update params (7.3: an argument of prepare()). Both batches hold a "
            "dma_fence_chain node (7.4-rc7, 7.3.10), moved PDEs flush through it, and the PDE branch of "
            "amdgpu_vm_update_pdes takes the eviction lock as upstream's now does",
    }

    @staticmethod
    def content_name(patch_name):
        """Strip the leading `NNNN-` ordering prefix, e.g. '0003-foo.patch' -> 'foo.patch'."""
        return re.sub(r"^\d+-", "", patch_name)

    @classmethod
    def stable_by_content(cls):
        return {cls.content_name(p.name): p for p in cls.STABLE.glob("*.patch")}

    @classmethod
    def rc_by_content(cls):
        return {cls.content_name(p.name): p for p in cls.RC.glob("*.patch")}

    def test_the_sets_differ_only_by_documented_carries(self):
        stable = self.stable_by_content()
        rc = self.rc_by_content()
        self.assertEqual(sorted(set(rc) - set(stable)), sorted(self.RC_ONLY),
                         "a patch is in the RC set but not in the stable one")
        self.assertEqual(sorted(set(stable) - set(rc)), sorted(self.STABLE_ONLY),
                         "a patch is in the stable set but not in the RC one")

    @staticmethod
    def substance(path):
        """What a patch does, without where it happens to land.

        The two sets are regenerated against different kernels on purpose, so
        blob hashes in `index` lines and hunk offsets differ by design. What
        must not differ is the files touched and the lines changed.
        """
        touched, changed = [], []
        for line in path.read_text().splitlines():
            if line.startswith("diff --git"):
                touched.append(line)
            elif line.startswith(("+", "-")) and not line.startswith(("+++", "---")):
                changed.append(line)
        return touched, changed

    def test_shared_patches_do_the_same_thing_in_both_sets(self):
        stable = self.stable_by_content()
        rc = self.rc_by_content()
        for content_name in sorted(set(stable) & set(rc)):
            with self.subTest(patch=content_name):
                if content_name in self.DIFFERENT_BY_SERIES:
                    # still listed only while it really differs
                    self.assertNotEqual(self.substance(stable[content_name]),
                                        self.substance(rc[content_name]),
                                        "same in both sets now: drop it from DIFFERENT_BY_SERIES")
                    continue
                self.assertEqual(self.substance(stable[content_name]),
                                 self.substance(rc[content_name]))

    def test_docs_list_the_patches_that_actually_ship(self):
        """docs/PATCHES.md names the stable set in a fenced block; keep it true.

        It is the only place a reader can see what the kernels carry, and it has
        gone stale before -- it still said "nine patches" after two were added.
        """
        text = (ROOT / "docs/PATCHES.md").read_text()
        marker = "The stable and BORE kernels carry these"
        block = text.split(marker, 1)[1].split("```text", 1)[1].split("```", 1)[0]
        documented = [line.strip() for line in block.splitlines() if line.strip()]
        shipped = sorted(p.name for p in self.STABLE.glob("*.patch"))
        self.assertEqual(documented, shipped)
        self.assertIn(self.number_word(len(shipped)) + " patches", text)
        self.assertIn(self.number_word(len(shipped)) + " BC-250 patches", text)

    def test_hdmi21_patches_stay_switchable_and_default_on(self):
        """The two DCN201 display patches must stay behind amdgpu.bc250_hdmi21,
        and that switch must default to ON.

        The gist they come from has no switch at all, so a careless re-import
        would drop it: the removed line `.num_dsc = 0,` and an unguarded
        `dp_hdmi21_pcon_support = true` are the two signatures of that.

        The default is pinned because it decides what every user gets. It was
        briefly flipped off while a display blackout was suspected to be a DSC
        problem; it was then reproduced on hardware with bc250_hdmi21=0 on an
        uncompressed link, so DSC was exonerated and the default went back on.
        Changing it is a deliberate act that should fail this test first.

        Looked up by content name, not number prefix: the two sets number this
        pair differently (stable and RC have diverged in length elsewhere).
        """
        for patch_set, by_content in (
            (self.STABLE, self.stable_by_content()),
            (self.RC, self.rc_by_content()),
        ):
            for content_name in ("dcn201-hdmi21-pcon.patch", "dcn201-enable-dsc.patch"):
                text = by_content[content_name].read_text()
                with self.subTest(patch=f"{patch_set.name}/{content_name}"):
                    self.assertIn("dc->config.bc250_hdmi21", text)
                    self.assertNotIn("-\t\t.num_dsc = 0,", text)
            pcon = by_content["dcn201-hdmi21-pcon.patch"].read_text()
            self.assertIn("+\tif (dc->config.bc250_hdmi21)\n"
                          "+\t\tdc->caps.dp_hdmi21_pcon_support = true;", pcon)
            self.assertIn('module_param_named(bc250_hdmi21, amdgpu_bc250_hdmi21, int, 0444);', pcon)
            self.assertIn("+int amdgpu_bc250_hdmi21 = 1;\n", pcon,
                          "the switch must default to on")
            self.assertIn("(0 = disabled, 1 = enabled (default))", pcon,
                          "the parm description must say which way it defaults")

    def test_relink_defaults_are_pinned(self):
        """The relink patch's four defaults decide what every user gets.

        cs_relink_at_boot is the one to watch: it fires a forced re-detect on
        the first bring-up of every boot, on every board with a converter, and
        it is ON. It exists because a machine can boot with the converter
        already dropped and the rest of the mechanism cannot see a blank that
        predates the driver. Whether a second detect clears that state is not
        established -- DC already runs a full link_detect about three seconds
        earlier -- so if boot regressions appear, this is the first thing to
        turn off.

        Changing any of these should be a deliberate act that fails here first.
        """
        for patch_set, by_content in (
            (self.STABLE, self.stable_by_content()),
            (self.RC, self.rc_by_content()),
        ):
            text = by_content["cs-relink-after-long-blank.patch"].read_text()
            added = "\n".join(l[1:] for l in text.splitlines()
                               if l.startswith("+") and not l.startswith("+++"))
            with self.subTest(patch=patch_set.name):
                # 3000 sits below every observed failure (>= 4.44 s) and above
                # every observed healthy handover (<= 2.1 s measured in the
                # field). 1000 fired on healthy 1.8 s and 2.1 s switches, and a
                # re-detect costs a real modeset, so firing needlessly is worse
                # than not firing.
                self.assertIn("static uint cs_relink_ms = 3000;", added)
                self.assertNotIn("static uint cs_relink_ms = 1000;", added)
                self.assertIn("static uint cs_relink_delay_ms = 250;", added)
                self.assertIn("static uint cs_relink_cooldown_ms = 10000;", added)
                self.assertIn("static bool cs_relink_at_boot;", added,
                              "the boot re-detect must default to OFF")
                self.assertNotIn("static bool cs_relink_at_boot = true;", added)
                # one shot: it must clear its own pending flag
                self.assertIn("cs_relink_boot_pending = false;", added)
                # and it must never fire while the mechanism itself is off
                self.assertIn("if (!cs_relink_ms || cs_relink_running)", added)
                # the cooldown is the loop breaker and must stay stamped on
                # every exit path, including the failures
                self.assertIn("cs_relink_last_run = jiffies ? jiffies : 1;", added)
                # ...but the speculative boot shot must NOT start that clock,
                # or the first genuine long blank of the boot is refused --
                # and on a normal startup that blank lands inside the cooldown
                self.assertIn("if (!cs_relink_is_boot_run)\n\t\tcs_relink_last_run", added,
                              "the boot shot must not burn the cooldown")
                # the boot shot must expire, or a board powered up before its
                # TV spends it hours later on an unrelated hotplug
                self.assertIn("CS_RELINK_BOOT_WINDOW_MS", added)
                self.assertIn("time_after(jiffies, (unsigned long)INITIAL_JIFFIES +", added)

    def test_ch7218_quirk_is_opt_in_and_every_change_is_behind_the_switch(self):
        """The CH7218 adapter quirk must default OFF and be fully gated.

        Working CH7218 adapters are indistinguishable from broken ones in the
        DPCD, so a quirk that applied itself would override correct information
        reported by a healthy adapter. The requirement is stronger than "has a
        switch": with amdgpu.bc250_ch7218_quirk unset, *nothing* the patch adds
        may take effect.

        The version this was adapted from failed exactly that. It gated only
        its capability helper on dp_hdmi21_pcon_support -- which defaults on --
        and left the dongle_type reclassification, the DSC_SUPPORT bit and a
        FreeSync allowlist entry with no gate at all.

        So this pins three things: the default is off, every function that
        mutates link state begins by consulting the switch, and no static
        table is edited (a table entry cannot be gated at all).

        The DSC_SUPPORT restore is deliberately NOT here any more -- it lives
        in ch7218-dsc-restore.patch and is unconditional, for the reasons that
        patch's own test records.
        """
        for patch_set, by_content in (
            (self.STABLE, self.stable_by_content()),
            (self.RC, self.rc_by_content()),
        ):
            text = by_content["ch7218-pcon-quirk.patch"].read_text()
            added = [line[1:] for line in text.splitlines()
                     if line.startswith("+") and not line.startswith("+++")]
            body = "\n".join(added)
            with self.subTest(patch=patch_set.name):
                self.assertIn("int amdgpu_bc250_ch7218_quirk;", body,
                              "the switch must default to off, i.e. no ' = 1'")
                self.assertNotIn("int amdgpu_bc250_ch7218_quirk = 1;", body)
                self.assertIn("module_param_named(bc250_ch7218_quirk, "
                              "amdgpu_bc250_ch7218_quirk, int, 0444);", body)
                self.assertIn("(0 = disabled (default), 1 = enabled)", body,
                              "the parm description must say which way it defaults")

                # every mutating helper consults the switch before touching
                # anything; bc250_ch7218_quirk_wanted() is that single gate
                # the switch is consulted in the gate the mutating helper calls
                self.assertIn("static bool bc250_ch7218_quirk_wanted(const struct dc_link *link)",
                              body)
                self.assertIn("return bc250_ch7218_detected(link) &&\n\t       link->dc->config.bc250_ch7218_quirk;", body)
                helper = "bc250_ch7218_force_converter_identity"
                defn = body.split(f"static void {helper}(struct dc_link *link)\n{{", 1)
                self.assertEqual(len(defn), 2, f"{helper} must be defined")
                self.assertIn("if (!bc250_ch7218_quirk_wanted(link))\n\t\treturn;",
                              defn[1][:400],
                              f"{helper} must return before mutating anything")
                # the DSC restore moved to its own, unconditional patch: this
                # one must not carry it back in, gated or otherwise
                self.assertNotIn("bc250_ch7218_restore_dsc_support", body)
                self.assertNotIn("DSC_SUPPORT = true", body)

                # a static table entry cannot be switched off at runtime, so
                # the quirk must not add one
                self.assertNotIn("dm_freesync_pcon_whitelist", body)
                self.assertNotIn("dm_helpers_is_vrr_pcon_allowlist", body)
                self.assertNotIn("DP_BRANCH_DEVICE_ID_2B02F0", body,
                                 "the define belongs to ch7218-vrr-allowlist.patch; "
                                 "use the file-local constant instead")

    def test_ch7218_dsc_restore_is_unconditional_but_cannot_lie(self):
        """The DSC restore runs without a parameter, so its gate is the proof.

        It is split out of the opt-in quirk precisely because it cannot
        override a correct report: it must return when DSC_SUPPORT is already
        set, and return when the capability block is empty. What is left is the
        one state that cannot describe real hardware -- a decoder that reports
        its revision, slices and bits-per-pixel while claiming not to exist.
        If a future edit gates it on the module parameter, the split has been
        undone; if an edit drops either early return, it starts inventing a
        decoder on adapters that never had one.
        """
        for patch_set, by_content in (
            (self.STABLE, self.stable_by_content()),
            (self.RC, self.rc_by_content()),
        ):
            with self.subTest(patch_set=patch_set.name):
                text = by_content["ch7218-dsc-restore.patch"].read_text()
                added = [line[1:] for line in text.splitlines()
                         if line.startswith("+") and not line.startswith("+++")]
                body = "\n".join(added)
                defn = body.split(
                    "static void bc250_ch7218_restore_dsc_support(struct dc_link *link)\n{", 1)
                self.assertEqual(len(defn), 2, "the helper must be defined here")
                helper = defn[1]
                # identity only -- never the module parameter
                self.assertIn("if (!bc250_ch7218_detected(link))\n\t\treturn;", helper[:400])
                self.assertNotIn("bc250_ch7218_quirk_wanted", body)
                self.assertNotIn("config.bc250_ch7218_quirk", body)
                # and it still refuses the two cases where it would be lying
                self.assertIn(
                    "if (dsc_caps->dsc_basic_caps.fields.dsc_support.DSC_SUPPORT)\n\t\treturn;",
                    helper)
                self.assertIn("DP_DSC_REV - DP_DSC_SUPPORT", helper)
                self.assertIn("DP_DSC_SLICE_CAP_1 - DP_DSC_SUPPORT", helper)
                self.assertIn("DP_DSC_MAX_BITS_PER_PIXEL_LOW - DP_DSC_SUPPORT", helper)
                # no static tables, and it adds no module parameter of its own
                self.assertNotIn("module_param_named", body)
                self.assertNotIn("dm_freesync_pcon_whitelist", body)
                # it is in both sets, so it is not an RC-only carry
                self.assertIn("ch7218-dsc-restore.patch", self.stable_by_content())
                self.assertIn("ch7218-dsc-restore.patch", self.rc_by_content())

    def test_pcon_force_dsc_is_opt_in_and_only_fills_an_empty_block(self):
        """The force-DSC experiment must default OFF and touch only silence.

        It invents a DSC decoder for an adapter that reports none. That is a
        probe of the adapter's firmware, so it must never reach an adapter
        that said anything about DSC (a CH7218 with a cleared bit belongs to
        the quirk, not to this), must not edit any static table, and must
        return before mutating anything unless the parameter is set.
        """
        for patch_set, by_content in (
            (self.STABLE, self.stable_by_content()),
            (self.RC, self.rc_by_content()),
        ):
            with self.subTest(patch_set=patch_set.name):
                text = by_content["pcon-force-dsc.patch"].read_text()
                added = [line[1:] for line in text.splitlines()
                         if line.startswith("+") and not line.startswith("+++")]
                body = "\n".join(added)
                # default off: a bare int definition, no initialiser
                self.assertIn("int amdgpu_bc250_pcon_force_dsc;", body)
                self.assertIn("module_param_named(bc250_pcon_force_dsc, amdgpu_bc250_pcon_force_dsc, int, 0444);", body)
                self.assertIn("init_data.flags.bc250_pcon_force_dsc = (amdgpu_bc250_pcon_force_dsc != 0);", body)
                # the helper consults the switch before it touches anything
                defn = body.split("static void bc250_pcon_force_dsc(struct dc_link *link)\n{", 1)
                self.assertEqual(len(defn), 2)
                head = defn[1][:400]
                self.assertIn("if (!link->dc->config.bc250_pcon_force_dsc ||", head)
                self.assertLess(head.index("config.bc250_pcon_force_dsc"), head.index("memcpy") if "memcpy" in head else 10**6)
                # only an all-zero block is filled in
                self.assertIn("if (dsc_caps->dsc_basic_caps.raw[i])\n\t\t\treturn;", defn[1])
                self.assertIn("dongle_type != DISPLAY_DONGLE_DP_HDMI_CONVERTER", defn[1])
                # template: DSC_SUPPORT set, passthrough clear, DSC 1.2
                self.assertIn("0x01, 0x21, 0x00, 0x07, 0x3b, 0x04, 0x01, 0xc0,", body)
                # it is called right after the quirk's restore, inside the DC_OK branch
                self.assertIn("bc250_pcon_force_dsc(link);", body)
                # no static tables
                self.assertNotIn("dm_freesync_pcon_whitelist", body)
                self.assertNotIn("DP_BRANCH_DEVICE_ID_", body)

    def test_rc_pcon_vrr_fallback_keeps_the_dpcd_gates(self):
        """The 7.4 PCON HF-VSDB patch only completes upstream's fallback.

        7.4 parses the AMD VSDB in software and falls back to the HF-VSDB range
        by itself. The RC patch may only add, for an allowlisted PCON whose TV
        has no AMD VSDB, the SDP v1.3 packing and the adaptive-sync type, and
        exempt exactly that case from the MCCS VCP-code rule. The Adaptive-Sync
        SDP, Ignore-MSA and allowlist gates must still decide, in one file, all
        inside amdgpu_dm_update_freesync_caps (on 7.4 the 7.3 patch applied
        with fuzz inside apply_dsc_policy_for_stream instead).
        """
        patch = self.rc_by_content()["pcon-vrr-hf-vsdb.patch"]
        touched, changed = self.substance(patch)
        self.assertEqual([t.split(" b/")[1] for t in touched],
                         ["drivers/gpu/drm/amd/display/amdgpu_dm/amdgpu_dm_connector.c"])
        body = "\n".join(l[1:] for l in changed if l.startswith("+"))
        self.assertIn("if (!has_vsdb && as_type == FREESYNC_TYPE_PCON_IN_WHITELIST && freesync_capable &&",
                      body)
        self.assertIn("amdgpu_dm_connector->pack_sdp_v1_3 = true;", body)
        self.assertIn("amdgpu_dm_connector->as_type = as_type;", body)
        self.assertIn("!sink->edid_caps.freesync_vcp_code && !pcon_hf_vrr)", body)
        self.assertNotIn("dm_get_adaptive_sync_support_type", body)
        self.assertNotIn("dm_freesync_pcon_whitelist", body)
        self.assertNotIn("as_type = FREESYNC_TYPE", body)
        removed = [l for l in changed if l.startswith("-")]
        self.assertEqual(removed, ["-\t    !sink->edid_caps.freesync_vcp_code)"],
                         "only the VCP rule's condition may change")
        hunks = [l for l in patch.read_text().splitlines() if l.startswith("@@")]
        self.assertTrue(hunks)
        for hunk in hunks:
            self.assertIn("amdgpu_dm_update_freesync_caps", hunk)

    def test_rc_vrr_allowlist_patch_adds_exactly_one_entry(self):
        """The allowlist patch is one table entry and its define.

        It exists because CachyOS's 7.3 HDMI branch dropped the CH7218 from
        dm_freesync_pcon_whitelist that its 7.2 branch carries -- re-checked
        against `cachyos-7.3.0-2` on 2026-10-21, so both sets carry it. It must
        stay that small: anything else belongs in the gated quirk, and when
        upstream gains the ID itself the duplicate define must make the build
        fail rather than be papered over.
        """
        text = self.rc_by_content()["ch7218-vrr-allowlist.patch"].read_text()
        touched, changed = self.substance(self.rc_by_content()["ch7218-vrr-allowlist.patch"])
        self.assertEqual(
            [t.split(" b/")[1] for t in touched],
            ["drivers/gpu/drm/amd/display/amdgpu_dm/amdgpu_dm_helpers.c",
             "drivers/gpu/drm/amd/display/include/ddc_service_types.h"])
        self.assertEqual(changed, [
            "+\tDP_BRANCH_DEVICE_ID_2B02F0,",
            "+#define DP_BRANCH_DEVICE_ID_2B02F0 0x2B02F0 /* Chrontel CH7218 */",
        ])
        # and the gated quirk must not have quietly absorbed it
        quirk = self.rc_by_content()["ch7218-pcon-quirk.patch"].read_text()
        self.assertNotIn("dm_freesync_pcon_whitelist", quirk)

    @staticmethod
    def number_word(n):
        ones = ["", "one", "two", "three", "four", "five", "six", "seven",
                "eight", "nine", "ten", "eleven", "twelve", "thirteen",
                "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
                "nineteen"]
        tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty",
                "seventy", "eighty", "ninety"]
        assert 0 < n < 100, n
        if n < 20:
            return ones[n]
        return tens[n // 10] + ("-" + ones[n % 10] if n % 10 else "")


class ReadmePackageTableTests(unittest.TestCase):
    """The README's "What you get" table must only name packages this repo builds.

    It listed `nct6687d-dkms` -- a package that has never existed here; the
    driver is compiled into the kernel packages -- and a reader tried to
    install it. Every backticked name in that table has to map to a build
    script or a kernel family.
    """

    def test_every_package_in_the_table_is_built_here(self):
        text = (ROOT / "README.md").read_text()
        start = text.index("## What you get")
        end = text.index("\n## ", start + 1)
        rows = [l for l in text[start:end].splitlines() if l.startswith("| `")]
        self.assertGreater(len(rows), 5)
        built = {p.name[len("build-"):-len("-package.sh")]
                 for p in (ROOT / "scripts").glob("build-*-package.sh")}
        # scripts/build-package.sh builds the three kernel families; mesa and
        # mesa-git each produce a lib32 split alongside; build-gamescope-package.sh
        # builds lib32-gamescope after gamescope.
        built |= {"linux-cachyos-bc250", "lib32-mesa-git", "lib32-gamescope"}
        for row in rows:
            for name in re.findall(r"`([^`]+)`", row.split("|")[1]):
                with self.subTest(package=name):
                    self.assertIn(name, built)


class MetapackageDocsTests(unittest.TestCase):
    """The README's metapackage list must match what the metapackage installs.

    The list is the only place a user can see what `-meta` pulls in before
    installing it, so a stale one is a user-facing lie. It went stale once
    already: `proton-cachyos-slr-bc250` was added to `depends=` and the README
    kept describing "the two Proton packages", sizes and Steam entries included.
    """

    PKGBUILD = ROOT / "packages/linux-cachyos-bc250-meta/PKGBUILD"
    README = ROOT / "README.md"

    def depends(self):
        text = self.PKGBUILD.read_text()
        body = text.split("depends=(", 1)[1].split(")", 1)[0]
        names = []
        for line in body.splitlines():
            line = line.split("#", 1)[0].strip().strip("'\"")
            if line:
                names.append(line)
        return names

    def documented(self):
        lines = self.README.read_text().splitlines()
        start = lines.index("## linux-cachyos-bc250-meta")
        names, seen_list = [], False
        for line in lines[start:]:
            if line.startswith("- `"):
                seen_list = True
                names.append(line.split("`")[1])
            elif seen_list and not line.strip():
                break
        return names

    def test_readme_lists_exactly_what_the_metapackage_depends_on(self):
        self.assertEqual(sorted(self.documented()), sorted(self.depends()))

    def test_readme_does_not_miscount_the_proton_packages(self):
        protons = [d for d in self.depends() if "proton" in d]
        text = self.README.read_text()
        wrong = [phrase for phrase in ("The two Proton packages",
                                       "both FSR4 Proton packages",
                                       "two entries in Steam")
                 if phrase in text]
        self.assertEqual(wrong, [],
                         "README still describes a different number of Proton "
                         "packages than the %d the metapackage installs" % len(protons))


class SlrPackageTests(unittest.TestCase):
    """The Steam Linux Runtime package's promises, checked at the source.

    This one exists for a single reason -- it runs inside the Steam Linux
    Runtime, which is what a game with EasyAntiCheat or BattlEye needs and what
    proton-cachyos-native-bc250 cannot do. Everything else about it duplicates
    the native package, so the checks here are about not losing that.
    """

    TEMPLATE = ROOT / "packages/proton-cachyos-slr-bc250/PKGBUILD.in"

    def test_the_build_refuses_a_tree_without_the_runtime_manifest(self):
        text = self.TEMPLATE.read_text()
        self.assertIn('grep -q \'"require_tool_appid"\' toolmanifest.vdf', text)
        # ...and says why, rather than failing with a bare grep exit code.
        self.assertIn("not a Steam Linux Runtime build", text)

    def test_it_uses_the_cachyos_rooted_protonfixes_patch(self):
        # CachyOS patch upscalers.py several times before this package sees it,
        # so the GE-rooted copy does not apply. Picking the wrong one would
        # leave the launch fetching its upscaler manifest from the network.
        script = (ROOT / "scripts/build-proton-cachyos-slr-bc250-package.sh").read_text()
        self.assertIn("stage_fsr4_payload_sources \"$ROOT_DIR\" \"$BUILD_DIR\" proton-cachyos",
                      script)

    def test_the_package_wraps_a_tree_it_did_not_build_itself(self):
        # The compile needs Valve's SDK image, which makepkg cannot start. The
        # script must therefore fail with instructions rather than silently
        # packaging nothing.
        script = (ROOT / "scripts/build-proton-cachyos-slr-bc250-package.sh").read_text()
        self.assertIn("build-proton-runtime-dist.sh", script)
        self.assertIn("has not been built yet", script)

    def test_every_proton_package_ships_the_same_payload_inputs(self):
        # Three packages, one payload. A variant that reached only two of them
        # would be a silent difference in what users get.
        templates = {
            "slr": self.TEMPLATE.read_text(),
            "ge": (ROOT / "packages/protonge-latest-bc250/PKGBUILD.in").read_text(),
            "native": (ROOT / "scripts/prepare-proton-cachyos-native-pkgbuild.sh").read_text(),
        }
        for name, text in templates.items():
            with self.subTest(package=name):
                # Since 2026-11-08 (owner): one FreeFG payload with HLX FSR 4,
                # HLX DLSS Model E and Preset K (from the HelixSR archive), FSR4
                # RC12 and HLX FSR 4 Full (from the Scaler part of HelixSR
                # 3.3.0), so there is no default variant to name.
                self.assertNotIn("--default", text)
                self.assertIn("--fsr4-bridge", text)
                self.assertIn("bc250-fsr4-dll-4.0.0-rc12.zip", text)
                self.assertIn("646778a0d06c42bf3cdcc99f9396680f5cc4a33658b90c0889fd15751bfb800d", text)
                self.assertIn("--helixsr-ngx", text)
                self.assertIn("HelixSR-3.3.0-20261112-network.zip", text)
                self.assertIn("--helixsr-full", text)
                self.assertIn("HelixSR-3.3.0-20261112-Scaler-2.3.0-core.zip", text)
                self.assertIn("4484a0990880e2f6607a0d06adee18af7ff30477b73d6d52824bb96543b5e7ab", text)
                self.assertIn("99fd7eaf07e1b23a6b38dba24453e28f0d957a1ee800a1f26c3d3b070f88338c", text)
                # 3.3.0 carries the #187 fix (R10G10B10A2): no test DLL any more.
                self.assertNotIn("--helixsr-full-dll", text)
                self.assertNotIn("fix187", text)
                self.assertIn("--freefg", text)
                self.assertIn("freefg-1.4.0.zip", text)
                self.assertIn("--freefg-ini", text)
                self.assertIn("7c47167e814469dd887354191786f908c5b8d78de92d384b3e7e3814ac97ccc8", text)
                self.assertIn("6fa3a44d27acb331d21169549d9b0bbd5bf283a0f37ef169172d4cb65614ef35", text)
                # MFG Unlocker 1.7.0, the newest release, with its license.
                self.assertIn("MFGUnlocker-v1.7.0.zip", text)
                self.assertIn("5bd19d03288e1ece1d0bb2030ac072b36758045028da192044dcaad73fd901dd", text)
                self.assertIn("MFGUnlocker-LICENSE-v1.7.0.txt", text)
                self.assertNotIn("v1.6.0", text)
                # Gone: HelixSR Scaler as a variant, the stock nightly's
                # variants with the AMD-signed and the older bridges.
                for gone in ("HelixSR Scaler", "--ffx-sdk", "--helixsr-scaler", "--freefg-bridge",
                             "signedbin", "4.1.1b", "rc9", "rc10", "rc11", "HelixSR-2.0.0"):
                    self.assertNotIn(gone, text)

    def test_the_metapackage_pulls_in_all_three(self):
        pkgbuild = (ROOT / "packages/linux-cachyos-bc250-meta/PKGBUILD").read_text()
        for package in ("protonge-latest-bc250", "proton-cachyos-native-bc250",
                        "proton-cachyos-slr-bc250"):
            self.assertIn(f"'{package}'", pkgbuild)

    def test_dependency_installer_never_lets_awk_close_the_pipe_on_bsdtar(self):
        """install-proton-build-deps.sh reads package metadata through
        `bsdtar -xOf ... | awk`. An awk that `exit`s on its first match closes
        the pipe while bsdtar may still be writing; bsdtar then exits nonzero
        on EPIPE, and under the script's `set -Eeuo pipefail` the assignment
        it feeds fails silently. It depends on how bsdtar chunks a given desc
        in a given database build, so it worked for weeks and then took
        proton-cachyos-native-bc250 down with no error line. awk has to read
        to end of stream.
        """
        text = (ROOT / "scripts/install-proton-build-deps.sh").read_text()
        for line in text.splitlines():
            if "awk" in line and "bsdtar" in text:
                self.assertNotIn("exit }", line, line)
        self.assertIn("!done", text)

    def test_the_component_is_wired_into_ci(self):
        # A package nothing builds is a package nobody gets.
        for path, needle in (
            ("scripts/ci-build.sh", "build-proton-cachyos-slr-bc250-package.sh"),
            ("scripts/source-fingerprint.sh", "proton-cachyos-slr-bc250)"),
            ("scripts/finalize-repository.sh", "proton-cachyos-slr-bc250-info.env"),
            (".github/workflows/build-release.yml", "BUILD_PROTON_CACHYOS_SLR_BC250"),
            (".github/workflows/build-release.yml", "build-proton-runtime-dist.sh"),
        ):
            with self.subTest(path=path):
                self.assertIn(needle, (ROOT / path).read_text())


class Bc250CecPackageTests(unittest.TestCase):
    """The CEC package's safety properties, checked at the source.

    It runs as root and writes to a debugfs entry that forces a real DRM
    hotplug cycle -- the two things worth pinning are that it can never do
    that on a false read at startup (a display already on when the service
    starts must not glitch the picture), and that a power command is never
    sent to the display, both promised in the README and the PKGBUILD.
    """

    PKG_DIR = ROOT / "packages/bc250-cec"
    DAEMON = PKG_DIR / "bc250-cec-daemon.sh"

    def test_never_sends_a_power_or_unconditional_input_switch_command(self):
        # Flag-shaped, not a bare word: the daemon's own top-of-file comment
        # legitimately says "no <standby>" in prose explaining this promise.
        # --active-source is the one deliberate, opt-in exception (off by
        # default -- see test_switch_input_is_opt_in_and_off_by_default),
        # so it is checked separately rather than forbidden outright here.
        text = self.DAEMON.read_text()
        for flag in ("--standby", "--image-view-on", "--text-view-on"):
            self.assertNotIn(flag, text,
                             f"the daemon must only query power state, never pass {flag} to cec-ctl")
        # The three real invocations this feature needs: discover, claim, query.
        for flag in ("--list-devices", "--playback", "--give-device-power-status"):
            self.assertIn(flag, text)

    def test_switch_input_is_opt_in_and_off_by_default(self):
        # The one command pair in the whole daemon that can change the
        # display's active input or the AVR's audio selection -- must
        # default to off, and must only ever be wired to the power-on
        # trigger (switching again after the TV already switched to us
        # via the active-source trigger would be pointless, and is not
        # what the user asked for).
        text = self.DAEMON.read_text()
        self.assertIn('SWITCH_INPUT_ON_POWER_ON="${BC250_CEC_SWITCH_INPUT_ON_POWER_ON:-0}"', text)
        self.assertIn('SWITCH_INPUT_DELAY_S="${BC250_CEC_SWITCH_INPUT_DELAY_S:-3}"', text)
        self.assertIn('--active-source "phys-addr=$own_addr"', text)
        self.assertIn("do_switch_input=0", text,
                      "the active_source trigger branch must hardcode this off")

    def test_switch_input_also_requests_avr_audio(self):
        # Hardware-observed 2026-09-28: <Active Source> alone only
        # switches the TV's picture -- the AVR's own audio-source
        # selection is independent and falls back to "TV Audio (ARC)"
        # otherwise, the same as it does for a native TV app.
        # SYSTEM_AUDIO_MODE_REQUEST must go unicast to logical address 5
        # (the AVR, spec-fixed like the TV always being 0), not broadcast.
        text = self.DAEMON.read_text()
        self.assertIn("AUDIO_SYSTEM_LOGICAL_ADDRESS=5", text)
        self.assertIn('--to "$AUDIO_SYSTEM_LOGICAL_ADDRESS"', text)
        self.assertIn('--system-audio-mode-request "phys-addr=$own_addr"', text)

    def test_custom_power_commands_come_only_from_the_config_file(self):
        # The service runs unconfined as root, so the safety property that
        # matters is not "this can't run arbitrary code" (it deliberately
        # can, on request) but "nothing received over CEC can choose what
        # runs" -- the command path is read once from the environment
        # (ultimately /etc/bc250-cec.conf, root-owned) and never built
        # from, or influenced by, any cec-ctl output.
        text = self.DAEMON.read_text()
        self.assertIn('ON_POWER_ON_COMMAND="${BC250_CEC_ON_POWER_ON_COMMAND:-}"', text)
        self.assertIn('ON_POWER_OFF_COMMAND="${BC250_CEC_ON_POWER_OFF_COMMAND:-}"', text)
        self.assertIn('run_custom_command "$ON_POWER_ON_COMMAND" "power-on"', text)
        self.assertIn('run_custom_command "$ON_POWER_OFF_COMMAND" "power-off"', text)
        # Backgrounded: an arbitrarily slow user script must never block
        # the poll loop's own CEC detection.
        self.assertIn('"$cmd" &', text)

    def test_power_off_command_requires_a_confirmed_standby_reply(self):
        # Hardware-observed 2026-09-28: this board's own replug/
        # active-source broadcasts transiently disrupt CEC communication
        # for a few seconds afterward. query_power_state() previously
        # collapsed any non-"on" reply (including no reply / a comms
        # error) into a plain "off", which let a self-inflicted hiccup
        # right after a real power-ON fire the power-OFF custom command.
        # Only a literal "pwr-state: standby" reply may now read as "off".
        text = self.DAEMON.read_text()
        self.assertIn("pwr-state: standby", text)
        self.assertIn('printf \'unknown\\n\'', text)
        self.assertIn('"$prev_state" == on && "$state" == off', text)

    def test_power_on_command_shares_the_replug_cooldown(self):
        # Hardware-observed 2026-09-28: calling run_custom_command for
        # ON_POWER_ON_COMMAND directly from the poll loop (outside
        # fire_trigger()'s cooldown gate) let a noise-induced repeat
        # off->on blip fire the custom command a second time even when
        # fire_trigger() itself correctly cooldown-suppressed the replug.
        # It must run from inside fire_trigger()'s cooldown-gated branch,
        # not be called separately from poll_power_loop.
        text = self.DAEMON.read_text()
        self.assertIn("do_custom_command", text)
        self.assertNotIn('run_custom_command "$ON_POWER_ON_COMMAND" "power-on"\n                run_custom_command',
                          text)
        # Only one call site for the power-on command, and it must be
        # inside fire_trigger (between its def and the next top-level
        # function), not inside poll_power_loop.
        fire_trigger_body = text[text.index("fire_trigger() {"):text.index("run_custom_command() {")]
        self.assertIn('run_custom_command "$ON_POWER_ON_COMMAND" "power-on"', fire_trigger_body)
        poll_loop_body = text[text.index("poll_power_loop() {"):text.index("monitor_active_source_loop() {")]
        self.assertNotIn("ON_POWER_ON_COMMAND", poll_loop_body)

    def test_custom_power_commands_documented_and_off_by_default(self):
        conf = (self.PKG_DIR / "bc250-cec.conf").read_text()
        self.assertIn("BC250_CEC_ON_POWER_ON_COMMAND", conf)
        self.assertIn("BC250_CEC_ON_POWER_OFF_COMMAND", conf)
        # Commented out (no bare "KEY=" line) -- disabled unless the user
        # opts in by uncommenting and pointing it at their own script.
        self.assertNotRegex(conf, r'(?m)^BC250_CEC_ON_POWER_(ON|OFF)_COMMAND=')

    def test_a_display_already_on_at_startup_does_not_trigger_a_replug(self):
        # The first poll must only ever set the baseline, never fire the
        # power-on/power-off branches -- both are gated behind
        # baseline_set already being true, so this pins the gate exists
        # rather than being lost in a future rewrite.
        text = self.DAEMON.read_text()
        self.assertIn("if (( baseline_set )); then", text)
        self.assertIn("baseline_set=1", text)

    def test_the_debugfs_path_is_discovered_not_hardcoded(self):
        text = self.DAEMON.read_text()
        self.assertIn("/sys/kernel/debug/dri/*/", text)
        self.assertNotIn("DP-1/trigger_hotplug", text)

    def test_pkgbuild_depends_on_v4l_utils(self):
        text = (self.PKG_DIR / "PKGBUILD").read_text()
        self.assertIn("'v4l-utils'", text)

    def test_pkgbuild_depends_on_the_wake_key_injection_stack(self):
        text = (self.PKG_DIR / "PKGBUILD").read_text()
        self.assertIn("'python'", text)
        self.assertIn("'python-evdev'", text)

    def test_relinks_with_an_unpinned_retrain_by_default(self):
        # A CH7218 only restarts its HDMI output on a DP link retrain
        # (reproduced 2026-10-03). The retrain goes through link_settings
        # with an invalid "0 0": that clears forced settings and retrains at
        # the driver's own choice. A valid "<lanes> <rate>" would pin those
        # settings until reboot, so it must never be what gets written.
        text = self.DAEMON.read_text()
        self.assertIn('RELINK_METHOD="${BC250_CEC_RELINK_METHOD:-retrain}"', text)
        self.assertIn("echo '0 0' > \"$trigger_path\"", text)
        self.assertNotRegex(text, r"echo '[124] 0x[0-9a-f]+' >")
        # The old replug stays reachable, and is the fallback.
        self.assertIn('find_debugfs_file "$connector" trigger_hotplug', text)

    def test_injects_a_wake_keypress_after_the_replug_not_a_cec_command(self):
        # Steam/gamescope can be left on a black screen instead of its
        # screensaver after a hotplug replug -- this is a uinput keypress,
        # not a CEC message, so it must not appear alongside the other
        # forbidden cec-ctl flags and must be skippable via an empty key.
        # F15 (not F13): not present on physical keyboards at all, the
        # user's explicit choice over the original default.
        text = self.DAEMON.read_text()
        self.assertIn("from evdev import UInput", text)
        self.assertIn('WAKE_KEY="${BC250_CEC_WAKE_KEY:-KEY_F15}"', text)
        self.assertIn('[[ -n "$WAKE_KEY" ]] || return 0', text)

    def test_config_file_is_wired_up_as_an_environment_file_not_sourced(self):
        # /etc/bc250-cec.conf must be read by systemd itself
        # (EnvironmentFile=), never sourced as shell inside the daemon --
        # an edited config file must not be able to run arbitrary commands.
        service = (self.PKG_DIR / "bc250-cec.service").read_text()
        self.assertIn("EnvironmentFile=-/etc/bc250-cec.conf", service)
        self.assertNotIn("source /etc/bc250-cec.conf", self.DAEMON.read_text())
        self.assertNotIn(". /etc/bc250-cec.conf", self.DAEMON.read_text())

    def test_config_file_is_shipped_and_backed_up(self):
        # backup= so pacman preserves a user's edits across upgrades
        # (.pacnew if the shipped defaults ever change) instead of
        # silently overwriting them.
        pkgbuild = (self.PKG_DIR / "PKGBUILD").read_text()
        self.assertIn("backup=('etc/bc250-cec.conf')", pkgbuild)
        self.assertIn("'bc250-cec.conf'", pkgbuild)
        self.assertIn('"$pkgdir/etc/bc250-cec.conf"', pkgbuild)
        self.assertTrue((self.PKG_DIR / "bc250-cec.conf").exists())

    def test_config_file_documents_every_setting_the_daemon_reads(self):
        conf = (self.PKG_DIR / "bc250-cec.conf").read_text()
        daemon = self.DAEMON.read_text()
        for var in (
            "BC250_CEC_DISPLAY_NAME",
            "BC250_CEC_HOTPLUG_ON_POWER_ON",
            "BC250_CEC_HOTPLUG_ON_ACTIVE_SOURCE",
            "BC250_CEC_WAKE_KEY_ON_POWER_ON",
            "BC250_CEC_WAKE_KEY_ON_ACTIVE_SOURCE",
            "BC250_CEC_WAKE_KEY",
            "BC250_CEC_WAKE_DELAY_S",
            "BC250_CEC_POLL_INTERVAL_S",
            "BC250_CEC_TRIGGER_COOLDOWN_S",
            "BC250_CEC_SWITCH_INPUT_ON_POWER_ON",
            "BC250_CEC_SWITCH_INPUT_DELAY_S",
        ):
            with self.subTest(var=var):
                self.assertIn(var, conf, f"{var} must be documented in bc250-cec.conf")
                self.assertIn(var, daemon, f"{var} must actually be read by the daemon")

    def test_hotplug_and_wake_key_are_independently_switchable_per_trigger(self):
        # The two trigger sources (power-on, active-source) must each be
        # able to turn the replug and the wake keypress on or off on their
        # own -- e.g. disabling one source's replug must not silently also
        # disable its wake keypress, or the other source's behavior.
        text = self.DAEMON.read_text()
        self.assertIn('HOTPLUG_ON_POWER_ON="${BC250_CEC_HOTPLUG_ON_POWER_ON:-1}"', text)
        self.assertIn('HOTPLUG_ON_ACTIVE_SOURCE="${BC250_CEC_HOTPLUG_ON_ACTIVE_SOURCE:-1}"', text)
        # Off by default since the retrain replaced the replug (2026-10-04).
        self.assertIn('WAKE_KEY_ON_POWER_ON="${BC250_CEC_WAKE_KEY_ON_POWER_ON:-0}"', text)
        self.assertIn('WAKE_KEY_ON_ACTIVE_SOURCE="${BC250_CEC_WAKE_KEY_ON_ACTIVE_SOURCE:-0}"', text)
        self.assertIn('fire_trigger "$trigger_path" "$connector" "$cec_dev" "$own_addr" power_on', text)
        self.assertIn('fire_trigger "$trigger_path" "$connector" "$cec_dev" "$own_addr" active_source', text)

    def test_display_name_is_configurable(self):
        text = self.DAEMON.read_text()
        self.assertIn('OSD_NAME="${BC250_CEC_DISPLAY_NAME:-SteamOS}"', text)

    def test_service_requires_root_and_documents_why(self):
        # No User= override: the debugfs write needs root outright
        # (/sys/kernel/debug is 0700 root:root), so this must stay unset
        # rather than someone adding User= to "harden" it and silently
        # breaking the one privileged write the service exists to do.
        text = (self.PKG_DIR / "bc250-cec.service").read_text()
        self.assertNotIn("User=", text)

    def test_pkgbuild_wires_up_the_install_scriptlet(self):
        # Found 2026-09-27: the .install file existed and was pinned by
        # tests that read it straight off disk, but the PKGBUILD never had
        # an install= line, so makepkg never actually embedded it in the
        # built package -- none of post_install/post_upgrade/pre_remove/
        # post_remove had ever run for any real user, on any version.
        text = (self.PKG_DIR / "PKGBUILD").read_text()
        self.assertIn("install=bc250-cec.install", text)

    def test_enabled_by_default(self):
        text = (self.PKG_DIR / "bc250-cec.install").read_text()
        self.assertIn("systemctl enable --now bc250-cec.service", text,
                      "post_install must enable and start the service")
        self.assertIn("pre_remove()", text)
        self.assertIn("systemctl disable --now bc250-cec.service", text,
                      "removal must disable/stop it, and from pre_remove (while the"
                      " unit file this names still exists), not post_remove")

    def test_self_heals_a_lost_logical_address_claim(self):
        # Hardware-observed 2026-09-27: a real display power cycle can leave
        # the adapter fully unconfigured (LA mask 0x0000), which a pre-fix
        # daemon read as plain "off" forever with no way back. Must detect
        # and re-claim rather than silently going blind.
        text = self.DAEMON.read_text()
        self.assertIn("unconfigured", text)
        self.assertIn("claim_logical_address", text)

    def test_watches_for_active_source_switches_to_us(self):
        # The power-status poll alone cannot see an input switch that
        # happens while the display never goes to standby -- this is the
        # second, independent trigger path added to cover that case.
        text = self.DAEMON.read_text()
        self.assertIn("SET_STREAM_PATH", text)
        self.assertIn("ACTIVE_SOURCE", text)
        self.assertIn("own_physical_address", text)

    def test_active_source_monitor_ignores_its_own_broadcasts(self):
        # Hardware-observed 2026-09-28: with SWITCH_INPUT_ON_POWER_ON on,
        # our own ACTIVE_SOURCE broadcast shows up in `cec-ctl -m` as
        # "Transmitted by Playback Device 1 to all (...): ACTIVE_SOURCE"
        # -- confirmed the monitor loop detected its own transmission as
        # if the TV had switched to us. Must only match "Received from"
        # lines, never "Transmitted by" ones.
        text = self.DAEMON.read_text()
        self.assertIn("^Received from.*(SET_STREAM_PATH|ACTIVE_SOURCE)", text)

    def test_monitor_loop_reattaches_instead_of_exiting(self):
        # Hardware-observed 2026-09-27: firing our own trigger_hotplug
        # invalidates the active-source monitor's open cec-ctl handle.
        # Treating that as fatal to the whole service (as a first version
        # did) forces a systemd restart that briefly blinds the power-poll
        # loop's baseline tracking too, right as a real transition can
        # land. It must retry in place instead.
        text = self.DAEMON.read_text()
        self.assertIn("reattaching", text)

    def test_poll_interval_defaults_to_5s(self):
        text = self.DAEMON.read_text()
        self.assertIn('POLL_INTERVAL_S="${BC250_CEC_POLL_INTERVAL_S:-5}"', text)

    def test_readme_agrees_it_is_detection_only(self):
        text = (ROOT / "README.md").read_text()
        section = text[text.index("## Optional BC-250 CEC"):]
        section = section[:section.index("\n## ")]
        self.assertIn("never sends a power command", section)

    def test_the_component_is_wired_into_ci(self):
        for path, needle in (
            ("scripts/ci-build.sh", "build-bc250-cec-package.sh"),
            ("scripts/source-fingerprint.sh", "bc250-cec)"),
            ("scripts/finalize-repository.sh", "bc250-cec-info.env"),
            (".github/workflows/build-release.yml", "BUILD_BC250_CEC"),
            (".github/workflows/build-release.yml", '"bc250-cec:$BUILD_BC250_CEC"'),
        ):
            with self.subTest(path=path):
                self.assertIn(needle, (ROOT / path).read_text())

    def test_the_metapackage_depends_on_it(self):
        pkgbuild = (ROOT / "packages/linux-cachyos-bc250-meta/PKGBUILD").read_text()
        self.assertIn("'bc250-cec'", pkgbuild)


class PaccacheCleanupPackageTests(unittest.TestCase):
    """bc250-paccache-cleanup: an opt-in pacman hook emptying the package cache."""

    PKG = ROOT / "packages/bc250-paccache-cleanup"

    def test_the_hook_empties_the_cache_after_every_transaction(self):
        hook = (self.PKG / "bc250-paccache-cleanup.hook").read_text()
        for line in ("Operation = Install", "Operation = Upgrade", "Operation = Remove",
                     "When = PostTransaction", "Depends = pacman-contrib"):
            with self.subTest(line=line):
                self.assertIn(line, hook)
        exec_line = next(l for l in hook.splitlines() if l.startswith("Exec = "))
        self.assertIn("paccache -rqk0", exec_line)
        self.assertIn("paccache -rquk0", exec_line)

    def test_the_package_installs_the_hook_where_pacman_reads_it(self):
        pkgbuild = (self.PKG / "PKGBUILD").read_text()
        self.assertIn("/usr/share/libalpm/hooks/bc250-paccache-cleanup.hook", pkgbuild)
        self.assertIn("'pacman-contrib'", pkgbuild)

    def test_it_is_opt_in_not_pulled_in_by_the_metapackage(self):
        # The user decides whether the cache is emptied.
        pkgbuild = (ROOT / "packages/linux-cachyos-bc250-meta/PKGBUILD").read_text()
        self.assertNotIn("bc250-paccache-cleanup", pkgbuild)

    def test_the_component_is_wired_into_ci(self):
        for path, needle in (
            ("scripts/ci-build.sh", "build-bc250-paccache-cleanup-package.sh"),
            ("scripts/source-fingerprint.sh", "bc250-paccache-cleanup)"),
            ("scripts/finalize-repository.sh", "bc250-paccache-cleanup-info.env"),
            (".github/workflows/build-release.yml", "BUILD_BC250_PACCACHE_CLEANUP"),
            (".github/workflows/build-release.yml",
             '"bc250-paccache-cleanup:$BUILD_BC250_PACCACHE_CLEANUP"'),
        ):
            with self.subTest(path=path):
                self.assertIn(needle, (ROOT / path).read_text())


class Bc250FixesPackageTests(unittest.TestCase):
    """bc250-fixes: a pacman hook running a script of small corrections."""

    PKG = ROOT / "packages/bc250-fixes"
    BROKEN = "Exec=/usr/bin/steamosctl switch-to-game-mode\n"
    FIXED = "Exec=/usr/bin/steamos-session-select gamescope\n"

    def run_script(self, desktop_text, select_installed=True):
        """Run the script against a copy of the shortcut; return the resulting text."""
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "steamos-gamemode.desktop"
            if desktop_text is not None:
                target.write_text(desktop_text)
            select = Path(tmp) / "steamos-session-select"
            if select_installed:
                select.write_text("#!/bin/sh\n")
                select.chmod(0o755)
            script = (self.PKG / "bc250-fixes.sh").read_text().replace(
                "/usr/share/applications/steamos-gamemode.desktop", str(target)).replace(
                "SELECT=/usr/bin/steamos-session-select", f"SELECT={select}")
            result = subprocess.run(["sh", "-c", script], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return target.read_text() if target.exists() else None

    def test_the_hook_runs_for_cachyos_handheld_and_for_itself(self):
        hook = (self.PKG / "bc250-fixes.hook").read_text()
        for line in ("Operation = Install", "Operation = Upgrade", "Target = cachyos-handheld",
                     "Target = bc250-fixes", "When = PostTransaction",
                     "Exec = /usr/lib/bc250-fixes/bc250-fixes.sh"):
            with self.subTest(line=line):
                self.assertIn(line, hook)

    def test_the_package_is_standalone(self):
        # It is pulled in by the metapackage, but pulls in nothing itself.
        pkgbuild = (self.PKG / "PKGBUILD").read_text()
        self.assertIn("\ndepends=()\n", pkgbuild)

    def test_the_package_installs_the_hook_and_the_script(self):
        pkgbuild = (self.PKG / "PKGBUILD").read_text()
        self.assertIn("/usr/share/libalpm/hooks/bc250-fixes.hook", pkgbuild)
        self.assertIn("/usr/lib/bc250-fixes/bc250-fixes.sh", pkgbuild)

    def test_the_broken_shortcut_is_repointed(self):
        fixed = self.run_script("[Desktop Entry]\nName=Return to Gaming Mode\n" + self.BROKEN)
        self.assertIn(self.FIXED, fixed)
        self.assertNotIn("steamosctl", fixed)
        self.assertIn("Name=Return to Gaming Mode", fixed)

    def test_running_it_twice_changes_nothing_more(self):
        once = self.run_script(self.BROKEN)
        self.assertEqual(self.run_script(once), once)

    def test_a_shortcut_cachyos_fixed_themselves_is_left_alone(self):
        other = "Exec=/usr/bin/something-else --switch\n"
        self.assertEqual(self.run_script(other), other)

    def test_nothing_is_changed_when_the_replacement_command_is_missing(self):
        self.assertEqual(self.run_script(self.BROKEN, select_installed=False), self.BROKEN)

    def test_a_missing_shortcut_is_not_an_error(self):
        self.assertIsNone(self.run_script(None))

    def test_steamos_manager_removal_is_deferred_not_inline(self):
        # A PostTransaction hook still holds the alpm database lock, so the script
        # must hand the removal to systemd-run rather than calling pacman itself.
        calls = self.run_removal_branch(present=True)
        self.assertIn("deferred", calls)
        self.assertIn("steamos-manager", calls)
        self.assertIn("-Rns --noconfirm steamos-manager", calls)   # take its orphaned deps too
        self.assertIn("Restart=on-failure", calls)                  # one shot is not enough
        self.assertNotIn("inline", calls)

    def test_no_removal_is_scheduled_when_the_package_is_absent(self):
        # The branch retires itself once the package is gone, like every other fix.
        self.assertEqual(self.run_removal_branch(present=False).strip(), "")

    def run_removal_branch(self, present):
        """Run the script with fake pacman/systemd-run; return what each was asked."""
        with tempfile.TemporaryDirectory() as tmp:
            record = Path(tmp) / "calls"
            record.touch()
            pacman = Path(tmp) / "pacman"
            runner = Path(tmp) / "systemd-run"
            pacman.write_text('#!/bin/sh\n'
                              'if [ "$1" = "-Qq" ]; then exit %s; fi\n'
                              'echo "inline $*" >> "$REC"\nexit 0\n' % ("0" if present else "1"))
            runner.write_text('#!/bin/sh\necho "deferred $*" >> "$REC"\nexit 0\n')
            for tool in (pacman, runner):
                tool.chmod(0o755)
            env = {**os.environ, "BC250_PACMAN": str(pacman),
                   "BC250_SYSTEMD_RUN": str(runner), "REC": str(record)}
            subprocess.run(["sh", "-c", (self.PKG / "bc250-fixes.sh").read_text()],
                           capture_output=True, text=True, env=env, check=True)
            return record.read_text()

    def test_run_host_is_linked_to_root_only_when_absent(self):
        # "L" creates the symlink if /run/host is missing and leaves an existing
        # (container) mount alone.
        rule = [l for l in (self.PKG / "bc250-fixes.tmpfiles").read_text().splitlines()
                if l and not l.startswith("#")]
        self.assertIn("L /run/host - - - - /", rule)
        pkgbuild = (self.PKG / "PKGBUILD").read_text()
        self.assertIn("/usr/lib/tmpfiles.d/bc250-fixes.conf", pkgbuild)
        self.assertIn("install=bc250-fixes.install", pkgbuild)
        self.assertIn("systemd-tmpfiles --create", (self.PKG / "bc250-fixes.install").read_text())

    def test_mglru_min_ttl_is_zero(self):
        # CachyOS builds min_ttl_ms = 100: kswapd then OOM-kills games with memory free.
        rule = [l for l in (self.PKG / "bc250-fixes.tmpfiles").read_text().splitlines()
                if l and not l.startswith("#")]
        self.assertIn("w /sys/kernel/mm/lru_gen/min_ttl_ms - - - - 0", rule)

    def test_compaction_leaves_locked_pages_alone(self):
        # Kyty locks the guest ranges the GPU reads; compaction must not move them.
        sysctl = (self.PKG / "bc250-fixes.sysctl").read_text()
        self.assertIn("vm.compact_unevictable_allowed = 0", sysctl)
        self.assertIn("/usr/lib/sysctl.d/90-bc250-fixes.conf", (self.PKG / "PKGBUILD").read_text())

    def test_the_build_script_copies_every_source_file(self):
        build = (ROOT / "scripts/build-bc250-fixes-package.sh").read_text()
        for name in ("bc250-fixes.sh", "bc250-fixes.hook", "bc250-fixes.tmpfiles", "bc250-fixes.install", "bc250-fixes.sysctl"):
            with self.subTest(name=name):
                self.assertIn(name, build)

    def test_the_metapackage_depends_on_it(self):
        pkgbuild = (ROOT / "packages/linux-cachyos-bc250-meta/PKGBUILD").read_text()
        self.assertIn("'bc250-fixes'", pkgbuild)

    def test_the_component_is_wired_into_ci(self):
        for path, needle in (
            ("scripts/ci-build.sh", "build-bc250-fixes-package.sh"),
            ("scripts/source-fingerprint.sh", "bc250-fixes)"),
            ("scripts/finalize-repository.sh", "bc250-fixes-info.env"),
            (".github/workflows/build-release.yml", "BUILD_BC250_FIXES"),
            (".github/workflows/build-release.yml", '"bc250-fixes:$BUILD_BC250_FIXES"'),
        ):
            with self.subTest(path=path):
                self.assertIn(needle, (ROOT / path).read_text())


class PackageArchiveTests(unittest.TestCase):
    """Older builds stay on the release for downgrades, outside the database."""

    def run_publish(self, work, index, state):
        out = work / "out"; out.mkdir()
        bindir = work / "bin"; bindir.mkdir()
        (bindir / "gh").write_text('#!/bin/bash\necho "gh $*" >> "$GHLOG"\n')
        (bindir / "gh").chmod(0o755)
        for name in ("mesa-new.pkg.tar.zst", "current-but-pruned.pkg.tar.zst", "bc250-cachyos.db"):
            (out / name).write_text("x")
        (out / "archive-index.txt").write_text(index)
        (work / "state").write_text(state)
        env = dict(os.environ, PATH=f"{bindir}:{os.environ['PATH']}", GHLOG=str(work / "gh.log"),
                   GH_TOKEN="x", OUT_DIR=str(out), PUBLISH_STATE=str(work / "state"))
        subprocess.run(["bash", str(ROOT / "scripts/publish-repo-delta.sh"), "test"],
                       env=env, check=True, capture_output=True, text=True)
        return [l.split()[4] for l in (work / "gh.log").read_text().splitlines() if "delete-asset" in l]

    def test_publish_keeps_archived_builds_and_deletes_pruned_ones(self):
        with tempfile.TemporaryDirectory() as tmp:
            deleted = self.run_publish(
                Path(tmp),
                "# header\n"
                "mesa-old.pkg.tar.zst\tmesa\t1\t2026-10-02T00:00:00Z\tarchived\n"
                "mesa-older.pkg.tar.zst\tmesa\t0\t2026-10-02T00:00:00Z\tpruned\n"
                "current-but-pruned.pkg.tar.zst\tx\t1\t2026-10-02T00:00:00Z\tpruned\n",
                "aaa  mesa-old.pkg.tar.zst\nbbb  stale-gone.pkg.tar.zst\n")
        self.assertIn("stale-gone.pkg.tar.zst", deleted)        # ordinary stale asset
        self.assertIn("mesa-older.pkg.tar.zst", deleted)        # pruned old build
        self.assertNotIn("mesa-old.pkg.tar.zst", deleted)       # archived: kept for downgrades
        self.assertNotIn("current-but-pruned.pkg.tar.zst", deleted)  # never a current file

    @unittest.skipUnless(shutil.which("vercmp"), "needs pacman's vercmp")
    def test_retention_keeps_the_three_newest_builds(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            tool = ["python3", str(ROOT / "scripts/package-archive.py")]
            for n in (9, 10, 11, 12):
                subprocess.run(tool + ["add", str(out), f"k-1.{n}.pkg.tar.zst", "kern", f"7.2.8-1.{n}"], check=True)
            subprocess.run(tool + ["maintain", str(out), "3"], check=True, capture_output=True)
            rows = [l.split("\t") for l in (out / "archive-index.txt").read_text().splitlines()
                    if not l.startswith("#")]
            kept = sorted(r[2] for r in rows if r[4] == "archived")
            pruned = [r[2] for r in rows if r[4] == "pruned"]
        self.assertEqual(kept, ["7.2.8-1.10", "7.2.8-1.11", "7.2.8-1.12"])
        self.assertEqual(pruned, ["7.2.8-1.9"])

    def test_seeding_skips_archived_builds(self):
        text = (ROOT / ".github/workflows/build-release.yml").read_text()
        self.assertIn("./scripts/seed-from-release.sh out/repo", text)
        self.assertNotIn("gh release download repo --dir out/repo", text)


class RetiredPackageTests(unittest.TestCase):
    """A package this repository stops shipping must also leave the published database.

    out/repo is seeded from the previous release on every run and the database
    is rebuilt from whatever *.pkg.tar.zst is there, so deleting a PKGBUILD on
    its own leaves the last build published forever. aic8800d80-dkms was
    published at pkgrel 7, above the AUR package's 6, so left in place it would
    shadow the AUR package -- correct since upstream merged our fix -- for
    everyone with this repository enabled. RETIRED_PACKAGES in
    scripts/retired-packages.sh is what removes it, and it has to run in both
    database builders, before either enumerates the package set.

    Every assertion here is anchored to a live, uncommented line: a
    commented-out call, a commented-out list entry or a dropped `source` line
    with its shellcheck directive left behind all used to pass a looser
    version of these tests.
    """

    RETIRED = ROOT / "scripts/retired-packages.sh"
    BUILDERS = ("scripts/update-repo-db.sh", "scripts/finalize-repository.sh")

    def test_aic8800d80_dkms_is_retired_and_gone_from_the_source_tree(self):
        text = self.RETIRED.read_text()
        array = text[text.index("RETIRED_PACKAGES=("):]
        array = array[:array.index(")")]
        self.assertRegex(array, r"(?m)^\s*aic8800d80-dkms\s*$",
                         "the entry must be a live line inside the array, not a comment")
        self.assertIn("retire_packages() {", text)
        self.assertFalse((ROOT / "packages/aic8800d80-dkms").exists())
        self.assertFalse((ROOT / "scripts/build-aic8800d80-dkms-package.sh").exists())
        for path in ("scripts/ci-build.sh", "scripts/source-fingerprint.sh",
                     ".github/workflows/build-release.yml"):
            with self.subTest(path=path):
                self.assertNotIn("aic8800", (ROOT / path).read_text().lower())
        # finalize and update-repo-db legitimately mention the package in prose
        # (the release notes), so scan them for the env/metadata token instead:
        # one surviving `: "${AIC8800D80_DKMS_FINGERPRINT:?...}"` would fail
        # every publish while a lowercase scan of the other files stays green.
        for path in self.BUILDERS:
            with self.subTest(path=path):
                self.assertNotIn("AIC8800D80_DKMS", (ROOT / path).read_text())
        readme = (ROOT / "README.md").read_text()
        self.assertNotIn("| `aic8800d80-dkms` |", readme)
        # The switch-over to the AUR package is in the release notes; the README
        # no longer has a section for it.
        self.assertIn("aic8800d80-dkms && makepkg -si", (ROOT / "scripts/finalize-repository.sh").read_text())
        # never tell people to remove the driver before its replacement exists
        self.assertNotIn("pacman -Rns aic8800d80-dkms", readme)
        self.assertNotIn("pacman -Rns aic8800d80-dkms", (ROOT / "scripts/finalize-repository.sh").read_text())

    def test_retirement_runs_in_both_database_builders_before_enumeration(self):
        for path in self.BUILDERS:
            text = (ROOT / path).read_text()
            with self.subTest(path=path):
                src = re.search(r'(?m)^source "\$\{ROOT_DIR\}/scripts/retired-packages\.sh"$', text)
                self.assertIsNotNone(src, "a live source line, not just the shellcheck directive")
                call = re.search(r'(?m)^retire_packages "\$OUT_DIR"$', text)
                self.assertIsNotNone(call, "a live, uncommented call")
                self.assertLess(src.start(), call.start())
                self.assertLess(call.start(), text.index("packages=(./*.pkg.tar.zst)"),
                                "retire before the package set is enumerated")

    def test_retirement_removes_the_sidecar_assets_too(self):
        # The delta publisher deletes whatever left out/repo, so the info.env,
        # PKGBUILD and SRCINFO copies have to go with the package or they stay
        # on the release forever -- and the rm has to be the real one.
        text = self.RETIRED.read_text()
        fn = text[text.index("retire_packages() {"):]
        fn = fn[:fn.index("\n}\n")]
        # "delete": a retired package must leave the release, not be archived as
        # an older build (scripts/package-archive.py).
        self.assertRegex(fn, r'(?m)^\s*remove_pkgbase_from_repo "\$out_dir" "\$pkgbase" delete$')
        self.assertRegex(fn, r'(?m)^\s*rm -f -- "\$out_dir/\$sidecar"$')
        for sidecar in ('"$pkgbase-info.env"', '"$pkgbase-PKGBUILD"', '"$pkgbase.SRCINFO"'):
            self.assertIn(sidecar, fn)

    def test_the_retired_list_is_fingerprinted_by_the_metapackage_only(self):
        # It has to be hashed somewhere, or a retirement never triggers a run;
        # it must not be hashed into a kernel/Mesa/Proton fingerprint, or a
        # one-package retirement rebuilds everything. The metapackage is the
        # cheapest package there is.
        text = (ROOT / "scripts/source-fingerprint.sh").read_text()
        self.assertEqual(text.count('hash_files "$ROOT_DIR/scripts/retired-packages.sh"'), 1)
        meta = text[text.index("    linux-cachyos-bc250-meta)\n"):]
        meta = meta[:meta.index(";;")]
        self.assertIn("scripts/retired-packages.sh", meta)
        # and repo-package-helpers.sh, which every component hashes, is untouched
        helpers = (ROOT / "scripts/repo-package-helpers.sh").read_text()
        self.assertNotIn("RETIRED_PACKAGES", helpers)
        self.assertNotIn("retire_packages", helpers)


class LocalPatchGateTests(unittest.TestCase):
    """local-patches/ must reach a local build and nothing else.

    The hook exists so a private build can carry a patch that has no business
    in a published package. That is only true while the gate holds, so the gate
    is tested rather than trusted: the same block of shell that ships inside
    each PKGBUILD is executed here, with and without the variable set.
    """

    MARKER = "# Local private builds only"

    def hook(self, text):
        """The shipped hook, lifted verbatim out of a PKGBUILD."""
        start = text.index(self.MARKER)
        end = text.index("\n    fi\n", start) + len("\n    fi\n")
        block = text[start:end]
        self.assertIn("BC250_LOCAL_PATCHES", block)
        return block

    def sources(self):
        generated = tempfile.TemporaryDirectory(prefix="fsr4 local patches ")
        self.addCleanup(generated.cleanup)
        subprocess.run(
            ["bash", str(ROOT / "scripts/prepare-proton-cachyos-native-pkgbuild.sh")],
            env=dict(
                offline_env_for(Path(generated.name) / "stub"),
                PROTON_CACHYOS_NATIVE_BUILD_DIR=str(Path(generated.name) / "native"),
            ),
            check=True,
            capture_output=True,
            text=True,
        )
        # Only the native package: the Steam Linux Runtime builds are not built
        # locally, so they carry no hook to test.
        return {
            "proton-cachyos-native": (Path(generated.name) / "native/PKGBUILD").read_text(),
        }

    def run_hook(self, block, tree, patches, **environment):
        # `return 1` is what the hook uses to abort a pkgfunc, so it has to run
        # inside one here as well.
        return subprocess.run(
            ["bash", "-c", "_hook() {\n" + block + "\n}\n_hook"],
            cwd=tree,
            env=dict(os.environ, BC250_LOCAL_PATCHES_DIR=str(patches), **environment),
            capture_output=True,
            text=True,
        )

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="fsr4 local patches run ")
        self.addCleanup(self.temporary.cleanup)
        self.work = Path(self.temporary.name)

    def patch_set(self, name, body):
        directory = self.work / "patches" / name
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "0001-test.patch").write_text(body)
        return self.work / "patches"

    def tree(self, name):
        tree = self.work / "tree" / name
        tree.mkdir(parents=True, exist_ok=True)
        (tree / "target.txt").write_text("original\n")
        return tree

    GOOD = """--- a/target.txt
+++ b/target.txt
@@ -1 +1 @@
-original
+patched
"""
    BAD = """--- a/target.txt
+++ b/target.txt
@@ -1 +1 @@
-something that is not there
+patched
"""

    def test_local_patches_run_only_once_the_submodules_are_there(self):
        """Ordering is the whole bug: wine is a submodule.

        Run before `git submodule update`, a patch against an existing file in
        wine, dxvk or vkd3d-proton finds nothing to patch and is skipped, while
        its new-file hunks apply anyway -- a half-patched tree that still builds.
        Reported from a local build, where every wine/ hunk was ignored.
        """
        text = self.sources()["proton-cachyos-native"]
        self.assertLess(
            text.index("git submodule update --init"),
            text.index(self.MARKER),
            "local patches must be applied after the submodules are checked out",
        )
        # ...and still inside prepare(), not stranded in build().
        self.assertLess(text.index(self.MARKER), text.index("\nbuild() {"))

    def test_an_unset_variable_leaves_the_tree_alone(self):
        for name, text in self.sources().items():
            with self.subTest(package=name):
                tree = self.tree(name)
                patches = self.patch_set(name, self.GOOD)
                result = self.run_hook(self.hook(text), tree, patches)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual((tree / "target.txt").read_text(), "original\n")

    def test_a_local_build_applies_them_in_order(self):
        for name, text in self.sources().items():
            with self.subTest(package=name):
                tree = self.tree(name)
                patches = self.patch_set(name, self.GOOD)
                result = self.run_hook(
                    self.hook(text), tree, patches, BC250_LOCAL_PATCHES="1"
                )
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual((tree / "target.txt").read_text(), "patched\n")

    def test_a_patch_that_does_not_apply_stops_the_build(self):
        for name, text in self.sources().items():
            with self.subTest(package=name):
                tree = self.tree(name)
                patches = self.patch_set(name, self.BAD)
                result = self.run_hook(
                    self.hook(text), tree, patches, BC250_LOCAL_PATCHES="1"
                )
                self.assertNotEqual(result.returncode, 0, result.stdout)

    def test_nothing_in_ci_turns_the_gate_on(self):
        # The gate is only worth anything while CI never sets it. Everything
        # that runs a build in this repository is searched, rather than the one
        # workflow that happens to build Proton today.
        setters = []
        for path in list((ROOT / ".github").rglob("*.y*ml")) + sorted(
            (ROOT / "scripts").glob("*.sh")
        ):
            if path.name in ("build-proton-tarball.sh", "local-build-inside.sh"):
                continue
            # An assignment, not a mention: the preparation script quotes the
            # variable into the PKGBUILD it generates, which is the hook itself
            # rather than something turning the hook on. `:-` is a default, so
            # ${BC250_LOCAL_PATCHES:-0} does not count either.
            if re.search(r"BC250_LOCAL_PATCHES(?:_DIR)?\s*(?:=|:(?!-))", path.read_text()):
                setters.append(str(path.relative_to(ROOT)))
        self.assertEqual(setters, [])


class ParkedComponentTests(unittest.TestCase):
    """linux-cachyos-rc can be parked in CI with one switch. It was parked from
    2026-10-24 while CachyOS's rc tree was the 7.3-rc6 tag (older than stable,
    drifting pins) and is unparked since the rebase onto 7.4-rc1 (2026-11-06).

    The park is ONE assignment in the decision step, and it has to survive both
    paths that can turn a component on: the fingerprint comparison and the
    `force` input. The already-published kernel-rc packages are kept by the usual
    seeding (a component that does not build publishes nothing), so the park must
    not grow any removal logic -- and must not put kernel-rc in RETIRED_PACKAGES,
    which is the thing that deletes packages from the database.

    Every assertion is anchored to a live, correctly indented line, and the flag
    and the guard are then executed with the file's own text.
    """

    WF = (ROOT / ".github/workflows/build-release.yml").read_text()
    STEP_INDENT = "          "          # shell lines inside a `run: |` block

    def live(self, pattern):
        return re.findall(rf"(?m)^{re.escape(self.STEP_INDENT)}({pattern})$", self.WF)

    def test_the_flag_is_one_live_assignment_and_can_be_flipped(self):
        self.assertEqual(len(self.live(r'parked_kernel_rc=(?:true|false)')), 1,
                         "the park must be exactly one live line in the decision step")
        guard = self.live(
            r'if \[\[ "\$parked_kernel_rc" == true \]\]; then\n'
            r'            build_kernel_rc=false\n'
            r'          fi'
        )
        self.assertEqual(len(guard), 1, "the guard must be the live three-line block")

    def test_the_park_beats_both_the_fingerprint_and_force(self):
        guard_at = self.WF.index(self.live(
            r'if \[\[ "\$parked_kernel_rc" == true \]\]; then\n'
            r'            build_kernel_rc=false\n'
            r'          fi')[0])
        fingerprint = self.WF.index(
            '[[ "$(previous_value kernel-rc-info.env KERNEL_FINGERPRINT '
            'KERNEL_RC_FINGERPRINT)" == "$KERNEL_RC_FINGERPRINT" ]] || build_kernel_rc=true'
        )
        force_at = self.WF.index(
            "if [[ '${{ github.event_name }}' == workflow_dispatch && "
            "'${{ inputs.force }}' == true ]]; then"
        )
        force_true_at = self.WF.index(f"{self.STEP_INDENT}  build_kernel_rc=true")
        self.assertLess(fingerprint, guard_at, "the park must come after the comparison")
        self.assertLess(force_at, guard_at, "the park must come after the force block")
        self.assertLess(force_true_at, guard_at, "...and after what force sets")
        # The input itself says so, for the human who clicks it.
        self.assertIn("linux-cachyos-rc can be parked",
                      self.WF[self.WF.index("description: Rebuild all kernels"):])

    def _decide(self, flag_line, on_before):
        """Run the file's own flag line and guard, with the component turned on
        beforehand (as the fingerprint comparison or `force` would do)."""
        guard = self.live(
            r'if \[\[ "\$parked_kernel_rc" == true \]\]; then\n'
            r'            build_kernel_rc=false\n'
            r'          fi'
        )[0]
        script = (
            "set -euo pipefail\n"
            f"{self.STEP_INDENT}{flag_line}\n"
            f"{self.STEP_INDENT}{on_before}\n"
            f"{self.STEP_INDENT}{guard}\n"
            f'{self.STEP_INDENT}printf %s "$build_kernel_rc"\n'
        )
        return subprocess.run(["bash", "-c", script], capture_output=True,
                              text=True).stdout.strip()

    def test_parked_stays_off_even_when_both_paths_say_build_it(self):
        self.assertEqual(self._decide("parked_kernel_rc=true", "build_kernel_rc=true"), "false")

    def test_the_rc_kernel_is_unparked_since_the_74_rebase(self):
        self.assertEqual(self.live(r"parked_kernel_rc=(?:true|false)"), ["parked_kernel_rc=false"])

    def test_flipping_the_one_line_brings_it_back(self):
        flag = "parked_kernel_rc=false"
        self.assertEqual(self._decide(flag, "build_kernel_rc=true"), "true")

    def test_a_parked_component_is_skipped_not_removed(self):
        # ci-build.sh and the workflow both gate on the per-component flag, and
        # the loop simply moves on; the package stays from the previous seeding.
        self.assertIn('"kernel-rc:$BUILD_KERNEL_RC"', self.WF)
        self.assertIn('[[ "$wanted" == true ]] || continue', self.WF)
        self.assertIn('BUILD_KERNEL_RC="${BUILD_KERNEL_RC:-false}"',
                      (ROOT / "scripts/ci-build.sh").read_text())
        retired = (ROOT / "scripts/retired-packages.sh").read_text()
        array = retired[retired.index("RETIRED_PACKAGES=("):]
        array = array[:array.index(")")]
        self.assertNotIn("kernel", array, "parking is not retiring: no removal logic")
