#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/out/repo"
REPO_NAME="bc250-cachyos"

# shellcheck source=scripts/repo-package-helpers.sh
source "${ROOT_DIR}/scripts/repo-package-helpers.sh"
# shellcheck source=scripts/retired-packages.sh
source "${ROOT_DIR}/scripts/retired-packages.sh"

: "${KERNEL_STABLE_FINGERPRINT:?KERNEL_STABLE_FINGERPRINT is required}"
: "${KERNEL_RC_FINGERPRINT:?KERNEL_RC_FINGERPRINT is required}"
: "${KERNEL_BORE_FINGERPRINT:?KERNEL_BORE_FINGERPRINT is required}"
: "${MESA_FINGERPRINT:?MESA_FINGERPRINT is required}"
: "${LIB32_MESA_FINGERPRINT:?LIB32_MESA_FINGERPRINT is required}"
: "${MESA_GIT_FINGERPRINT:?MESA_GIT_FINGERPRINT is required}"
: "${BC250_DUAL_AUDIO_FINGERPRINT:?BC250_DUAL_AUDIO_FINGERPRINT is required}"
: "${BC250_CEC_FINGERPRINT:?BC250_CEC_FINGERPRINT is required}"
: "${BC250_PACCACHE_CLEANUP_FINGERPRINT:?BC250_PACCACHE_CLEANUP_FINGERPRINT is required}"
: "${BC250_FIXES_FINGERPRINT:?BC250_FIXES_FINGERPRINT is required}"
: "${BC250_CH7218_FW_FINGERPRINT:?BC250_CH7218_FW_FINGERPRINT is required}"
: "${BC250_ATMOS_FINGERPRINT:?BC250_ATMOS_FINGERPRINT is required}"
: "${BC250_VCN_FW_FINGERPRINT:?BC250_VCN_FW_FINGERPRINT is required}"
: "${LINUX_CACHYOS_BC250_META_FINGERPRINT:?LINUX_CACHYOS_BC250_META_FINGERPRINT is required}"
: "${PROTONGE_LATEST_BC250_FINGERPRINT:?PROTONGE_LATEST_BC250_FINGERPRINT is required}"
: "${PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT:?PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT is required}"

BUILD_KERNEL_STABLE="${BUILD_KERNEL_STABLE:-false}"
BUILD_KERNEL_RC="${BUILD_KERNEL_RC:-false}"
BUILD_KERNEL_BORE="${BUILD_KERNEL_BORE:-false}"
BUILD_MESA="${BUILD_MESA:-false}"
BUILD_LIB32_MESA="${BUILD_LIB32_MESA:-false}"
BUILD_MESA_GIT="${BUILD_MESA_GIT:-false}"
BUILD_BC250_DUAL_AUDIO="${BUILD_BC250_DUAL_AUDIO:-false}"
BUILD_BC250_CEC="${BUILD_BC250_CEC:-false}"
BUILD_BC250_PACCACHE_CLEANUP="${BUILD_BC250_PACCACHE_CLEANUP:-false}"
BUILD_BC250_FIXES="${BUILD_BC250_FIXES:-false}"
BUILD_BC250_CH7218_FW="${BUILD_BC250_CH7218_FW:-false}"
BUILD_BC250_ATMOS="${BUILD_BC250_ATMOS:-false}"
BUILD_BC250_VCN_FW="${BUILD_BC250_VCN_FW:-false}"
BUILD_LINUX_CACHYOS_BC250_META="${BUILD_LINUX_CACHYOS_BC250_META:-false}"
BUILD_PROTONGE_LATEST_BC250="${BUILD_PROTONGE_LATEST_BC250:-false}"
BUILD_PROTON_CACHYOS_NATIVE_BC250="${BUILD_PROTON_CACHYOS_NATIVE_BC250:-false}"

required_metadata=(
    kernel-stable-info.env
    kernel-rc-info.env
    kernel-bore-info.env
    mesa-info.env
    lib32-mesa-info.env
    mesa-git-info.env
    bc250-dual-audio-info.env
    bc250-cec-info.env
    bc250-paccache-cleanup-info.env
    bc250-fixes-info.env
    bc250-ch7218-fw-info.env
    bc250-atmos-info.env
    bc250-vcn-fw-info.env
    linux-cachyos-bc250-meta-info.env
    protonge-latest-bc250-info.env
    proton-cachyos-native-bc250-info.env
)

# Not in the list above on purpose. A component that has never published has no
# previous info file to seed, so requiring one would turn its first failed build
# into a failure to publish anything at all -- exactly what the per-component
# design exists to avoid. Its release-notes section is written only when it is
# actually there; a run in this state publishes everything else.
optional_metadata=(
    proton-cachyos-slr-bc250-info.env
    bc250-pytorch-info.env
    q36-git-info.env
    gamescope-info.env
)
for file in "${required_metadata[@]}"; do
    [[ -f "$OUT_DIR/$file" ]] || {
        printf 'ERROR: missing component metadata: %s\n' "$OUT_DIR/$file" >&2
        exit 1
    }
done

value() {
    local file="$1" key="$2"
    sed -n "s/^${key}=//p" "$file" | head -n1
}

stable_info="$OUT_DIR/kernel-stable-info.env"
rc_info="$OUT_DIR/kernel-rc-info.env"
bore_info="$OUT_DIR/kernel-bore-info.env"
mesa_info="$OUT_DIR/mesa-info.env"
lib32_info="$OUT_DIR/lib32-mesa-info.env"
mesa_git_info="$OUT_DIR/mesa-git-info.env"

stable_pkgbase="$(value "$stable_info" KERNEL_PKGBASE)"
stable_pkgver="$(value "$stable_info" KERNEL_PKGVER)"
stable_pkgrel="$(value "$stable_info" KERNEL_PKGREL)"
stable_source="$(value "$stable_info" CACHYOS_SOURCE_VARIANT)"
stable_patch_set="$(value "$stable_info" PATCH_SET)"

rc_pkgbase="$(value "$rc_info" KERNEL_PKGBASE)"
rc_pkgver="$(value "$rc_info" KERNEL_PKGVER)"
rc_pkgrel="$(value "$rc_info" KERNEL_PKGREL)"
rc_source="$(value "$rc_info" CACHYOS_SOURCE_VARIANT)"
rc_patch_set="$(value "$rc_info" PATCH_SET)"

bore_pkgbase="$(value "$bore_info" KERNEL_PKGBASE)"
bore_pkgver="$(value "$bore_info" KERNEL_PKGVER)"
bore_pkgrel="$(value "$bore_info" KERNEL_PKGREL)"
bore_source="$(value "$bore_info" CACHYOS_SOURCE_VARIANT)"
bore_patch_set="$(value "$bore_info" PATCH_SET)"

processor_opt="$(value "$stable_info" PROCESSOR_OPT)"
cpu_tune="$(value "$stable_info" CPU_TUNE)"
nct_commit="$(value "$stable_info" NCT6687D_COMMIT)"
bc250_vrm_commit="$(value "$stable_info" BC250_VRM_COMMIT)"
bc250_memory_commit="$(value "$stable_info" BC250_MEMORY_COMMIT)"
bc250_vrm_tag="$(value "$stable_info" BC250_VRM_TAG)"
bc250_memory_tag="$(value "$stable_info" BC250_MEMORY_TAG)"

mesa_pkgver="$(value "$mesa_info" MESA_PKGVER)"
mesa_pkgrel="$(value "$mesa_info" MESA_PKGREL)"
mesa_epoch="$(value "$mesa_info" MESA_EPOCH)"
mesa_cachyos_commit="$(value "$mesa_info" CACHYOS_MESA_COMMIT)"

lib32_pkgver="$(value "$lib32_info" LIB32_MESA_PKGVER)"
lib32_pkgrel="$(value "$lib32_info" LIB32_MESA_PKGREL)"
lib32_epoch="$(value "$lib32_info" LIB32_MESA_EPOCH)"
lib32_cachyos_commit="$(value "$lib32_info" CACHYOS_MESA_COMMIT)"

mesa_git_commit="$(value "$mesa_git_info" MESA_GIT_COMMIT)"
mesa_git_cachyos_commit="$(value "$mesa_git_info" CACHYOS_MESA_COMMIT)"
mesa_git_pkgver="$(value "$mesa_git_info" MESA_GIT_PKGVER)"
mesa_git_pkgrel="$(value "$mesa_git_info" MESA_GIT_PKGREL)"
mesa_git_lib32="$(value "$mesa_git_info" MESA_GIT_LIB32)"


bc250_dual_audio_info="$OUT_DIR/bc250-dual-audio-info.env"
bc250_dual_audio_pkgver="$(value "$bc250_dual_audio_info" BC250_DUAL_AUDIO_PKGVER)"
bc250_dual_audio_pkgrel="$(value "$bc250_dual_audio_info" BC250_DUAL_AUDIO_PKGREL)"

bc250_cec_info="$OUT_DIR/bc250-cec-info.env"
bc250_paccache_cleanup_info="$OUT_DIR/bc250-paccache-cleanup-info.env"
bc250_fixes_info="$OUT_DIR/bc250-fixes-info.env"
bc250_ch7218_fw_info="$OUT_DIR/bc250-ch7218-fw-info.env"
bc250_atmos_info="$OUT_DIR/bc250-atmos-info.env"
bc250_vcn_fw_info="$OUT_DIR/bc250-vcn-fw-info.env"
bc250_cec_pkgver="$(value "$bc250_cec_info" BC250_CEC_PKGVER)"
bc250_paccache_cleanup_pkgver="$(value "$bc250_paccache_cleanup_info" BC250_PACCACHE_CLEANUP_PKGVER)"
bc250_fixes_pkgver="$(value "$bc250_fixes_info" BC250_FIXES_PKGVER)"
bc250_ch7218_fw_pkgver="$(value "$bc250_ch7218_fw_info" BC250_CH7218_FW_PKGVER)"
bc250_atmos_pkgver="$(value "$bc250_atmos_info" BC250_ATMOS_PKGVER)"
bc250_vcn_fw_pkgver="$(value "$bc250_vcn_fw_info" BC250_VCN_FW_PKGVER)"
bc250_cec_pkgrel="$(value "$bc250_cec_info" BC250_CEC_PKGREL)"
bc250_paccache_cleanup_pkgrel="$(value "$bc250_paccache_cleanup_info" BC250_PACCACHE_CLEANUP_PKGREL)"
bc250_fixes_pkgrel="$(value "$bc250_fixes_info" BC250_FIXES_PKGREL)"
bc250_ch7218_fw_pkgrel="$(value "$bc250_ch7218_fw_info" BC250_CH7218_FW_PKGREL)"
bc250_atmos_pkgrel="$(value "$bc250_atmos_info" BC250_ATMOS_PKGREL)"
bc250_vcn_fw_pkgrel="$(value "$bc250_vcn_fw_info" BC250_VCN_FW_PKGREL)"

linux_cachyos_bc250_meta_info="$OUT_DIR/linux-cachyos-bc250-meta-info.env"
linux_cachyos_bc250_meta_pkgver="$(value "$linux_cachyos_bc250_meta_info" LINUX_CACHYOS_BC250_META_PKGVER)"
linux_cachyos_bc250_meta_pkgrel="$(value "$linux_cachyos_bc250_meta_info" LINUX_CACHYOS_BC250_META_PKGREL)"

protonge_info="$OUT_DIR/protonge-latest-bc250-info.env"
protonge_pkgver="$(value "$protonge_info" PROTONGE_LATEST_BC250_PKGVER)"
protonge_pkgrel="$(value "$protonge_info" PROTONGE_LATEST_BC250_PKGREL)"
protonge_ge_tag="$(value "$protonge_info" PROTONGE_LATEST_BC250_GE_TAG)"
protonge_optiscaler="$(value "$protonge_info" PROTONGE_LATEST_BC250_OPTISCALER)"
protonge_fakenvapi="$(value "$protonge_info" PROTONGE_LATEST_BC250_FAKENVAPI)"

proton_native_info="$OUT_DIR/proton-cachyos-native-bc250-info.env"
proton_native_pkgver="$(value "$proton_native_info" PROTON_CACHYOS_NATIVE_BC250_PKGVER)"
proton_native_pkgrel="$(value "$proton_native_info" PROTON_CACHYOS_NATIVE_BC250_PKGREL)"
proton_native_optiscaler="$(value "$proton_native_info" PROTON_CACHYOS_NATIVE_BC250_OPTISCALER)"
proton_native_fakenvapi="$(value "$proton_native_info" PROTON_CACHYOS_NATIVE_BC250_FAKENVAPI)"

proton_slr_info="$OUT_DIR/proton-cachyos-slr-bc250-info.env"
proton_slr_present=false
if [[ -f "$proton_slr_info" ]]; then
    proton_slr_present=true
    proton_slr_pkgver="$(value "$proton_slr_info" PROTON_CACHYOS_SLR_BC250_PKGVER)"
    proton_slr_pkgrel="$(value "$proton_slr_info" PROTON_CACHYOS_SLR_BC250_PKGREL)"
    proton_slr_srctag="$(value "$proton_slr_info" PROTON_CACHYOS_SLR_BC250_SRCTAG)"
    proton_slr_optiscaler="$(value "$proton_slr_info" PROTON_CACHYOS_SLR_BC250_OPTISCALER)"
    proton_slr_fakenvapi="$(value "$proton_slr_info" PROTON_CACHYOS_SLR_BC250_FAKENVAPI)"
else
    printf '::warning title=proton-cachyos-slr-bc250 missing::not in this repository yet; its release-notes section is omitted\n'
fi

# Opt-in and optional: there is no package until rocm/update-pkgbuild.sh has
# pointed the PKGBUILD at a wheel build. Its info file then has no version.
pytorch_info="$OUT_DIR/bc250-pytorch-info.env"
pytorch_present=false
if [[ -f "$pytorch_info" && -n "$(value "$pytorch_info" BC250_PYTORCH_PKGVER)" ]]; then
    pytorch_present=true
    pytorch_pkgver="$(value "$pytorch_info" BC250_PYTORCH_PKGVER)"
    pytorch_pkgrel="$(value "$pytorch_info" BC250_PYTORCH_PKGREL)"
fi

# Opt-in and optional for the same reason as the two above: it follows the
# upstream main branch, so its first build (or any later one) can fail without
# that being a reason to hold back everything else.
q36_info="$OUT_DIR/q36-git-info.env"
q36_present=false
if [[ -f "$q36_info" && -n "$(value "$q36_info" Q36_PKGVER)" ]]; then
    q36_present=true
    q36_pkgver="$(value "$q36_info" Q36_PKGVER)"
    q36_pkgrel="$(value "$q36_info" Q36_PKGREL)"
    q36_commit="$(value "$q36_info" Q36_COMMIT)"
fi

# Temporary (packages/gamescope/UPSTREAM): CachyOS's own gamescope and
# lib32-gamescope PKGBUILDs at a version CachyOS's repositories do not carry
# yet. Optional: a failed build keeps CachyOS's own packages in use.
gamescope_info="$OUT_DIR/gamescope-info.env"
gamescope_present=false
if [[ -f "$gamescope_info" && -n "$(value "$gamescope_info" GAMESCOPE_VERSION)" ]]; then
    gamescope_present=true
    gamescope_version="$(value "$gamescope_info" GAMESCOPE_VERSION)"
    lib32_gamescope_version="$(value "$gamescope_info" LIB32_GAMESCOPE_VERSION)"
fi

for field in \
    stable_pkgbase stable_pkgver stable_pkgrel \
    rc_pkgbase rc_pkgver rc_pkgrel \
    bore_pkgbase bore_pkgver bore_pkgrel \
    mesa_pkgver mesa_pkgrel lib32_pkgver lib32_pkgrel \
    mesa_git_commit mesa_git_pkgver mesa_git_pkgrel mesa_git_lib32 \
    bc250_dual_audio_pkgver bc250_dual_audio_pkgrel \
    bc250_cec_pkgver bc250_cec_pkgrel \
    bc250_paccache_cleanup_pkgver bc250_paccache_cleanup_pkgrel \
    bc250_fixes_pkgver bc250_fixes_pkgrel \
    bc250_ch7218_fw_pkgver bc250_ch7218_fw_pkgrel \
    bc250_atmos_pkgver bc250_atmos_pkgrel \
    bc250_vcn_fw_pkgver bc250_vcn_fw_pkgrel \
    linux_cachyos_bc250_meta_pkgver linux_cachyos_bc250_meta_pkgrel \
    protonge_pkgver protonge_pkgrel protonge_ge_tag protonge_optiscaler \
    proton_native_pkgver proton_native_pkgrel proton_native_optiscaler; do
    [[ -n "${!field}" ]] || {
        printf 'ERROR: missing metadata field %s\n' "$field" >&2
        exit 1
    }
done

[[ "$stable_pkgbase" == linux-cachyos-bc250 ]] || { printf 'ERROR: unexpected stable pkgbase: %s\n' "$stable_pkgbase" >&2; exit 1; }
[[ "$rc_pkgbase" == linux-cachyos-rc-bc250 ]] || { printf 'ERROR: unexpected RC pkgbase: %s\n' "$rc_pkgbase" >&2; exit 1; }
[[ "$bore_pkgbase" == linux-cachyos-bore-bc250 ]] || { printf 'ERROR: unexpected BORE pkgbase: %s\n' "$bore_pkgbase" >&2; exit 1; }
[[ "$stable_patch_set" == linux-cachyos && "$bore_patch_set" == linux-cachyos ]] || {
    printf 'ERROR: stable and BORE kernels must use the linux-cachyos patch set\n' >&2
    exit 1
}
[[ "$rc_patch_set" == linux-cachyos-rc ]] || {
    printf 'ERROR: RC kernel must use the linux-cachyos-rc patch set\n' >&2
    exit 1
}

cd -- "$OUT_DIR"
shopt -s nullglob
# Never count, describe or publish a package this repository has retired.
retire_packages "$OUT_DIR"
packages=(./*.pkg.tar.zst)
(( ${#packages[@]} > 0 )) || {
    printf 'ERROR: no packages staged in %s\n' "$OUT_DIR" >&2
    exit 1
}

pkgbase_count() {
    local wanted="$1" package found=0 pkgbase
    for package in "${packages[@]}"; do
        pkgbase="$(bsdtar -xOf "$package" .PKGINFO 2>/dev/null | awk -F ' = ' '$1 == "pkgbase" { print $2; exit }')"
        [[ "$pkgbase" == "$wanted" ]] && ((found += 1))
    done
    printf '%d\n' "$found"
}

stable_count="$(pkgbase_count "$stable_pkgbase")"
rc_count="$(pkgbase_count "$rc_pkgbase")"
bore_count="$(pkgbase_count "$bore_pkgbase")"
mesa_count="$(pkgbase_count mesa)"
lib32_count="$(pkgbase_count lib32-mesa)"
mesa_git_count="$(pkgbase_count mesa-git)"
bc250_dual_audio_count="$(pkgbase_count bc250-dual-audio)"
bc250_cec_count="$(pkgbase_count bc250-cec)"
bc250_paccache_cleanup_count="$(pkgbase_count bc250-paccache-cleanup)"
bc250_fixes_count="$(pkgbase_count bc250-fixes)"
bc250_ch7218_fw_count="$(pkgbase_count bc250-ch7218-fw)"
bc250_atmos_count="$(pkgbase_count bc250-atmos)"
bc250_vcn_fw_count="$(pkgbase_count bc250-vcn-fw)"
linux_cachyos_bc250_meta_count="$(pkgbase_count linux-cachyos-bc250-meta)"
protonge_count="$(pkgbase_count protonge-latest-bc250)"
proton_native_count="$(pkgbase_count proton-cachyos-native-bc250)"
proton_slr_count="$(pkgbase_count proton-cachyos-slr-bc250)"
[[ "$proton_slr_present" == true ]] || proton_slr_count=1
pytorch_count="$(pkgbase_count bc250-pytorch)"
q36_count="$(pkgbase_count q36-git)"
gamescope_count="$(pkgbase_count gamescope)"
lib32_gamescope_count="$(pkgbase_count lib32-gamescope)"

(( stable_count >= 2 )) || { printf 'ERROR: expected stable kernel + headers; found %d package(s)\n' "$stable_count" >&2; exit 1; }
(( rc_count >= 2 )) || { printf 'ERROR: expected RC kernel + headers; found %d package(s)\n' "$rc_count" >&2; exit 1; }
(( bore_count >= 2 )) || { printf 'ERROR: expected BORE kernel + headers; found %d package(s)\n' "$bore_count" >&2; exit 1; }
(( mesa_count >= 1 )) || { printf 'ERROR: stable Mesa packages are missing\n' >&2; exit 1; }
(( lib32_count >= 1 )) || { printf 'ERROR: lib32-mesa packages are missing\n' >&2; exit 1; }
(( mesa_git_count == 2 )) || { printf 'ERROR: expected mesa-git + lib32-mesa-git; found %d package(s)\n' "$mesa_git_count" >&2; exit 1; }
(( bc250_dual_audio_count == 1 )) || { printf 'ERROR: expected exactly one bc250-dual-audio package; found %d\n' "$bc250_dual_audio_count" >&2; exit 1; }
(( bc250_cec_count == 1 )) || { printf 'ERROR: expected exactly one bc250-cec package; found %d\n' "$bc250_cec_count" >&2; exit 1; }
(( bc250_paccache_cleanup_count == 1 )) || { printf 'ERROR: expected exactly one bc250-paccache-cleanup package; found %d\n' "$bc250_paccache_cleanup_count" >&2; exit 1; }
(( bc250_fixes_count == 1 )) || { printf 'ERROR: expected exactly one bc250-fixes package; found %d\n' "$bc250_fixes_count" >&2; exit 1; }
(( bc250_ch7218_fw_count == 1 )) || { printf 'ERROR: expected exactly one bc250-ch7218-fw package; found %d\n' "$bc250_ch7218_fw_count" >&2; exit 1; }
(( bc250_atmos_count == 1 )) || { printf 'ERROR: expected exactly one bc250-atmos package; found %d\n' "$bc250_atmos_count" >&2; exit 1; }
(( bc250_vcn_fw_count == 1 )) || { printf 'ERROR: expected exactly one bc250-vcn-fw package; found %d\n' "$bc250_vcn_fw_count" >&2; exit 1; }
(( linux_cachyos_bc250_meta_count == 1 )) || { printf 'ERROR: expected exactly one linux-cachyos-bc250-meta package; found %d\n' "$linux_cachyos_bc250_meta_count" >&2; exit 1; }
(( protonge_count == 1 )) || { printf 'ERROR: expected exactly one protonge-latest-bc250 package; found %d\n' "$protonge_count" >&2; exit 1; }
(( proton_native_count == 1 )) || { printf 'ERROR: expected exactly one proton-cachyos-native-bc250 package; found %d\n' "$proton_native_count" >&2; exit 1; }
(( proton_slr_count == 1 )) || { printf 'ERROR: expected exactly one proton-cachyos-slr-bc250 package; found %d\n' "$proton_slr_count" >&2; exit 1; }
if [[ "$pytorch_present" == true ]]; then
    (( pytorch_count == 1 )) || { printf 'ERROR: expected exactly one bc250-pytorch package; found %d\n' "$pytorch_count" >&2; exit 1; }
fi
if [[ "$q36_present" == true ]]; then
    (( q36_count == 1 )) || { printf 'ERROR: expected exactly one q36-git package; found %d\n' "$q36_count" >&2; exit 1; }
fi
if [[ "$gamescope_present" == true ]]; then
    (( gamescope_count == 1 )) || { printf 'ERROR: expected exactly one gamescope package; found %d\n' "$gamescope_count" >&2; exit 1; }
    (( lib32_gamescope_count == 1 )) || { printf 'ERROR: expected exactly one lib32-gamescope package; found %d\n' "$lib32_gamescope_count" >&2; exit 1; }
fi

# The database is rebuilt after every component so the runner can publish each
# one as it lands; do it once more here so the final release is built from the
# complete set rather than from whatever the last component happened to stage.
"${ROOT_DIR}/scripts/update-repo-db.sh"

# Record each component's fingerprint as reported by its own -info.env rather
# than from the environment.
#
# OUT_DIR is seeded with the previously published release, so every component
# starts out holding its last successfully built metadata. A component that
# builds this run overwrites that file with the fingerprint it was given; a
# component that is skipped, or whose build FAILED, leaves the seeded file in
# place. Reading the fingerprint back from the file therefore records the old
# value for a failed component, so the next run still sees a mismatch and
# retries it. Taking it from the environment instead would stamp the new
# fingerprint on a component that was never successfully built and the failure
# would be cached forever.
fingerprint_from() {
    local file="$1" key="$2" fallback="$3" found
    found="$(value "$file" "$key")"
    if [[ -n "$found" && "$found" != unknown ]]; then
        printf '%s' "$found"
    else
        printf '%s' "$fallback"
    fi
}

KERNEL_STABLE_FINGERPRINT="$(fingerprint_from "$stable_info" KERNEL_FINGERPRINT "$KERNEL_STABLE_FINGERPRINT")"
KERNEL_RC_FINGERPRINT="$(fingerprint_from "$rc_info" KERNEL_FINGERPRINT "$KERNEL_RC_FINGERPRINT")"
KERNEL_BORE_FINGERPRINT="$(fingerprint_from "$bore_info" KERNEL_FINGERPRINT "$KERNEL_BORE_FINGERPRINT")"
MESA_FINGERPRINT="$(fingerprint_from "$mesa_info" MESA_FINGERPRINT "$MESA_FINGERPRINT")"
LIB32_MESA_FINGERPRINT="$(fingerprint_from "$lib32_info" LIB32_MESA_FINGERPRINT "$LIB32_MESA_FINGERPRINT")"
MESA_GIT_FINGERPRINT="$(fingerprint_from "$mesa_git_info" MESA_GIT_FINGERPRINT "$MESA_GIT_FINGERPRINT")"
BC250_DUAL_AUDIO_FINGERPRINT="$(fingerprint_from "$bc250_dual_audio_info" BC250_DUAL_AUDIO_FINGERPRINT "$BC250_DUAL_AUDIO_FINGERPRINT")"
BC250_CEC_FINGERPRINT="$(fingerprint_from "$bc250_cec_info" BC250_CEC_FINGERPRINT "$BC250_CEC_FINGERPRINT")"
BC250_PACCACHE_CLEANUP_FINGERPRINT="$(fingerprint_from "$bc250_paccache_cleanup_info" BC250_PACCACHE_CLEANUP_FINGERPRINT "$BC250_PACCACHE_CLEANUP_FINGERPRINT")"
BC250_FIXES_FINGERPRINT="$(fingerprint_from "$bc250_fixes_info" BC250_FIXES_FINGERPRINT "$BC250_FIXES_FINGERPRINT")"
BC250_CH7218_FW_FINGERPRINT="$(fingerprint_from "$bc250_ch7218_fw_info" BC250_CH7218_FW_FINGERPRINT "$BC250_CH7218_FW_FINGERPRINT")"
BC250_ATMOS_FINGERPRINT="$(fingerprint_from "$bc250_atmos_info" BC250_ATMOS_FINGERPRINT "$BC250_ATMOS_FINGERPRINT")"
BC250_VCN_FW_FINGERPRINT="$(fingerprint_from "$bc250_vcn_fw_info" BC250_VCN_FW_FINGERPRINT "$BC250_VCN_FW_FINGERPRINT")"
LINUX_CACHYOS_BC250_META_FINGERPRINT="$(fingerprint_from "$linux_cachyos_bc250_meta_info" LINUX_CACHYOS_BC250_META_FINGERPRINT "$LINUX_CACHYOS_BC250_META_FINGERPRINT")"
PROTONGE_LATEST_BC250_FINGERPRINT="$(fingerprint_from "$protonge_info" PROTONGE_LATEST_BC250_FINGERPRINT "$PROTONGE_LATEST_BC250_FINGERPRINT")"
PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT="$(fingerprint_from "$proton_native_info" PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT "$PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT")"

SOURCE_FINGERPRINT="$(printf '%s\n' \
    "$KERNEL_STABLE_FINGERPRINT" "$KERNEL_RC_FINGERPRINT" "$KERNEL_BORE_FINGERPRINT" \
    "$MESA_FINGERPRINT" "$LIB32_MESA_FINGERPRINT" "$MESA_GIT_FINGERPRINT" \
    "$BC250_DUAL_AUDIO_FINGERPRINT" "$BC250_CEC_FINGERPRINT" "$BC250_PACCACHE_CLEANUP_FINGERPRINT" "$BC250_FIXES_FINGERPRINT" "$BC250_CH7218_FW_FINGERPRINT" "$BC250_ATMOS_FINGERPRINT" "$BC250_VCN_FW_FINGERPRINT" "$LINUX_CACHYOS_BC250_META_FINGERPRINT" \
    "$PROTONGE_LATEST_BC250_FINGERPRINT" "$PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT" | \
    sha256sum | awk '{print $1}')"

cat > build-info.env <<EOF_INFO
SOURCE_FINGERPRINT=${SOURCE_FINGERPRINT}
KERNEL_STABLE_FINGERPRINT=${KERNEL_STABLE_FINGERPRINT}
KERNEL_RC_FINGERPRINT=${KERNEL_RC_FINGERPRINT}
KERNEL_BORE_FINGERPRINT=${KERNEL_BORE_FINGERPRINT}
MESA_FINGERPRINT=${MESA_FINGERPRINT}
LIB32_MESA_FINGERPRINT=${LIB32_MESA_FINGERPRINT}
MESA_GIT_FINGERPRINT=${MESA_GIT_FINGERPRINT}
BC250_DUAL_AUDIO_FINGERPRINT=${BC250_DUAL_AUDIO_FINGERPRINT}
BC250_CEC_FINGERPRINT=${BC250_CEC_FINGERPRINT}
BC250_PACCACHE_CLEANUP_FINGERPRINT=${BC250_PACCACHE_CLEANUP_FINGERPRINT}
BC250_FIXES_FINGERPRINT=${BC250_FIXES_FINGERPRINT}
BC250_CH7218_FW_FINGERPRINT=${BC250_CH7218_FW_FINGERPRINT}
BC250_ATMOS_FINGERPRINT=${BC250_ATMOS_FINGERPRINT}
BC250_VCN_FW_FINGERPRINT=${BC250_VCN_FW_FINGERPRINT}
LINUX_CACHYOS_BC250_META_FINGERPRINT=${LINUX_CACHYOS_BC250_META_FINGERPRINT}
PROTONGE_LATEST_BC250_FINGERPRINT=${PROTONGE_LATEST_BC250_FINGERPRINT}
PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT=${PROTON_CACHYOS_NATIVE_BC250_FINGERPRINT}
LAST_RUN_KERNEL_STABLE_BUILD=${BUILD_KERNEL_STABLE}
LAST_RUN_KERNEL_RC_BUILD=${BUILD_KERNEL_RC}
LAST_RUN_KERNEL_BORE_BUILD=${BUILD_KERNEL_BORE}
LAST_RUN_MESA_BUILD=${BUILD_MESA}
LAST_RUN_LIB32_MESA_BUILD=${BUILD_LIB32_MESA}
LAST_RUN_MESA_GIT_BUILD=${BUILD_MESA_GIT}
LAST_RUN_BC250_DUAL_AUDIO_BUILD=${BUILD_BC250_DUAL_AUDIO}
LAST_RUN_BC250_CEC_BUILD=${BUILD_BC250_CEC}
LAST_RUN_BC250_PACCACHE_CLEANUP_BUILD=${BUILD_BC250_PACCACHE_CLEANUP}
LAST_RUN_BC250_FIXES_BUILD=${BUILD_BC250_FIXES}
LAST_RUN_BC250_CH7218_FW_BUILD=${BUILD_BC250_CH7218_FW}
LAST_RUN_BC250_ATMOS_BUILD=${BUILD_BC250_ATMOS}
LAST_RUN_BC250_VCN_FW_BUILD=${BUILD_BC250_VCN_FW}
LAST_RUN_LINUX_CACHYOS_BC250_META_BUILD=${BUILD_LINUX_CACHYOS_BC250_META}
LAST_RUN_PROTONGE_LATEST_BC250_BUILD=${BUILD_PROTONGE_LATEST_BC250}
LAST_RUN_PROTON_CACHYOS_NATIVE_BC250_BUILD=${BUILD_PROTON_CACHYOS_NATIVE_BC250}
KERNEL_STABLE_PKGBASE=${stable_pkgbase}
KERNEL_STABLE_PKGVER=${stable_pkgver}
KERNEL_STABLE_PKGREL=${stable_pkgrel}
KERNEL_RC_PKGBASE=${rc_pkgbase}
KERNEL_RC_PKGVER=${rc_pkgver}
KERNEL_RC_PKGREL=${rc_pkgrel}
KERNEL_BORE_PKGBASE=${bore_pkgbase}
KERNEL_BORE_PKGVER=${bore_pkgver}
KERNEL_BORE_PKGREL=${bore_pkgrel}
MESA_CACHYOS_COMMIT=${mesa_cachyos_commit}
LIB32_MESA_CACHYOS_COMMIT=${lib32_cachyos_commit}
MESA_GIT_CACHYOS_COMMIT=${mesa_git_cachyos_commit}
MESA_PKGVER=${mesa_pkgver}
MESA_PKGREL=${mesa_pkgrel}
MESA_EPOCH=${mesa_epoch}
LIB32_MESA_PKGVER=${lib32_pkgver}
LIB32_MESA_PKGREL=${lib32_pkgrel}
LIB32_MESA_EPOCH=${lib32_epoch}
MESA_GIT_COMMIT=${mesa_git_commit}
MESA_GIT_PKGVER=${mesa_git_pkgver}
MESA_GIT_PKGREL=${mesa_git_pkgrel}
MESA_GIT_LIB32=${mesa_git_lib32}
BC250_DUAL_AUDIO_PKGVER=${bc250_dual_audio_pkgver}
BC250_DUAL_AUDIO_PKGREL=${bc250_dual_audio_pkgrel}
BC250_CEC_PKGVER=${bc250_cec_pkgver}
BC250_PACCACHE_CLEANUP_PKGVER=${bc250_paccache_cleanup_pkgver}
BC250_FIXES_PKGVER=${bc250_fixes_pkgver}
BC250_CH7218_FW_PKGVER=${bc250_ch7218_fw_pkgver}
BC250_ATMOS_PKGVER=${bc250_atmos_pkgver}
BC250_VCN_FW_PKGVER=${bc250_vcn_fw_pkgver}
BC250_CEC_PKGREL=${bc250_cec_pkgrel}
BC250_PACCACHE_CLEANUP_PKGREL=${bc250_paccache_cleanup_pkgrel}
BC250_FIXES_PKGREL=${bc250_fixes_pkgrel}
BC250_CH7218_FW_PKGREL=${bc250_ch7218_fw_pkgrel}
BC250_ATMOS_PKGREL=${bc250_atmos_pkgrel}
BC250_VCN_FW_PKGREL=${bc250_vcn_fw_pkgrel}
LINUX_CACHYOS_BC250_META_PKGVER=${linux_cachyos_bc250_meta_pkgver}
LINUX_CACHYOS_BC250_META_PKGREL=${linux_cachyos_bc250_meta_pkgrel}
PROTONGE_LATEST_BC250_PKGVER=${protonge_pkgver}
PROTONGE_LATEST_BC250_PKGREL=${protonge_pkgrel}
PROTONGE_LATEST_BC250_GE_TAG=${protonge_ge_tag}
PROTONGE_LATEST_BC250_OPTISCALER=${protonge_optiscaler}
PROTON_CACHYOS_NATIVE_BC250_PKGVER=${proton_native_pkgver}
PROTON_CACHYOS_NATIVE_BC250_PKGREL=${proton_native_pkgrel}
PROTON_CACHYOS_NATIVE_BC250_OPTISCALER=${proton_native_optiscaler}
GITHUB_SHA=${GITHUB_SHA:-local}
BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF_INFO

# Built before the notes rather than appended after them, so it sits with the
# other Proton packages instead of trailing the file. Empty until this package
# has published once: a section full of blank versions is worse than no section.
pytorch_section=""
if [[ "$pytorch_present" == true ]]; then
    pytorch_section="$(cat <<EOF_PYTORCH_NOTES

## bc250-pytorch (opt-in)

- Package version: \`${pytorch_pkgver}-${pytorch_pkgrel}\`
- PyTorch with torchvision and torchaudio, and ROCm built for the BC-250 GPU
  (gfx1013), in its own Python under \`/opt/bc250-pytorch\`. It does not use the
  system Python or system ROCm, so CachyOS updates do not affect it.
- Use it through a venv: \`/opt/bc250-pytorch/bin/python3 -m venv
  --system-site-packages ~/app/venv\`. \`bc250-pytorch-check\` tests the GPU.
- Needs \`amdgpu.sched_policy=2\`, which also changes GPU scheduling for games;
  see [ROCm](https://github.com/MastaG/linux-cachyos-bc250/blob/main/docs/ROCM.md).
- Not part of \`linux-cachyos-bc250-meta\`: \`sudo pacman -S bc250-pytorch\`.
EOF_PYTORCH_NOTES
)"
fi

q36_section=""
if [[ "$q36_present" == true ]]; then
    q36_section="$(cat <<EOF_Q36_NOTES

## q36-git (opt-in)

- Package version: \`${q36_pkgver}-${q36_pkgrel}\`
- Ninnix/q36 main commit: \`${q36_commit}\`
- QuarkStar: Vulkan LLM inference written for the BC-250 (\`q36\`, \`q36-server\`,
  \`q36-agent\`, \`q36-bench\`, \`q36-eval\`), built for Zen 2. The compiled shaders
  are in \`/usr/lib/q36\`; \`q36-download-model\` stores models in
  \`~/.local/share/q36/gguf\`. Upstream's documentation is in \`/usr/share/doc/q36\`.
- Not part of \`linux-cachyos-bc250-meta\`: \`sudo pacman -S q36-git\`.
EOF_Q36_NOTES
)"
fi

gamescope_section=""
if [[ "$gamescope_present" == true ]]; then
    gamescope_section="$(cat <<EOF_GAMESCOPE_NOTES

## gamescope + lib32-gamescope (temporary)

- Package versions: gamescope \`${gamescope_version}\`, lib32-gamescope \`${lib32_gamescope_version}\`
- CachyOS's own PKGBUILDs, unchanged, built here because CachyOS's repositories still
  ship an older gamescope. This repository comes first in \`pacman.conf\`, so
  \`sudo pacman -Syu\` picks these up. They are removed again once CachyOS publishes
  this version or a newer one; CachyOS's packages then take over.
EOF_GAMESCOPE_NOTES
)"
fi

slr_section=""
if [[ "$proton_slr_present" == true ]]; then
    slr_section="$(cat <<EOF_SLR_NOTES
## proton-cachyos-slr-bc250 (opt-in)

- Package version: \`${proton_slr_pkgver}-${proton_slr_pkgrel}\` (\`${proton_slr_srctag}\`)
- The same CachyOS Proton as \`proton-cachyos-native-bc250\`, from the same
  release, but built as a **Steam Linux Runtime** tool — so games that need the
  runtime work with it, including the ones with EasyAntiCheat or BattlEye that
  will not run on the native build at all.
- Compiled from source for this hardware rather than repacked:
  \`-O3 -march=x86-64-v3 -mtune=znver2\` through every component, in Valve's
  Steam Runtime SDK image, by \`scripts/build-proton-runtime-dist.sh\`.
- Same pinned FSR4 payload as the other two: the AMD provider, OptiScaler
  \`${proton_slr_optiscaler}\`, OptiPatcher, fakenvapi \`${proton_slr_fakenvapi}\`
  and the shared preset, all verified by SHA256 before they reach a prefix.
- Installs **alongside** the official \`proton-cachyos-slr\`, not over it. Both
  appear in Steam; this one as **proton-cachyos-… (BC-250)**.
- Same launch options as the other two. Note that FSR4 and OptiScaler disable
  themselves when a game is detected as using EasyAntiCheat or BattlEye —
  injecting into those games risks a ban. That detection is a safety net rather
  than a guarantee: set \`PROTON_FSR4_UPGRADE=0 %command%\` yourself when in
  doubt.
- **New: the anti-cheat guard can be switched off** by players who accept the ban risk:
  \`BC250_FSR4_IGNORE_ANTICHEAT=1 %command%\` for one game, or the file
  \`~/.config/bc250-fsr4/ignore-anticheat\` for every game (all three packages).

\`\`\`bash
sudo pacman -S proton-cachyos-slr-bc250
\`\`\`
EOF_SLR_NOTES
)"
fi


cat > RELEASE_NOTES.md <<EOF_NOTES

# BC-250 CachyOS kernels + Mesa + AI repository

## Kernels

### Stable: \`${stable_pkgbase}\`

- Upstream source: \`${stable_source}\`
- Version: \`${stable_pkgver}-${stable_pkgrel}\`
- Patch set: \`${stable_patch_set}\`
- The Cyan Skillfish DP-audio spread-spectrum fix is omitted: it has been upstream since Linux 7.2.
- Now built on Linux 7.3.1 (\`cachyos-7.3.1-1\`), so this kernel carries the same twenty-seven patches as the RC one -- including the \`ch7218-vrr-allowlist\` and \`pcon-vrr-hf-vsdb\` carries described under the RC section below. CachyOS's \`7.2/hdmi\` branch used to provide that behaviour on the stable side and 7.3 does not, so VRR through a CH7218 needs the patches here now.
- Five GPU-side patches based on \`tools/bc250-amdgpu/bc250-amdgpu.patch\` in \`superkeka/KytyPS5-Native\` (\`faf53a5\`), split one patch per feature: the KFD runlist TLB flush (\`0008\`) now covers the map as well as the unmap site and its knob became a bitmask, the compute queue's static VMID is flushed when HWS is off, a second gfx ring on pipe 0 (\`amdgpu.bc250_gfx_queues=2\`), EOP interrupts of render-node submissions delivered as KFD events (\`amdgpu.bc250_gfx_eop_events\`, **off by default** unlike upstream's 2: optional and untested, Kyty runs the same games without it; \`amdgpu.bc250_gfx_eop_events=2\` on the kernel command line turns it on) and \`AMDGPU_VM_MTYPE_RW\` mapped to the PS5's cached-and-shared MTYPE (\`amdgpu.bc250_mtype_rw\`, default 1), plus \`amdgpu.bc250_tlb_flush_type\` to force the flush type of every GPU TLB invalidation (default -1, nothing changes). Only the MTYPE change is on by default, the rest need a kernel parameter; see the kernel patch set section of \`docs/PATCHES.md\`.

### Release candidate: \`${rc_pkgbase}\`

- Upstream source: \`${rc_source}\`
- Version: \`${rc_pkgver}-${rc_pkgrel}\`
- Patch set: \`${rc_patch_set}\`
- Built from the \`patches/linux-cachyos-rc\` set, which since Linux 7.3 became stable is an identical copy of the stable set; the two directories stay separate because each is regenerated against its own CachyOS tag.
- The \`hdmi21-vtem-on-tmds.patch\` carry ("Emit VTEM for HF-VSDB VRR on TMDS links", upstream \`640fd039dc8b\`) has been **dropped**. It is queued for Linux 7.4 -- it landed in \`drm-next\` on 2026-09-02, one day after 7.3-rc1 was tagged -- so it arrives on its own with the next series. It also only ever applied through a passive DP++ adapter; through an active DP->HDMI converter the GPU speaks DisplayPort and the code never ran. The other seven patches of the original backport arrived in \`cachyos-7.3-rc2-1\` via CachyOS's \`7.3/hdmi\` merge and were dropped earlier.
- **\`ch7218-vrr-allowlist.patch\` (both sets)** -- FreeSync passthrough on a Chrontel CH7218 DP-to-HDMI 2.1 adapter (DPCD branch OUI \`2B:02:F0\`, UGREEN DP134 and most compact "8K" plugs). CachyOS's 7.2 kernel listed this converter in the FreeSync PCON allowlist; its 7.3 line was rebuilt on a different VRR series and does not -- checked against \`cachyos-7.3.0-2\` on 2026-10-21 -- so on 7.3 the same adapter fails the allowlist and VRR is silently absent, identical hardware. One static table entry, unconditional (it cannot be gated and only states the chip may carry VRR, which it does). Unrelated to the opt-in CH7218 quirk above.
- **\`pcon-vrr-hf-vsdb.patch\` (both sets)** -- the allowlist entry above was necessary but not sufficient. On 7.3 a DP-to-HDMI PCON gets its VRR range only from the AMD FreeSync EDID block, parsed by DMUB/DMCU firmware that DCN201 does not have, so the parse always fails on a BC-250 and the range stays 0/0 even when every DPCD gate passes. This adds what \`7.2/hdmi\` already did: fall back to the HDMI Forum VRR range the DRM core parses in software. Covers TVs without an AMD block too. \`drm.debug=0x2\` logs the decision as \`VRR: PCON HF-VSDB fallback\`.

### BORE: \`${bore_pkgbase}\`

- Upstream source: \`${bore_source}\`
- Version: \`${bore_pkgver}-${bore_pkgrel}\`
- Patch set: \`${bore_patch_set}\`
- Uses the same BC-250 patch set as the stable kernel (\`patches/linux-cachyos\`).

All three kernels use:

- ISA baseline: **x86-64-v3** (CachyOS \`${processor_opt}\`)
- CPU tuning: **Zen 2** (\`KCFLAGS=-mtune=${cpu_tune}\`)
- BC-250 telemetry/GPU-activity fixes, with 8-core SMU metrics decoding matched to the patched SMU firmware in the current community BIOS. **8-core boards must run patched SMU firmware -- there is no supported fallback for stock/unpatched SMU firmware on 8 cores.** Patch it via https://github.com/Forbidden-Darkness/AMD-BC-250-UEFI-v2.2-Firmware-Menu-Script/releases (prebuilt flashable UEFI) or https://github.com/rw-r-r-0644/bc250-smu-unlock (userspace patcher)
- GFX1013 PASID TLB invalidation fix and compute GFXOFF guard
- Opt-in KFD/HWS runlist TLB workaround (\`amdgpu.bc250_flush_by_runlist=1\`)
- AMDGPU TTM NULL-page cleanup guard for partially populated BOs
- Widened Cyan Skillfish SMU SCLK range (350-2230 MHz) for userspace SMU governors
- 4K120 at 4:4:4 over HDMI 2.1, on by default: HDMI 2.1 PCON negotiation (\`dcn201-hdmi21-pcon.patch\`) and the two on-die DCN201 DSC engines (\`dcn201-enable-dsc.patch\`) through an active DP 1.4 -> HDMI 2.1 FRL adapter. Verified on a BC-250 into an LG G5 via a UGREEN 8K adapter: FRL PCON negotiated, DSC at 12 bpp, 3840x2160@120 RGB with HDR. A native DisplayPort monitor or a passive adapter is untouched either way. \`amdgpu.bc250_hdmi21=0\` switches it off and gives an unpatched kernel back. Not upstream -- the work of TeleBooth (https://gist.github.com/TeleBooth/d88ef745895d444a401d0e621de9818e).
- **Opt-in: CH7218 adapter quirk for a black screen at 4K120** (found, diagnosed and originally written by **@dejan_994**). Some DP-to-HDMI 2.1 adapters built on a Chrontel CH7218 -- UGREEN units among them, DPCD branch OUI \`2B:02:F0\`, branch name \`CH7218\` -- ship firmware that reports no HDMI downstream port, or reports it as DisplayPort, when the adapter is in fact a DP-to-HDMI 2.1 converter. The driver believes it, never negotiates FRL, and sends 4K90/4K120 as plain DisplayPort video the adapter cannot emit over TMDS: black screen, while 4K60 keeps working. \`ch7218-pcon-quirk.patch\` forces the converter identity and restores the 12 bpc / FRL 48 Gbps / YCbCr 4:2:2 and 4:2:0 ceilings. **Off by default -- enable with \`amdgpu.bc250_ch7218_quirk=1\`** alongside the default \`amdgpu.bc250_hdmi21=1\`, then confirm with \`cat /sys/module/amdgpu/parameters/bc250_ch7218_quirk\` (the \`CH7218 quirk\` dmesg lines appear only in a detection where the firmware actually misreported; a correctly-reporting adapter is left untouched and silent, and since this build the final ceiling re-assert is also limited to those detections). It stays opt-in because plenty of CH7218 adapters work correctly and nothing in the DPCD tells a broken unit from a healthy one, so enabling it for everyone would override correct information from working hardware. With the parameter unset the kernel behaves exactly as it would without the patch: every part of this workaround checks the switch before touching anything. If 4K120 is still absent afterwards, check the sink EDID for CTA VIC 118 -- that is a display limitation, not a kernel one. Details in docs/PATCHES.md.
- **Experimental, opt-in: \`pcon-force-dsc.patch\`** -- for DP-to-HDMI 2.1 adapters that advertise no DSC decoder although the chip has one. A Cable Matters 102101 (Synaptics VMM7100, fw 7.02.120) reports no DSC and no FEC on this board, so 4K120 is built as YCbCr 4:2:2 10-bit instead of RGB 12-bit with DSC. \`amdgpu.bc250_pcon_force_dsc=1\` advertises a DSC 1.2a decoder and FEC on behalf of an adapter whose DSC block is entirely zero (the block a known-good CH7218 reports is used as the template) and drives it accordingly. It is a probe of the adapter's firmware, not a fix: if it really cannot decode, 4K120 comes up black or corrupted and the parameter must be removed. Adapters that advertise any DSC capability are never touched. Logs what it overrode at warning level. Off by default; with the parameter unset the helper returns before touching anything.
- **Always on: a CH7218 that denies its own DSC decoder is corrected.** Split out of the opt-in quirk above into \`ch7218-dsc-restore.patch\`, and deliberately not behind a parameter. Some CH7218 firmware clears DP_DSC_SUPPORT while still reporting the decoder's revision, slice capabilities and maximum bits per pixel -- a combination that cannot describe real hardware. DC believed the bit, and since a DP 1.4 HBR3 x4 link cannot carry 4K120 RGB uncompressed, the stream came back as YCbCr 4:2:2 10-bit instead: picture unaffected, colour detail quietly worse, nothing logged. Seen on an adapter that reports everything else correctly, after the display returned from standby. Unlike the identity quirk this cannot override a correct report -- if the bit is set there is nothing to do, and if the capability block is empty the adapter really has no decoder -- so it needs no opt-in. \`amdgpu.bc250_hdmi21=0\` switches it off with the rest of the PCON path; \`dmesg | grep 'restored cleared DSC_SUPPORT'\` shows when it stepped in.
- **New, on by default: CH7218 DSC decoder errors after a warm reboot are cleared.** After a DSC modeset on a CH7218 the kernel reads the converter's DSC status; a decoder error that survives clearing forces a link re-detect, which ends the blocks of noise some boards showed after a warm reboot (#40). \`amdgpu.cs_dsc_check_ms=0\` turns it off.
- **Fixed: the display going dark on a mode change.** The BC-250 reaches HDMI through a DP-to-HDMI 2.1 converter; when the display stream stays off longer than a few seconds -- a slow session handover -- the converter drops its HDMI side, and the driver brings the picture back from cached link state without re-detecting, reporting success into a dead link. \`cs-relink-after-long-blank.patch\` now times the blank and forces a full re-detect (the same thing a cable re-plug does) when the stream returns after more than \`amdgpu.cs_relink_ms\` milliseconds, default 3000, a quarter second after the mode is set. Short switches are untouched: a normal handover blanks for about 0.1 s. Runtime-writable knobs: \`cs_relink_ms\` (3000; 0 disables), \`cs_relink_delay_ms\` (250), \`cs_relink_cooldown_ms\` (10000, a hard loop breaker), \`cs_relink_at_boot\` (0), \`cs_relink_debug\` (on; \`dmesg | grep 'bc250 relink'\`). **\`cs_relink_at_boot\` is new and OFF by default**: the blank timer only sees blanks that happen while the driver is running, so a machine that boots with the adapter already stuck gets no help -- reported surviving several reboots before clearing on its own. Set \`amdgpu.cs_relink_at_boot=1\` to also re-detect once on the first screen of a boot, then read \`dmesg | grep 'bc250 relink'\` to see what it decided. It stays off because the benefit is unproven -- the driver already runs a full detect about three seconds earlier, and nothing can tell a stuck adapter from a healthy one -- while the cost is a real mode change and hotplug event rather than a quiet probe. Bounded to the first 60 s of uptime, and it does not start the cooldown timer, so it cannot swallow the first genuine long blank of the boot. **Not a DSC problem** -- reproduced with \`amdgpu.bc250_hdmi21=0\` on an uncompressed 4-lane HBR2 link. A GPU governor is not the cause but makes it far more likely, because it lengthens session handovers (0.09 s without, 4.4 s with, same switch); \`temp-read = \"sysfs\"\` avoids that. Verified to arm on every blank over the threshold and recover each time, without looping; not verified that every recovery was necessary, since long blanks sometimes survived unaided before the patch. Details and the measurements in docs/PATCHES.md.
- Opt-in 40 CU unlock (\`amdgpu.bc250_cc_write_mode=3\`), off by default; cap clocks to ~1500 MHz before enabling
- Opt-in per-shader-array WGP unlock (\`amdgpu.bc250_cc_wgp_mask=0x1d,0x1f,0x0f,0x1f\` style), for boards with defective harvested WGPs; unlike a userspace unlock it is seen by KFD/ROCm. Verified on a board with a defective WGP pair: 36 CUs in \`rocminfo\` (issue #14).
- **the BC-250 secure processor (PCI \`1022:143e\`) is bound by the \`ccp\` driver** -- a carry of Mattia Tadini's 3-patch series (LKML, 2026-09-19, unmerged): two generic PSP init fixes plus the board's register layout. Platform access only (no SEV, no TEE, no crypto engine); the device stops being \`(no driver)\` and its firmware version is readable from sysfs. Nothing user-facing depends on it.
- \`nct6687.ko\` from Fred78290/nct6687d commit \`${nct_commit}\`
- upstream \`nct6683\` disabled to avoid claiming the same Super-I/O IDs
- **BC-250 VRM and GDDR6 temperature drivers** -- \`bc250_vrm.ko\` (Hexxeh/bc250-vrm-dkms \`${bc250_vrm_tag:-untagged}\`, \`${bc250_vrm_commit:-unknown}\`) and \`bc250_memory.ko\` (Hexxeh/bc250-memory-dkms \`${bc250_memory_tag:-untagged}\`, \`${bc250_memory_commit:-unknown}\`), built into all three kernels. \`bc250_vrm\` loads automatically and reads CPU/GPU rail voltage, current, temperature and power from the VRM controller through the board's NCT6687 Super I/O, with no hardware modification since v1.1.0. \`bc250_memory\` is opt-in: it is built without its automatic-load alias, so it loads only when you add it to \`/etc/modules-load.d/\` (or run \`sudo modprobe bc250_memory\`). \`bc250_memory\` reads per-chip GDDR6 temperatures through the SMU; on load it patches SMU firmware memory (\`auto_patch=1\`) and needs a BIOS with SMU debug access, otherwise it refuses to load. Details in the README.

## Patched stable CachyOS Mesa

- CachyOS packaging commit: \`${mesa_cachyos_commit}\`
- Version: \`${mesa_pkgver}-${mesa_pkgrel}\`${mesa_epoch:+ (epoch ${mesa_epoch})}
- Applied patches: \`0001\` compute-queue fix, \`0002\` DirectMesh v1.4 (mesh/task shaders), \`0003\` BC-250 FSR4 EXP-042B (V3) deferred SDot lowering, \`0004\` FSR4 combined-unroll selection, \`0005\` FSR4 image-preparation and texture candidates, \`0006\` FSR4 resolution-variant coverage and 8K masked-store guard, \`0007\` FSR4 production defaults.
- **New: DirectMesh v1.4.** Mesh shaders that used to be refused (objects missing, or a 3D world that stays black while menus work) now render through the new Task index route: slower than the Mesh route and only used when no Mesh route fits; \`RADV_BC250_MESH_TASK_IDX=0 %command%\` turns it off for a game. More shapes stay on the faster Mesh route, and the driver no longer writes its defaults into the game's environment. Its author's BC-250 GPU gate passed (24/24, no GPU faults); it has not been run in games yet, so please report what you see. (v1.4.1 was withdrawn by its author and is not used.)
- **Mesh and task shaders (DirectMesh v1.4 by lonewolf0622; its CPU unit tests pass 135/135 on this tree)**: \`VK_EXT_mesh_shader\` (Mesh and Task), \`VK_KHR_fragment_shader_barycentric\`, and since v1.2 D3D12 \`ExecuteIndirect\` with mesh draws (device-generated commands) and multiview with mesh shaders, and since v1.3 indexed mesh draws (meshlets of 96+ vertices about 1.5-1.9x faster than v1.2, per the author) on the BC-250. Since v1.3.1 it is on by default when a BC-250 is present (no launch option needed; \`RADV_DIRECTMESH=0 %command%\` turns it off, any value but \`1\` does), and the indexed route's storage lives in GTT instead of VRAM, which fixes a GPU hang at 4K. It also enables fragment shader barycentrics and a no-op variable-rate-shading extension for DirectX 12 Ultimate. With it off none of this is exposed, and other GPUs are never affected. Mesh is drawn on a safe direct path that rules out the index patterns that hang this chip, and anything that cannot be proven safe is refused rather than drawn unprotected. The author reports 3,558/3,558 mesh-shader CTS cases passing on hardware with no hangs (v1.3: 1,902/1,902 \`dEQP-VK.mesh_shader.*\` including multiview), and Final Fantasy VII Rebirth, Control, Hellblade 2, Alan Wake 2 and Crimson Desert running; not yet re-tested on hardware with this build. Replaces the old \`RADV_GFX103=1\` override, which no longer does anything. While enabled, D3D12 games do not get graphics pipeline libraries or shader objects (DXVK games keep them); mesh pipeline-statistics queries and per-primitive shading rate from mesh shaders are not supported. DirectMesh also turns on wider NGG culling and 32-byte render-target compression blocks for everything the game draws. \`RADV_DEBUG=nomeshshader\` hides mesh shaders for comparison, and \`RADV_BC250_MESH_IDXPASS=0\` keeps v1.3 on its older Mesh route.
- \`0004\`-\`0007\` are all active by default: \`0007\` flips the \`0005\`/\`0006\` candidates on, so \`BC250_FSR4_IMAGEPREP\`, \`BC250_FSR4_TEXTURE\` and \`BC250_FSR4_RESOLUTION_VARIANTS\` default to enabled and are set to \`0\` to turn them off, not to \`1\` to turn them on. \`BC250_FSR4_DISABLE=1\` switches off the profile-specific rewrites entirely. Every FSR4 rewrite is gated on exact shader identity, so an unmatched shader is left untouched.
- \`0004\`-\`0006\` are the work of fish / @iamastrangeloop, \`0007\` of daniel-h-0, rebased onto this tree. Their reported figure for \`0004\` is 8.015 ms to 5.843 ms per FSR4.1.1 INT8 upscale at 1440p Balanced (27.1%); the opt-in candidates measure around 1% each and are not independently verified here.
- \`0001\` and \`0003\` are always active. \`0003\`'s multiply-chain \`SDot\` lowering is restricted to RADV/ACO on GFX1013 (upstream applied it to every driver without hardware dot product, including ones that cannot compile the opcode it emits). The FSR4 shader-cache separation is likewise limited to the BC-250, so other AMD GPUs keep upstream's cache UUID.
- Every LLVM-linked Mesa package is pinned to the LLVM it was built with, so pacman refuses an LLVM update that would leave no working driver, until a Mesa built for the new LLVM is published.
- CPU target: \`-march=x86-64-v3 -mtune=znver2\`

## Patched stable CachyOS lib32-mesa

- CachyOS packaging commit: \`${lib32_cachyos_commit}\`
- Version: \`${lib32_pkgver}-${lib32_pkgrel}\`${lib32_epoch:+ (epoch ${lib32_epoch})}
- Uses the same patch series and runtime gating as stable 64-bit Mesa.
- CPU target: \`-march=x86-64-v3 -mtune=znver2\`

## Patched CachyOS mesa-git

- CachyOS packaging commit: \`${mesa_git_cachyos_commit}\`
- Mesa main commit: \`${mesa_git_commit}\`
- Package version: \`${mesa_git_pkgver}-${mesa_git_pkgrel}\`
- Builds both \`mesa-git\` and \`lib32-mesa-git\` from the same pinned Mesa commit.
- Applies the same separately rebased \`0001\`-\`0007\` series, in order, as the stable Mesa packages.
- \`0001\` and the FSR4 patches \`0003\`-\`0007\` are active; DirectMesh mesh/task shaders are on by default with a BC-250 (\`RADV_DIRECTMESH=0\` turns them off). The mesa-git DirectMesh is a port onto Mesa main (it targets 26.2): it carries a taskmesh firmware-bug workaround main deleted, which the BC-250 still needs.
- CPU target: \`-march=x86-64-v3 -mtune=znver2\`

## BC-250 dual-output audio

- Package version: \`${bc250_dual_audio_pkgver}-${bc250_dual_audio_pkgrel}\`
- Packages [MastaG/bc250-dual-audio](https://github.com/MastaG/bc250-dual-audio):
  a WirePlumber policy giving the BC-250 two permanent, mutually-exclusive
  outputs — native HDMI/DP (untouched, EDID/ELD-driven) and a switchable
  Dolby Digital 5.1 (AC3) virtual sink, selectable like any other output in
  Steam or KDE.
- Installed by \`linux-cachyos-bc250-meta\`; otherwise install with \`sudo pacman -S bc250-dual-audio\`.

\`\`\`bash
sudo pacman -S bc250-dual-audio
systemctl --user restart pipewire pipewire-pulse wireplumber
/usr/share/bc250-dual-audio/check.sh
\`\`\`

## BC-250 CEC

- Package version: \`${bc250_cec_pkgver}-${bc250_cec_pkgrel}\`
- Identifies this board to the HDMI CEC bus as \`SteamOS\`, and replugs the
  HDMI link (the same re-detect a physical cable pull triggers) when the
  display reports powering on over CEC -- catching cases the kernel's own
  blank-duration relink heuristic does not, since it reacts to the display's
  actual power state instead of a timer. Detection only: it never sends a
  power command to the display.
- Needs a CEC-capable link -- most DP-to-HDMI adapters do not tunnel CEC
  (check with \`cec-ctl --list-devices\`). Enabled automatically on install
  and pulled in by \`linux-cachyos-bc250-meta\`; without a CEC adapter it
  waits for one to appear and otherwise sits idle.

## Older builds

- The three previous builds of every package stay on this release for
  downgrades; the pacman database lists only the current one. The list is in
  \`archive-index.txt\`; install one with
  \`sudo pacman -U https://github.com/MastaG/linux-cachyos-bc250/releases/download/repo/<file>\`.

## BC-250 fixes

- Package version: \`${bc250_fixes_pkgver}-${bc250_fixes_pkgrel}\`
- Small corrections for other packages, applied by a pacman hook that runs
  after \`cachyos-handheld\` or this package is installed or upgraded. It
  currently repoints the "Return to Gaming Mode" desktop shortcut, which
  \`cachyos-handheld\` 1.4.1 sends to \`steamosctl\` (that does nothing on a
  BC-250), at \`steamos-session-select\`. Each fix only acts while its problem
  is still there.
- It also links \`/run/host\` to \`/\` (a tmpfiles rule, only when \`/run/host\`
  is absent). The Steam beta client builds the path of tools installed under
  \`/usr/share/steam/compatibilitytools.d\` as \`/run/host/usr/share/steam/...\`
  but starts the game on the host, so those tools (the BC-250 Proton packages
  included) failed to launch with no log.
- Part of \`linux-cachyos-bc250-meta\`.

## BC-250 pacman cache cleanup (opt-in)

- Package version: \`${bc250_paccache_cleanup_pkgver}-${bc250_paccache_cleanup_pkgrel}\`
- A pacman hook that empties the package cache after every install, upgrade
  or removal (\`paccache -rk0\` and \`paccache -ruk0\`), so updates stop
  filling the BC-250's small disk with old packages. Downgrades come from this
  repository, which keeps older builds, instead of the local cache.
- Not part of \`linux-cachyos-bc250-meta\`; install it if you want it:
  \`sudo pacman -S bc250-paccache-cleanup\`.

## BC-250 CH7218 adapter firmware flasher (opt-in)

- Package version: \`${bc250_ch7218_fw_pkgver}-${bc250_ch7218_fw_pkgrel}\`
- For the UGREEN DisplayPort to HDMI 2.1 adapter (Chrontel CH7218A): UGREEN's
  own Linux updater, UGREEN's 07.00.54 firmware unchanged, and two copies of it
  with the HDMI scrambling watchdog (one byte) and the HDMI 2.1 link monitor
  (a second byte) kept running. The first fixed image is what the author runs;
  the second is untested. UGREEN's newer 07.00.69, which they sent after our
  technical report, is included unchanged (\`ugreen-69\`): the latest firmware, but
  without VRR support (07.00.54, \`original\`, is the last version with VRR).
  \`tmds\` (54) and \`tmds-69\` carry a one-byte watchdog timer fix; use one of them if
  you get link or picture loss after equipment was turned off, or while the input
  was inactive for a while.
- Nothing runs on its own: flashing is \`sudo bc250-ch7218-flash flash
  original|tmds|tmds-frl|ugreen-69|tmds-69\`, run by hand, and only on an adapter on firmware
  07.00.xx (69 or older). Read \`/usr/share/doc/bc250-ch7218-fw/README.md\` first.
- Not part of \`linux-cachyos-bc250-meta\`:
  \`sudo pacman -S bc250-ch7218-fw\`.

## BC-250 height sound: Dolby Atmos or Neural:X (opt-in)

- Package version: \`${bc250_atmos_pkgver}-${bc250_atmos_pkgrel}\`
- A 7.1.4 output for all programs. It plays as Dolby Atmos, which needs two
  files from your own copy of Dolby Access (not included), or through a
  receiver's DTS Neural:X, which needs nothing extra.
- Does nothing until you run \`bc250-atmos on\`; \`bc250-atmos off\` goes back.
  Read \`/usr/share/doc/bc250-atmos/README.md\` first.
- Not part of \`linux-cachyos-bc250-meta\`:
  \`sudo pacman -S bc250-atmos\`.

## BC-250 VCN firmware (parked)

- Package version: \`${bc250_vcn_fw_pkgver}-${bc250_vcn_fw_pkgrel}\`
- The firmware file \`amdgpu/ps5_vcn.bin\` for the BC-250's video block (VCN 2.0).
  No shipped kernel uses it: the VCN kernel patch freezes the BC-250 (the block
  never answers its first register read) and is parked in the repository, unapplied.
  The package stays available for anyone who wants to continue that work.
  Read \`/usr/share/doc/bc250-vcn-fw/README.md\` for where the file comes from.
- Not part of \`linux-cachyos-bc250-meta\`; you do not need it.
${pytorch_section}
${q36_section}
${gamescope_section}

## aic8800d80-dkms -- removed

- This repository no longer builds the AIC8800D80 USB WiFi driver: upstream
  merged our Linux 7.3 fix ([shenmintao/aic8800d80#91](https://github.com/shenmintao/aic8800d80/pull/91))
  on 2026-09-24, and the AUR \`aic8800d80-dkms\` package builds from upstream
  \`main\`, so it is now correct on every kernel here. Ours has been removed from
  the repository database.
- If you installed ours, \`pacman -Syu\` will not replace it: it is no longer in
  this repository's database, so pacman treats it as foreign, and AUR helpers
  will not downgrade it to the AUR's lower release number. Swap it once by
  building the AUR package and installing it in one transaction, which keeps a
  driver present throughout: \`git clone https://aur.archlinux.org/aic8800d80-dkms.git
  && cd aic8800d80-dkms && makepkg -si\`. DKMS rebuilds the modules for every
  installed kernel that has its headers package.

## protonge-latest-bc250 (opt-in)

- Package version: \`${protonge_pkgver}-${protonge_pkgrel}\` (\`${protonge_ge_tag}\`)
- GE-Proton, installed system-wide as a Steam compatibility tool with everything
  FSR 4.1.1 needs on this hardware already pinned inside it: the AMD provider,
  OptiScaler \`${protonge_optiscaler}\`, OptiPatcher, fakenvapi
  \`${protonge_fakenvapi}\` and a known-good OptiScaler configuration. Nothing is
  downloaded when a game starts, and every artifact is SHA256-verified before it
  reaches a prefix.
- [fakenvapi](https://github.com/optiscaler/fakenvapi) is bundled and always
  active, with no variable to enable it: it stands in for \`nvapi64.dll\` so
  OptiScaler can reach AntiLag 2, Vulkan AntiLag+, XeLL or LatencyFlex in games
  that would otherwise require NVIDIA Reflex. It is tracked live rather than
  pinned, so a new upstream release rebuilds this package.
- Installs alongside the distro's own Proton packages rather than replacing them.
  It appears in Steam as **GE-Proton ${protonge_ge_tag#GE-Proton} (BC-250)**;
  pick it per game under Properties -> Compatibility, or as the global default.
- Needs the \`vulkan-radeon\` package from this repository: the FSR4 support the
  provider calls into lives in our patched RADV, not in stock Mesa.
- A game you have not set up yet starts with **No upscaling**; the menu at its launch turns FSR4 and
  OptiScaler on. \`PROTON_FSR4_UPGRADE=0 %command%\` turns them off for one game, and
  \`BC250_FSR4_DEBUG=1 %command%\` adds the OptiScaler watermark plus logging.
- **New: FreeFG [1.4.0](https://github.com/daniel-h-0/freefg/releases/tag/v1.4.0)** (its OptiScaler
  build \`bc250-4d0c0b9-r1\`, on the OptiScaler nightly of 2026-11-11) and HelixSR 3.3.0 rebuilt from
  its 2026-11-12 archive. HLX DLSS Preset K now gets the game's input type as Model E does; in the
  OptiScaler overlay it is called \`hlx-dlss-k\` now (FreeFG's name), and a game set to Preset K keeps
  it. Not yet tested on a BC-250.
- **New: No upscaling is where a new game starts, and the menu can stay away.**
  \`PROTON_OPTISCALER_MENU=0 %command%\` now skips the menu for that game and starts it with its
  current choice (it used to do nothing). For every game, \`~/.config/bc250-fsr4/settings\` takes
  \`menu = 0\` (no menu unless a game asks with \`PROTON_OPTISCALER_MENU=1\`) and
  \`default = <name>\` (what a new game starts with: \`off\`, or an upscaler such as
  \`freefg-hlxfsr4\`). Games you already play keep their choice. The menu lists No upscaling first,
  then FreeFG + HLX FSR 4, FreeFG + HLX DLSS (DLSS Model E or DLSS Preset K), FreeFG + HLX FSR 4 Full
  and FreeFG + FSR 4 RC12.
- **New: HelixSR [3.3.0](https://github.com/lonewolf0622/HelixSR/releases/tag/v3.3.0)** with HelixSR
  Scaler 2.3.0. HLX FSR 4 Full's network kernels are about 2.5% faster on a BC-250 and a game with a
  10-bit (R10G10B10A2) output no longer gets a black image; Preset K writes crash diagnostics to its
  log.
- **New: every upscaler in one package, picked in the OptiScaler overlay.** HLX FSR 4, HLX DLSS
  (DLSS Model E and DLSS Preset K), FSR 4 RC12 and HLX FSR 4 Full are all in every game now: pick one
  in the overlay (Insert, the Upscalers list, *Save Settings*) and the menu shows that one at the
  next launch. Picking another upscaler in the menu changes only that, so your other OptiScaler
  settings stay. The menu has one HLX DLSS row with a DLSS Model E / DLSS Preset K choice; the
  overlay lists Model E as \`hlx-dlss\` and Preset K as \`HLX DLSS Preset K\`. A game moves over on its
  next launch with the upscaler it had; its \`OptiScaler.ini\` starts fresh that one time. Launch
  options such as \`PROTON_USE_OPTISCALER=freefg-hlxdlss\` still pick their upscaler every launch.
- **Back by popular request: FreeFG + HLX DLSS Preset K and FreeFG + HLX FSR 4 Full.** Both in the
  menu again. HLX FSR 4 Full is now installed the way HelixSR's own setup does it, as an OptiScaler
  custom upscaler next to HLX FSR 4 (the earlier package put it in HLX FSR 4's place, and one game
  showed a black image there); HLX FSR 4 stays selectable in OptiScaler's overlay. Preset K is sharper
  than Model E but can sparkle on foliage; turn the Steam overlay off for a game that freezes at
  startup with it. AMD's FSR fallback beside HLX FSR 4 is FSR 4.1.2 again, as HelixSR ships it.
- **Fixed: FreeFG + HLX FSR 4 Full no longer shows a black image** in games with a 10-bit output, such
  as Ghost of Tsushima (HelixSR 3.3.0 has the fix).
- **Fixed: the first launch after an update keeps the chosen upscaler.** When an update changed the
  files of the variant a game uses, that first launch quietly ran on OptiScaler's default (FreeFG +
  HLX FSR 4 Full started as plain HLX FSR 4) and only the next launch was right.
- **New: a box for the game's own DLSS frame generation.** Ticking it sets frame generation to take
  its input from the game's DLSS FG (\`FrameGen.FGInput=dlssg\`) and turns GPU spoofing and frame
  generation on with it; then turn DLSS Frame Generation on in the game.
- **Changed: three upscalers, all with FreeFG.** The menu now offers **FreeFG + HLX FSR 4** (the
  default), **FreeFG + HLX DLSS** (HLX DLSS Model E) and **FreeFG + FSR4 RC12**, and No upscaling. Gone:
  HelixSR Scaler, HLX FSR 4 Full and HLX DLSS Preset K (Preset K showed artifacts and ghosting, Full a
  black image on a BC-250), and the stock OptiScaler nightly's variants (\`fsr412f\`, \`fsr411f\`,
  \`signed\`, \`fsr411b\`, \`fsr411rc9\`, \`fsr411rc10\`, \`optiscaler\`, HLX FSR 4 or Preset K alone). The
  nightly returns, in place of FreeFG's own OptiScaler build, once it has merged FreeFG's changes. Old
  names keep working as launch options and saved menu choices: the HLX FSR 4 ones select FreeFG + HLX
  FSR 4, the HelixSR Scaler and Preset K ones FreeFG + HLX DLSS, the bridges FreeFG + FSR4 RC12. A game
  on a variant that is gone starts fresh once (its old files and \`OptiScaler.ini\` are removed).
  Frame generation still starts off. The OptiScaler files around FreeFG's build are now the nightly
  FreeFG pins (20261025), and **MFG Unlocker 1.7.0** replaces 1.6.0 in every variant.
- **New: HelixSR [3.2.1](https://github.com/lonewolf0622/HelixSR/releases/tag/v3.2.1) and HelixSR
  Scaler 2.2.0** (a pre-release). HLX FSR 4 no longer ends a game under Proton 11.0 on a BC-250 and starts
  with its safer shader set; HLX DLSS picks the faster of its two decoders at startup (newer Proton
  versions). HelixSR Scaler 2.2.0 adds **HLX DLSS Preset K** (its DLSS Upscaler list) and **HLX FSR 4
  Full** (its upscaler list), both sharper and slower; Preset K can freeze a game at startup with the
  Steam overlay on. HLX DLSS's Ultra Performance now runs at the display size by default.
- **New, for testing: FreeFG + HLX FSR 4 Full, FreeFG + HLX DLSS K, HLX DLSS K** (in the menu, marked
  test; \`PROTON_USE_OPTISCALER=freefg-hlxfsr4full\`, \`freefg-hlxdlssk\`, \`hlxdlssk\`). Not yet
  tested on a BC-250.
- **Changed: OptiScaler nightly 20261105** for the stock variants (FSR4 RC12, HLX FSR 4 alone and the
  others), which brings custom upscaler folders and FidelityFX SDK 2.4's runtime. FreeFG and HelixSR
  Scaler keep the FidelityFX runtime they were made with.
- **New: FreeFG + HLX DLSS** (\`PROTON_USE_OPTISCALER=freefg-hlxdlss\`, also in the menu): FreeFG's
  frame generation with HelixSR 3.2.0's HLX DLSS as the Direct3D 12 upscaler, set up as FreeFG's own
  installer does for HLX DLSS. Direct3D 11 and Vulkan games keep FSR4 RC12. Not yet tested on a BC-250.
  The old name \`freefg-helixsr\` (and a menu choice saved with it) now selects this instead of
  FreeFG + HLX FSR 4.
- **New: FreeFG [1.3.0](https://github.com/daniel-h-0/freefg/releases/tag/v1.3.0).** Its OptiScaler
  build (fork tag \`bc250-ba0dedb\`) keeps GTA V Enhanced's Social Club overlay out of frame
  generation, which crashed FreeFG at startup there, keeps frame generation on in minimized windows,
  and adds \`[BC250] RequireArgument\` (off unless set). FreeFG's shaders are unchanged; its wrapper and
  pacing layer are updated.
- **New: 3× and 4× frame generation in FreeFG**, with [MFG Unlocker](https://github.com/dashdogy/MFG-Unlocker)
  1.6.0 by dashdogy (MIT), loaded as an OptiScaler plugin in both FreeFG variants. With frame
  generation on, OptiScaler's overlay offers 3× and 4× as the XeFG multiplier; 2× stays the default,
  and a multiplier you save there now survives the next launch.
- **New: HLX FSR 4 alone** (\`PROTON_USE_OPTISCALER=hlxfsr4\`, and in the menu): HelixSR 3.2.0's HLX
  FSR 4 on the stock OptiScaler nightly, without FreeFG, as FSR4 RC12 is the RC12 bridge alone. AMD's
  own FSR sits beside it as the fallback. A user's request.
- **Changed: frame generation starts off, in every upscaler.** The menu's box is now **Enable frame
  generation**. A new game (or one switched to another upscaler) gets \`FrameGen.Enabled=false\` in its
  \`OptiScaler.ini\`, FreeFG and HelixSR Scaler included, which started with it on before. The generator
  is already wired, so ticking the box, or the overlay's Frame Gen mode plus *Save Settings*, turns it on,
  and the box shows the game's own setting at the next launch. Games that already have an answer in
  their ini keep it.
- **New: FreeFG [1.1.6](https://github.com/daniel-h-0/freefg/releases/tag/v1.1.6).** Its OptiScaler
  build (fork tag \`bc250-25db192\`) merges OptiScaler's October 29 nightly and recognises HLX FSR 4,
  leaving HLX's own exposure handling in place where the previous build replaced it. FreeFG's frame
  generation, shaders and layer are unchanged. FreeFG + HLX FSR 4 now ships AMD's FidelityFX DLL
  beside HLX FSR 4 as its fallback for what HLX does not cover, as HelixSR Scaler and FreeFG do.
- **New: per-game presets.** On a game's first start the launcher applies known-good OptiScaler
  settings for it from a database rebuilt every night from the OptiScaler wiki and FreeFG's BC-250
  recipes (the \`bc250-game-presets\` release). The menu offers **Force apply known settings** when
  the game is in it; \`BC250_GAME_PRESET=0 %command%\` turns presets off. See the README's
  "Game presets".
- **Changed: the default is now FreeFG + HLX FSR 4** (\`PROTON_USE_OPTISCALER=freefg-hlxfsr4\`):
  FreeFG's frame generation with HelixSR 3.2.0's HLX FSR 4 as the upscaler, which in testing looked
  as good as HelixSR 2.0.0 and is HelixSR's recommended FSR 3.1 drop-in. HelixSR 2.0.0 has left the
  packages, and with it **FreeFG + HelixSR** and \`helixsr-ffx\`. Those names keep working:
  \`freefg-helixsr\` (and a menu choice saved with it) now selects FreeFG + HLX FSR 4, and
  \`helixsr-ffx\` HelixSR Scaler. A game that ran FreeFG + HelixSR starts fresh once: its HelixSR 2.0
  files and its \`OptiScaler.ini\` are removed on the next launch, so OptiScaler overlay settings saved
  for it are reset.
- **New: HelixSR 3.2.0 and FreeFG 1.1.5.** [HelixSR 3.2.0](https://github.com/lonewolf0622/HelixSR/releases/tag/v3.2.0)
  (a pre-release) builds HLX FSR 4 from AMD's FSR SDK 2.4.0 (FSR 4.1.2, MIT) instead of
  AMD's driver file, and AMD's own FSR in the Scaler's list is now FSR 4.1.2; the Scaler
  stays 2.1.0. [FreeFG 1.1.5](https://github.com/daniel-h-0/freefg/releases/tag/v1.1.5)
  makes generated-frame scaling cheaper (+1.5% fps in its author's Cyberpunk test) and fixes
  two history/restore issues.
- **HelixSR 3.1 and FreeFG 1.1.4.** The menu's \`HelixSR Scaler\` is
  [HelixSR Scaler 2.1.0 with HelixSR 3.x](https://github.com/lonewolf0622/HelixSR/releases/tag/v3.2.0)
  (by lonewolf0622): it now starts on HLX FSR 4, AMD's FSR 4 network on HelixSR's
  faster pipeline, with OptiScaler's FSR frame generation on (1.15 ms from 720p to
  1080p in Shadow of the Tomb Raider, about 250 fps in its menu). HLX DLSS (pick DLSS
  in the game; DirectX 12, 11 and Vulkan) is one pick away in its Insert menu, and the
  choice sticks. HelixSR 3.x has no frame generation of its own; the menu's box turns
  OptiScaler's off.
  New menu entry **FreeFG + HLX FSR 4** (\`PROTON_USE_OPTISCALER=freefg-hlxfsr4\`):
  FreeFG's frame generation with HLX FSR 4 as the upscaler, 1.17 ms from 720p to
  1080p in Shadow of the Tomb Raider on a BC-250. All FreeFG entries move to
  [FreeFG 1.1.5](https://github.com/daniel-h-0/freefg/releases/tag/v1.1.5) (optional
  generated-frame scaling, off by default). HLX FSR 4's shaders come from AMD's FSR SDK (MIT); HLX DLSS's
  network is built from NVIDIA's DLSS DLL and per HelixSR's author remains NVIDIA's.
- **New, opt-in: FreeFG** ([1.1.5](https://github.com/daniel-h-0/freefg/releases/tag/v1.1.5), by
  daniel-h-0) with \`PROTON_USE_OPTISCALER=freefg %command%\`. Intel's XeSS frame generation at 2×,
  with part of its GPU work run by FreeFG's own shaders (faster on the BC-250, same pixels where
  compared) and a Vulkan layer that paces the frames for VRR under gamescope. Upscaling is FSR4
  (RC12). Frame generation is on with OptiFG as its input; a game with DLSS or FSR frame generation
  can use that instead with \`BC250_OPTISCALER_EXTRA="FrameGen.FGInput=dlssg"\`. DirectX 12 only,
  experimental (FreeFG's files were qualified in menus and benchmarks, not in play); report FreeFG
  problems to FreeFG. \`PROTON_USE_OPTISCALER=freefg-hlxfsr4\`, the default, is the same with HLX
  FSR 4 as the upscaler instead of FSR4 RC12, which costs less GPU time per frame on the BC-250.
- Switching \`PROTON_USE_OPTISCALER\` now removes the previous choice's leftover files from the
  prefix (its settings files and logs included), so two variants never mix.

\`\`\`bash
sudo pacman -S protonge-latest-bc250
\`\`\`

## proton-cachyos-native-bc250 (opt-in)

- Package version: \`${proton_native_pkgver}-${proton_native_pkgrel}\`
- CachyOS's own Proton, rebuilt for Zen 2 (\`-march=x86-64-v3 -mtune=znver2\`) with
  the same pinned FSR4 payload as \`protonge-latest-bc250\`: the AMD provider,
  OptiScaler \`${proton_native_optiscaler}\`, OptiPatcher, fakenvapi
  \`${proton_native_fakenvapi}\` and a known-good OptiScaler configuration, all
  verified by SHA256 before they reach a prefix.
- [fakenvapi](https://github.com/optiscaler/fakenvapi) is bundled and always
  active, with no variable to enable it, and tracked live rather than pinned —
  see the GE package above for what it does.
- Installs **alongside** the official \`proton-cachyos-native\`, not over it:
  \`provides\` and \`replaces\` are cleared, and every installed path plus the
  Steam-internal tool name is derived from the package name. Both appear in
  Steam; this one as **proton-cachyos-… (native, BC-250)**.
- **Fixed: it is listed in Steam again.** CachyOS's 11.0-20261014 native build marks
  the tool \`unlisted\`, which hides it from Steam's compatibility list; this package
  removes that line. Per-game choices are keyed on the tool name, which did not change.
- Needs the \`vulkan-radeon\` package from this repository.
- Same launch options as the GE package: \`PROTON_FSR4_UPGRADE=0 %command%\` to
  turn FSR4 off for one game, \`BC250_FSR4_DEBUG=1 %command%\` for the watermark
  and logs, and the same upscaler choice described above.

\`\`\`bash
sudo pacman -S proton-cachyos-native-bc250
\`\`\`

${slr_section}

## linux-cachyos-bc250-meta

- Package version: \`${linux_cachyos_bc250_meta_pkgver}-${linux_cachyos_bc250_meta_pkgrel}\`
- Pure metapackage, no files of its own: installing it pulls in \`linux-cachyos-bc250\`, \`linux-cachyos-bc250-headers\`, \`bc250-dual-audio\`, \`bc250-cec\`, \`bc250-fixes\` and all three FSR4 Proton packages (\`proton-cachyos-native-bc250\`, \`proton-cachyos-slr-bc250\`, \`protonge-latest-bc250\`) together. \`bc250-paccache-cleanup\` is deliberately not included.
- The three Proton packages are alternatives, not complements: the same pinned FSR4 payload over a different Proton. Having all three costs roughly 4.5 GB and puts three entries in Steam's compatibility list, so install them individually instead if you would rather pick one.
- Future BC-250 extras (for example a VCN unlock, once that lands) get added to this package's dependency list rather than requiring a new manual install step: once you have this package installed, \`sudo pacman -Syu\` picks up new extras automatically the next time this package's version is bumped for that.

\`\`\`bash
sudo pacman -S linux-cachyos-bc250-meta
\`\`\`
EOF_NOTES

printf 'BC-250 kernels — stable %s, RC %s, BORE %s' \
    "$stable_pkgver" "$rc_pkgver" "$bore_pkgver" > release-title.txt

# SHA256SUMS is regenerated by update-repo-db.sh, but the aggregate files
# written above (build-info.env, RELEASE_NOTES.md, release-title.txt) came after
# it, so refresh it once more to cover them.
"${ROOT_DIR}/scripts/update-repo-db.sh" >/dev/null

printf '==> Final repository contains %d packages\n' "${#packages[@]}"
printf '    stable kernel: %s-%s\n' "$stable_pkgver" "$stable_pkgrel"
printf '    RC kernel:     %s-%s\n' "$rc_pkgver" "$rc_pkgrel"
printf '    BORE kernel:   %s-%s\n' "$bore_pkgver" "$bore_pkgrel"
printf '    mesa:          %s-%s\n' "$mesa_pkgver" "$mesa_pkgrel"
printf '    lib32-mesa:    %s-%s\n' "$lib32_pkgver" "$lib32_pkgrel"
printf '    mesa-git:      %s-%s (64-bit + lib32)\n' "$mesa_git_pkgver" "$mesa_git_pkgrel"
printf '    bc250-dual-audio: %s-%s\n' "$bc250_dual_audio_pkgver" "$bc250_dual_audio_pkgrel"
printf '    bc250-cec: %s-%s\n' "$bc250_cec_pkgver" "$bc250_cec_pkgrel"
printf '    bc250-paccache-cleanup: %s-%s\n' "$bc250_paccache_cleanup_pkgver" "$bc250_paccache_cleanup_pkgrel"
printf '    bc250-fixes: %s-%s\n' "$bc250_fixes_pkgver" "$bc250_fixes_pkgrel"
printf '    bc250-ch7218-fw: %s-%s\n' "$bc250_ch7218_fw_pkgver" "$bc250_ch7218_fw_pkgrel"
printf '    bc250-atmos: %s-%s\n' "$bc250_atmos_pkgver" "$bc250_atmos_pkgrel"
printf '    bc250-vcn-fw: %s-%s\n' "$bc250_vcn_fw_pkgver" "$bc250_vcn_fw_pkgrel"
[[ "$pytorch_present" != true ]] || printf '    bc250-pytorch: %s-%s\n' "$pytorch_pkgver" "$pytorch_pkgrel"
[[ "$q36_present" != true ]] || printf '    q36-git: %s-%s\n' "$q36_pkgver" "$q36_pkgrel"
[[ "$gamescope_present" != true ]] || printf '    gamescope: %s, lib32-gamescope: %s\n' "$gamescope_version" "$lib32_gamescope_version"
printf '    linux-cachyos-bc250-meta: %s-%s\n' "$linux_cachyos_bc250_meta_pkgver" "$linux_cachyos_bc250_meta_pkgrel"
printf '    protonge-latest-bc250: %s-%s (%s, OptiScaler %s)\n' \
    "$protonge_pkgver" "$protonge_pkgrel" "$protonge_ge_tag" "$protonge_optiscaler"
printf '    proton-cachyos-native-bc250: %s-%s (OptiScaler %s)\n' \
    "$proton_native_pkgver" "$proton_native_pkgrel" "$proton_native_optiscaler"
