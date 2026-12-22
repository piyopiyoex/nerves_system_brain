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
parent=$(dirname -- "$OUTPUT_DIR")
mkdir -p -- "$parent"
parent=$(cd -- "$parent" && pwd -P)
OUTPUT_DIR="$parent/$(basename -- "$OUTPUT_DIR")"
case "$OUTPUT_DIR/" in
    "$REPO_ROOT/boot/"*)
        printf 'error: experimental output must stay outside tracked boot assets\n' >&2
        exit 1 ;;
esac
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
stage=$(mktemp -d "$parent/.brain-boot.XXXXXX")
trap 'rm -rf -- "$work" "$stage"' EXIT

cache=${BRAIN_KERNEL_CACHE:-"${XDG_CACHE_HOME:-$HOME/.cache}/nerves-system-brain"}
archive=${BRAIN_KERNEL_ARCHIVE:-"$cache/linux-$LINUX_REV.tar.gz"}
src=$work/linux
mkdir "$src"
verify_archive() {
    local actual_sha
    actual_sha=$(sha256sum < "$1")
    [[ ${actual_sha%% *} == "$LINUX_SHA256" ]]
}
if [[ -z ${BRAIN_KERNEL_ARCHIVE:-} && -n ${BRAIN_KERNEL_GIT_DIR:-} ]]; then
    # Export the pinned commit, not the mutable working tree.
    git -C "$BRAIN_KERNEL_GIT_DIR" rev-parse --verify "$LINUX_REV^{commit}" >/dev/null
    git -C "$BRAIN_KERNEL_GIT_DIR" archive "$LINUX_REV" | tar -x -C "$src"
else
    if [[ -z ${BRAIN_KERNEL_ARCHIVE:-} && ! -f "$archive" ]]; then
        mkdir -p "$cache"
        # Download into a temporary file on the same filesystem.
        partial=$(mktemp "$cache/.linux-$LINUX_REV.XXXXXX")
        trap 'rm -rf -- "$work" "$stage"; rm -f -- "$partial"' EXIT
        # codeload が一時的に HTTP 429 を返す場合があるため、数分かけて再試行する。
        curl --fail --location --retry 8 --retry-delay 15 --retry-max-time 300 \
            --retry-connrefused --output "$partial" \
            "https://codeload.github.com/brain-hackers/linux-brain/tar.gz/$LINUX_REV"
        if ! verify_archive "$partial"; then
            printf 'error: downloaded Linux source archive checksum mismatch\n' >&2
            exit 1
        fi
        mv -- "$partial" "$archive"
    fi
    if ! verify_archive "$archive"; then
        printf 'error: Linux source archive checksum mismatch: %s\n' "$archive" >&2
        exit 1
    fi
    tar --extract --gzip --file "$archive" --directory "$src" --strip-components=1
fi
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
    --enable KEYBOARD_GPIO --enable BT --enable BT_BREDR --enable BT_LE \
    --enable BT_HCIBTUSB --enable BT_HCIBTUSB_RTL --enable SUSPEND \
    --module USB_ACM --set-str LOCALVERSION -pwsh6-port --disable LOCALVERSION_AUTO
"${kernel_make[@]}" olddefconfig
for option in SND_SOC_MXS_BU26154 KEYBOARD_GPIO BT BT_BREDR BT_LE BT_HCIBTUSB BT_HCIBTUSB_RTL BT_RTL; do
    if ! grep -qx "CONFIG_${option}=y" "$src/.config"; then
        printf 'error: required kernel option CONFIG_%s is not built in\n' "$option" >&2
        exit 1
    fi
done
if ! grep -qx 'CONFIG_SUSPEND=y' "$src/.config"; then
    printf 'error: CONFIG_SUSPEND must be enabled for STR resume support\n' >&2
    exit 1
fi
if ! grep -qx 'CONFIG_USB_ACM=m' "$src/.config"; then
    printf 'error: CONFIG_USB_ACM must be built as a module\n' >&2
    exit 1
fi
"${kernel_make[@]}" -j "${BRAIN_KERNEL_JOBS:-$(nproc)}" zImage imx28-pwsh6.dtb modules
cdc_acm_module=$src/drivers/usb/class/cdc-acm.ko
if [[ ! -s "$cdc_acm_module" ]]; then
    printf 'error: cdc-acm.ko was not built\n' >&2
    exit 1
fi

# Build the CP2112 I2C bridge driver as an external module. The kernel config
# omits HIDRAW and GPIOLIB_IRQCHIP, so use the small compatibility patch before
# building this module against the exact kernel tree and Module.symvers.
hid_module_src=$work/hid-cp2112
mkdir "$hid_module_src"
install -m 0644 "$src/drivers/hid/hid-cp2112.c" "$src/drivers/hid/hid-ids.h" \
    "$REPO_ROOT/examples/hello_kiosk/src/hid_cp2112/Kbuild" "$hid_module_src/"
(cd "$hid_module_src" && patch --batch --forward -p0 \
    < "$REPO_ROOT/examples/hello_kiosk/src/hid_cp2112/brain.patch")
"${kernel_make[@]}" M="$hid_module_src" modules
hid_cp2112_module=$hid_module_src/hid-cp2112.ko
if [[ ! -s "$hid_cp2112_module" ]]; then
    printf 'error: hid-cp2112.ko was not built\n' >&2
    exit 1
fi
cdc_vermagic=$(modinfo -F vermagic "$cdc_acm_module")
hid_vermagic=$(modinfo -F vermagic "$hid_cp2112_module")
if [[ "$cdc_vermagic" != "$hid_vermagic" ]]; then
    printf 'error: kernel module vermagic differs (%s vs %s)\n' \
        "$cdc_vermagic" "$hid_vermagic" >&2
    exit 1
fi

# この kernel の header と symbol に対して復帰 module を構築する。
str_module_src=$work/strres
mkdir "$str_module_src"
install -m 0644 "$REPO_ROOT/examples/hello_kiosk/src/str/Kbuild" \
    "$REPO_ROOT/examples/hello_kiosk/src/str/strres_main.c" \
    "$REPO_ROOT/examples/hello_kiosk/src/str/strres_asm.S" \
    "$REPO_ROOT/examples/hello_kiosk/src/str/strres_soc.c" \
    "$REPO_ROOT/examples/hello_kiosk/src/str/strres_soc.h" "$str_module_src/"
"${kernel_make[@]}" M="$str_module_src" modules
str_module=$str_module_src/strres.ko
if [[ ! -s "$str_module" ]]; then
    printf 'error: strres.ko was not built\n' >&2
    exit 1
fi
str_vermagic=$(modinfo -F vermagic "$str_module")
if [[ "$str_vermagic" != "$cdc_vermagic" ]]; then
    printf 'error: STR module vermagic differs (%s vs %s)\n' \
        "$str_vermagic" "$cdc_vermagic" >&2
    exit 1
fi

mkdir "$work/release"
# Reuse the repository's checksum-verified stock release files when present.
# The fetcher will verify their hashes and request the release only if this
# local set is incomplete or differs from the pinned release.
for asset in edsh6exe.bin zImage imx28-pwsh6.dtb imx28-pwsh6-peripheral.dtb; do
    if [[ -s "$REPO_ROOT/boot/$asset" ]]; then
        install -m 0644 "$REPO_ROOT/boot/$asset" "$work/release/$asset"
    fi
done
"$REPO_ROOT/tools/fetch_boot_assets.sh" "$work/release"
bundle=$work/bundle
mkdir "$bundle"
install -m 0644 "$work/release/edsh6exe.bin" "$src/arch/arm/boot/zImage" \
    "$src/arch/arm/boot/dts/imx28-pwsh6.dtb" "$bundle/"
host_dtb=$bundle/imx28-pwsh6.dtb
ncm_dtb=$bundle/imx28-pwsh6-peripheral.dtb
mkdir -p "$bundle/kmod"
install -m 0644 "$cdc_acm_module" "$bundle/kmod/cdc-acm.ko"
install -m 0644 "$hid_cp2112_module" "$bundle/kmod/hid-cp2112.ko"
install -m 0644 "$str_module" "$bundle/kmod/strres.ko"
if [[ $(fdtget "$host_dtb" "$USB0" dr_mode) != host ]]; then
    printf 'error: unexpected USB0 mode in the compiled PW-SH6 DTB\n' >&2
    exit 1
fi
# Port the measured PW-SH6 Hall sensor wiring from hello_kiosk_brain.
# Resolve the GPIO controller through its alias, never a fixed phandle.
gpio0=$(fdtget -t s "$host_dtb" /aliases gpio0)
phandle=$(fdtget -t x "$host_dtb" "$gpio0" phandle)
fdtput -c "$host_dtb" /lid-switches
fdtput -t s "$host_dtb" /lid-switches compatible gpio-keys
fdtput -t s "$host_dtb" /lid-switches label brain-lid
for spec in 'lid lid-closed 6 0 0' 'tablet tablet-mode 7 1 1'; do
    read -r node label pin polarity code <<< "$spec"
    path=/lid-switches/$node
    fdtput -c "$host_dtb" "$path"
    fdtput -t s "$host_dtb" "$path" label "$label"
    fdtput -t x "$host_dtb" "$path" gpios "$phandle" "$pin" "$polarity"
    fdtput -t x "$host_dtb" "$path" linux,input-type 5
    fdtput -t x "$host_dtb" "$path" linux,code "$code"
    fdtput -t x "$host_dtb" "$path" debounce-interval 32
done
cp "$host_dtb" "$ncm_dtb"
fdtput -t s "$ncm_dtb" "$USB0" dr_mode peripheral

# Validate both final blobs before publishing any boot assets.
for dtb in "$host_dtb" "$ncm_dtb"; do
    [[ $(fdtget -t s "$dtb" /lid-switches compatible) == gpio-keys ]]
    [[ $(fdtget -t s "$dtb" /lid-switches label) == brain-lid ]]
    for spec in 'lid 6 0 0' 'tablet 7 1 1'; do
        read -r node pin polarity code <<< "$spec"
        path=/lid-switches/$node
        [[ $(fdtget -t x "$dtb" "$path" gpios) == "$phandle $pin $polarity" ]]
        [[ $(fdtget -t x "$dtb" "$path" linux,input-type) == 5 ]]
        [[ $(fdtget -t x "$dtb" "$path" linux,code) == "$code" ]]
        [[ $(fdtget -t x "$dtb" "$path" debounce-interval) == 32 ]]
    done
done
[[ $(fdtget "$ncm_dtb" "$USB0" dr_mode) == peripheral ]]
install -m 0644 "$bundle/edsh6exe.bin" "$bundle/zImage" "$bundle/imx28-pwsh6.dtb" \
    "$bundle/imx28-pwsh6-peripheral.dtb" "$stage/"
mkdir -p "$stage/kmod"
install -m 0644 "$bundle/kmod/cdc-acm.ko" "$bundle/kmod/hid-cp2112.ko" \
    "$bundle/kmod/strres.ko" "$stage/kmod/"
(cd "$stage" && sha256sum edsh6exe.bin zImage imx28-pwsh6.dtb imx28-pwsh6-peripheral.dtb \
    kmod/cdc-acm.ko kmod/hid-cp2112.ko kmod/strres.ko > SHA256SUMS)
# Publish the complete bundle, not a partially copied directory.
mv -T --no-clobber -- "$stage" "$OUTPUT_DIR"
if [[ -d "$stage" ]]; then
    printf 'error: output directory appeared during build\n' >&2
    exit 1
fi
printf 'Built experimental PW-SH6 boot bundle in %s\n' "$OUTPUT_DIR"
