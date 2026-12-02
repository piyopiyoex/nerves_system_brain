#!/usr/bin/env bash
# Build an experimental PW-SH6 boot bundle for provisioning a separate SD card.
set -euo pipefail

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
LINUX_REV=a9f534c7f53e7ee6bb2cb3581fd471cc964f1601
LINUX_SHA256=1ae58f8a9ffa7f818455f7ea6d381b2305e617f4a81a0b98f89bcea31b820198
CROSS_COMPILE=${CROSS_COMPILE:-"$REPO_ROOT/o/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-"}
USB0=/ahb@80080000/usb@80080000

if [[ $# -ne 1 ]]; then
    printf 'Usage: %s NEW_OUTPUT_DIR\n' "$0" >&2
    exit 2
fi

OUTPUT_DIR=$1
if [[ -e "$OUTPUT_DIR" || -L "$OUTPUT_DIR" ]]; then
    printf 'error: use a new output directory: %s\n' "$OUTPUT_DIR" >&2
    exit 1
fi

if [[ $("${CROSS_COMPILE}gcc" -dumpfullversion) != 14.3.0 ||
      $("${CROSS_COMPILE}gcc" -dumpmachine) != arm-buildroot-linux-gnueabi ]]; then
    printf 'error: use the Buildroot Bootlin ARMv5 GCC 14.3.0 toolchain\n' >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

archive=${BRAIN_KERNEL_ARCHIVE:-"$work/linux.tar.gz"}
if [[ -z ${BRAIN_KERNEL_ARCHIVE:-} ]]; then
    curl --fail --location --retry 3 --output "$archive" \
        "https://codeload.github.com/brain-hackers/linux-brain/tar.gz/$LINUX_REV"
fi
actual_sha=$(sha256sum < "$archive")
if [[ ${actual_sha%% *} != "$LINUX_SHA256" ]]; then
    printf 'error: Linux source archive checksum mismatch\n' >&2
    exit 1
fi

src=$work/linux
mkdir "$src"
tar --extract --gzip --file "$archive" --directory "$src" --strip-components=1
for patch in "$REPO_ROOT"/boot/patches/*.patch; do
    (cd "$src" && git apply "$patch")
done

export KBUILD_BUILD_TIMESTAMP="2026-03-24 17:56:59 UTC"
export KBUILD_BUILD_USER=brain
export KBUILD_BUILD_HOST=build
export KBUILD_BUILD_VERSION=1
kernel_make=(make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE")
"${kernel_make[@]}" brain_defconfig
"$src/scripts/config" --file "$src/.config" --enable SND_SOC_MXS_BU26154 \
    --enable BT --enable BT_BREDR --enable BT_LE \
    --enable BT_HCIBTUSB --enable BT_HCIBTUSB_RTL \
    --set-str LOCALVERSION -pwsh6-port --disable LOCALVERSION_AUTO
"${kernel_make[@]}" olddefconfig
for option in SND_SOC_MXS_BU26154 BT BT_BREDR BT_LE BT_HCIBTUSB BT_HCIBTUSB_RTL BT_RTL; do
    if ! grep -qx "CONFIG_${option}=y" "$src/.config"; then
        printf 'error: required kernel option CONFIG_%s is not built in\n' "$option" >&2
        exit 1
    fi
done
"${kernel_make[@]}" -j "${BRAIN_KERNEL_JOBS:-$(nproc)}" zImage imx28-pwsh6.dtb

"$REPO_ROOT/scripts/fetch_boot_assets.sh" "$work/release"
bundle=$work/bundle
mkdir "$bundle"
install -m 0644 "$work/release/edsh6exe.bin" "$src/arch/arm/boot/zImage" \
    "$src/arch/arm/boot/dts/imx28-pwsh6.dtb" "$bundle/"
host_dtb=$bundle/imx28-pwsh6.dtb
ncm_dtb=$bundle/imx28-pwsh6-peripheral.dtb
if [[ $(fdtget "$host_dtb" "$USB0" dr_mode) != host ]]; then
    printf 'error: unexpected USB0 mode in the compiled PW-SH6 DTB\n' >&2
    exit 1
fi
cp "$host_dtb" "$ncm_dtb"
fdtput -t s "$ncm_dtb" "$USB0" dr_mode peripheral

mkdir -- "$OUTPUT_DIR"
install -m 0644 "$bundle"/* "$OUTPUT_DIR/"
printf 'Built experimental PW-SH6 boot bundle in %s\n' "$OUTPUT_DIR"
