#!/usr/bin/env bash
# Build an isolated PW-SH6 boot bundle with an experimental U-Boot variant.
set -euo pipefail

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
UBOOT_REV=e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6
UBOOT_SHA256=f54d7aba5db1d1a41b4c607643f302e9f902699129f68b02c9048d31f036ce46
ZIMAGE_SHA256=313ca53e692afdc1774841bd3d5dcdb334d8e2cba8c0312af0bda33581672092
HOST_DTB_SHA256=c45cc5cccd9047f00283aca3e276bedd0f3468f10f55a766dcad20abff0a2df0
NCM_DTB_SHA256=52e1f9ae546a0c6d582a8f3864396c9b273c5cd55aef6236a0a0720de630b48d
UBOOT_URL="https://codeload.github.com/brain-hackers/u-boot-brain/tar.gz/$UBOOT_REV"
UBOOT_SLOT_SIZE=0x7a000

usage()
{
    printf 'Usage: %s VARIANT NEW_OUTPUT_DIR\n' "$0" >&2
    printf 'Variants: early-wdog, sd-first, reliable-boot\n' >&2
    exit 2
}

if [[ $# -ne 2 ]]; then
    usage
fi

VARIANT=$1
OUTPUT_DIR=$2
case "$VARIANT" in
    early-wdog)
        patches=(
            "$REPO_ROOT/boot/uboot-patches/0001-pwsh6-early-wdog.patch"
        )
        ;;
    sd-first)
        patches=(
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0004-brain-preboot-marks-oneshot.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0005-brain-noemmc-oneshot.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0006-sharp-quiesce-graceful-oneshot.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0007-brain-reliable-boot-always-on.patch"
        )
        ;;
    reliable-boot)
        patches=(
            "$REPO_ROOT/boot/uboot-patches/0001-pwsh6-early-wdog.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0004-brain-preboot-marks-oneshot.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0005-brain-noemmc-oneshot.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0006-sharp-quiesce-graceful-oneshot.patch"
            "$REPO_ROOT/boot/uboot-patches/reliable-boot/0007-brain-reliable-boot-always-on.patch"
        )
        ;;
    *)
        usage
        ;;
esac

case "$OUTPUT_DIR" in
    /*) ;;
    *) OUTPUT_DIR="$REPO_ROOT/$OUTPUT_DIR" ;;
esac
parent=$(dirname -- "$OUTPUT_DIR")
mkdir -p -- "$parent"
parent=$(cd -- "$parent" && pwd -P)
OUTPUT_DIR="$parent/$(basename -- "$OUTPUT_DIR")"
if [[ -e "$OUTPUT_DIR" || -L "$OUTPUT_DIR" ]]; then
    printf 'error: use a new output directory: %s\n' "$OUTPUT_DIR" >&2
    exit 1
fi
case "$OUTPUT_DIR/" in
    "$REPO_ROOT/boot/"*)
        printf 'error: experimental output must stay outside the tracked boot directory\n' >&2
        exit 1
        ;;
esac

if [[ -z ${CROSS_COMPILE:-} ]]; then
    printf 'error: set CROSS_COMPILE to the Bootlin ARMv5 GCC 14.3.0 prefix\n' >&2
    exit 1
fi
if [[ $("${CROSS_COMPILE}gcc" -dumpfullversion) != 14.3.0 ||
      $("${CROSS_COMPILE}gcc" -dumpmachine) != arm-buildroot-linux-gnueabi ]]; then
    printf 'error: use the Buildroot Bootlin ARMv5 GCC 14.3.0 toolchain\n' >&2
    exit 1
fi

stage=$(mktemp -d "$parent/.brain-boot.XXXXXX")
work=$(mktemp -d)
trap 'rm -rf -- "$stage" "$work"' EXIT

archive=${BRAIN_UBOOT_ARCHIVE:-"$work/u-boot-brain.tar.gz"}
if [[ -z ${BRAIN_UBOOT_ARCHIVE:-} ]]; then
    curl --fail --location --retry 3 --output "$archive" "$UBOOT_URL"
fi
actual_sha=$(sha256sum < "$archive")
if [[ ${actual_sha%% *} != "$UBOOT_SHA256" ]]; then
    printf 'error: U-Boot source archive checksum mismatch\n' >&2
    exit 1
fi

uboot=$work/u-boot
mkdir "$uboot"
tar --extract --gzip --file "$archive" --directory "$uboot" --strip-components=1
for patch in "${patches[@]}"; do
    (cd "$uboot" && git apply --check "$patch" && git apply "$patch")
done

export KBUILD_BUILD_TIMESTAMP="2026-03-24 17:56:59 UTC"
export KBUILD_BUILD_USER=brain
export KBUILD_BUILD_HOST=build
export SOURCE_DATE_EPOCH=1774375019
make -C "$uboot" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" pwsh6_defconfig
if ! grep -qx 'CONFIG_ENV_SIZE=0x4000' "$uboot/.config"; then
    printf 'error: PW-SH6 U-Boot environment must remain 16 KiB for one-shot state\n' >&2
    exit 1
fi
make -C "$uboot" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" \
    -j "${BRAIN_UBOOT_JOBS:-$(nproc)}" u-boot.bin
for command_string in \
    'env export [-t | -b | -c]' \
    'env import [-d] [-t [-r] | -b | -c]' \
    'mmc write addr blk# cnt'; do
    if ! strings "$uboot/u-boot.bin" | grep -F "$command_string" >/dev/null; then
        printf 'error: required A/B boot command missing from U-Boot: %s\n' "$command_string" >&2
        exit 1
    fi
done

bundle=$work/bundle
mkdir -p -- "$bundle"
if [[ -n ${BRAIN_BOOT_ASSET_DIR:-} ]]; then
    for asset in zImage imx28-pwsh6.dtb imx28-pwsh6-peripheral.dtb; do
        if [[ ! -s "$BRAIN_BOOT_ASSET_DIR/$asset" ]]; then
            printf 'error: fixed boot asset is missing: %s/%s\n' "$BRAIN_BOOT_ASSET_DIR" "$asset" >&2
            exit 1
        fi
        install -m 0644 "$BRAIN_BOOT_ASSET_DIR/$asset" "$bundle/$asset"
    done
else
    "$SCRIPT_DIR/fetch_boot_assets.sh" "$bundle"
fi

verify_asset()
{
    local asset=$1
    local expected=$2
    local actual

    actual=$(sha256sum "$bundle/$asset" | awk '{print $1}')
    if [[ $actual != "$expected" ]]; then
        printf 'error: fixed boot asset checksum mismatch: %s\n' "$asset" >&2
        exit 1
    fi
}

verify_asset zImage "$ZIMAGE_SHA256"
verify_asset imx28-pwsh6.dtb "$HOST_DTB_SHA256"
verify_asset imx28-pwsh6-peripheral.dtb "$NCM_DTB_SHA256"

"$SCRIPT_DIR/package_edsh6exe.sh" "$uboot/u-boot.bin" \
    "$bundle/edsh6exe.bin" --size "$UBOOT_SLOT_SIZE"

install -m 0644 "$bundle/edsh6exe.bin" "$stage/edsh6exe.bin"
install -m 0644 "$bundle/zImage" "$bundle/imx28-pwsh6.dtb" \
    "$bundle/imx28-pwsh6-peripheral.dtb" "$stage/"
install -m 0644 "$uboot/u-boot.bin" "$stage/u-boot.bin"
install -m 0644 "$uboot/configs/pwsh6_defconfig" "$stage/pwsh6_defconfig"
install -m 0644 "$uboot/.config" "$stage/u-boot.config"
{
    printf 'variant=%s\n' "$VARIANT"
    printf 'u-boot-revision=%s\n' "$UBOOT_REV"
    printf 'u-boot-source-sha256=%s\n' "$UBOOT_SHA256"
    printf 'pwsh6-defconfig-sha256=%s\n' "$(sha256sum "$uboot/configs/pwsh6_defconfig" | awk '{print $1}')"
    printf 'u-boot-config-sha256=%s\n' "$(sha256sum "$uboot/.config" | awk '{print $1}')"
    printf 'buildbrain-release=%s\n' "$(sed -n 's/^RELEASE_TAG=//p' "$SCRIPT_DIR/fetch_boot_assets.sh")"
    printf 'linux-source-archive-sha256=%s\n' "$(sed -n 's/^LINUX_SHA256=//p' "$SCRIPT_DIR/fetch_boot_assets.sh")"
    printf 'cross-compiler=%s\n' "$("${CROSS_COMPILE}gcc" -dumpfullversion)"
    printf 'cross-compiler-target=%s\n' "$("${CROSS_COMPILE}gcc" -dumpmachine)"
    printf 'cross-compiler-sha256=%s\n' "$(sha256sum "${CROSS_COMPILE}gcc" | awk '{print $1}')"
    printf 'cross-linker-sha256=%s\n' "$(sha256sum "${CROSS_COMPILE}ld.bfd" | awk '{print $1}')"
    printf 'source-date-epoch=%s\n' "$SOURCE_DATE_EPOCH"
    printf 'patches:\n'
    for patch in "${patches[@]}"; do
        printf '  %s %s\n' "${patch#"$REPO_ROOT/"}" "$(sha256sum "$patch" | awk '{print $1}')"
    done
    printf 'assets:\n'
    (cd "$stage" && sha256sum edsh6exe.bin zImage imx28-pwsh6.dtb \
        imx28-pwsh6-peripheral.dtb u-boot.bin pwsh6_defconfig u-boot.config)
} > "$stage/boot-manifest.txt"

mv -- "$stage" "$OUTPUT_DIR"
printf 'Built experimental %s PW-SH6 boot bundle in %s\n' "$VARIANT" "$OUTPUT_DIR"
