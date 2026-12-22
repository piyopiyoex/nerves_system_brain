#!/usr/bin/env bash
# Fetch the pinned direct-SD boot files for one PW-SH model.
set -euo pipefail

RELEASE_TAG=2026-03-25-024518
RELEASE_BASE_URL="https://github.com/brain-hackers/buildbrain/releases/download/$RELEASE_TAG"
LINUX_SHA256=da7a8f87c6daf982085c2f7042d874654645a28a6318558d3c6ea0e6a2851f69
USB0=/ahb@80080000/usb@80080000

usage()
{
    printf 'Usage: %s {sh1|sh5|sh6|sh7} NEW_OUTPUT_DIR\n' "$0" >&2
    exit 2
}

[[ $# -eq 2 ]] || usage
MODEL=$1
OUTPUT_DIR=$2
case "$MODEL" in
    sh1)
        LOADER_FILENAME=edsa1exe.bin
        UBOOT_SHA256=a57286a56665d9dc23fabfa7e51f53c02afc7eb9e91d1404cdf25b30fb0dc73d
        ;;
    sh5)
        LOADER_FILENAME=edsh5exe.bin
        UBOOT_SHA256=b60630523ba62151d17e0bd9da213ef024efa2f9bb7377e0b3a355a82100271a
        ;;
    sh6)
        LOADER_FILENAME=edsh6exe.bin
        UBOOT_SHA256=a07b43ade594b566ed189bcfc5e49212006679600ca30e2fb7468961ef664f95
        ;;
    sh7)
        LOADER_FILENAME=edsh7exe.bin
        UBOOT_SHA256=f478d038c10d767f83edd27d910c9ed2819ad39ec82e70e3c146471e6e9fc9f6
        ;;
    *) usage ;;
esac

DTB_FILENAME="imx28-pw${MODEL}.dtb"
HOST_DTB_FILENAME="imx28-pw${MODEL}-host.dtb"
PERIPHERAL_DTB_FILENAME="imx28-pw${MODEL}-peripheral.dtb"
parent=$(dirname -- "$OUTPUT_DIR")
mkdir -p -- "$parent"
parent=$(cd -- "$parent" && pwd -P)
OUTPUT_DIR="$parent/$(basename -- "$OUTPUT_DIR")"
if [[ -e "$OUTPUT_DIR" || -L "$OUTPUT_DIR" ]]; then
    printf 'error: use a new output directory: %s\n' "$OUTPUT_DIR" >&2
    exit 1
fi

for command in cp curl fdtget fdtput install sha256sum unzip; do
    command -v "$command" >/dev/null 2>&1 || {
        printf 'error: required command not found: %s\n' "$command" >&2
        exit 1
    }
done

work=$(mktemp -d)
stage=$(mktemp -d "$parent/.brain-boot.XXXXXX")
trap 'rm -rf -- "$work" "$stage"' EXIT
cache=${BRAIN_BOOT_CACHE:-"${XDG_CACHE_HOME:-$HOME/.cache}/nerves-system-brain"}

fetch_archive()
{
    local env_name=$1
    local filename=$2
    local expected_sha=$3
    local url=$4
    local destination partial actual_sha

    if [[ -n ${!env_name:-} ]]; then
        destination=${!env_name}
        if [[ ! -r "$destination" ]]; then
            printf 'error: archive is not readable: %s\n' "$destination" >&2
            exit 1
        fi
        actual_sha=$(sha256sum < "$destination")
        if [[ ${actual_sha%% *} != "$expected_sha" ]]; then
            printf 'error: archive checksum mismatch: %s\n' "$destination" >&2
            exit 1
        fi
        printf '%s\n' "$destination"
        return
    fi

    mkdir -p -- "$cache"
    destination="$cache/$filename"
    if [[ -f "$destination" ]]; then
        actual_sha=$(sha256sum < "$destination")
        if [[ ${actual_sha%% *} == "$expected_sha" ]]; then
            printf '%s\n' "$destination"
            return
        fi
    fi

    partial=$(mktemp "$cache/.$filename.XXXXXX")
    if ! curl --fail --location --retry 8 --retry-delay 15 --retry-max-time 300 \
        --retry-connrefused --output "$partial" "$url"; then
        rm -f -- "$partial"
        exit 1
    fi
    actual_sha=$(sha256sum < "$partial")
    if [[ ${actual_sha%% *} != "$expected_sha" ]]; then
        printf 'error: downloaded archive checksum mismatch: %s\n' "$filename" >&2
        rm -f -- "$partial"
        exit 1
    fi
    mv -f -- "$partial" "$destination"
    printf '%s\n' "$destination"
}

linux_archive=$(fetch_archive BRAIN_LINUX_ARCHIVE "linux-$RELEASE_TAG.zip" "$LINUX_SHA256" \
    "$RELEASE_BASE_URL/linux-$RELEASE_TAG.zip")
uboot_archive=$(fetch_archive BRAIN_UBOOT_ARCHIVE "uboot-$MODEL-$RELEASE_TAG.zip" "$UBOOT_SHA256" \
    "$RELEASE_BASE_URL/uboot-$MODEL-$RELEASE_TAG.zip")

unzip -p "$uboot_archive" "release/$LOADER_FILENAME" > "$stage/$LOADER_FILENAME"
unzip -p "$linux_archive" release/zImage > "$stage/zImage"
unzip -p "$linux_archive" "release/$DTB_FILENAME" > "$stage/$DTB_FILENAME"
install -m 0644 "$stage/$DTB_FILENAME" "$stage/$HOST_DTB_FILENAME"
[[ -s "$stage/$LOADER_FILENAME" && -s "$stage/zImage" && -s "$stage/$DTB_FILENAME" ]]

model=$(fdtget -t s "$stage/$DTB_FILENAME" / model)
compatible=$(fdtget -t s "$stage/$DTB_FILENAME" / compatible)
if [[ "$model" != "SHARP Brain PW-${MODEL^^}" || "$compatible" != *"sharp,pw-$MODEL"* ]]; then
    printf 'error: DTB model identity does not match %s: %s (%s)\n' \
        "$MODEL" "$model" "$compatible" >&2
    exit 1
fi
if [[ $(fdtget -t s "$stage/$HOST_DTB_FILENAME" "$USB0" dr_mode) != host ]]; then
    printf 'error: unexpected USB0 mode in the %s DTB\n' "$MODEL" >&2
    exit 1
fi

cp -- "$stage/$HOST_DTB_FILENAME" "$stage/$PERIPHERAL_DTB_FILENAME"
fdtput -t s "$stage/$PERIPHERAL_DTB_FILENAME" "$USB0" dr_mode peripheral
if [[ $(fdtget -t s "$stage/$PERIPHERAL_DTB_FILENAME" "$USB0" dr_mode) != peripheral ]]; then
    printf 'error: failed to create the %s NCM DTB\n' "$MODEL" >&2
    exit 1
fi

{
    printf 'model=%s\n' "$MODEL"
    printf 'buildbrain-release=%s\n' "$RELEASE_TAG"
    printf 'linux-archive-sha256=%s\n' "$LINUX_SHA256"
    printf 'uboot-archive-sha256=%s\n' "$UBOOT_SHA256"
    printf 'usb-host-dtb=%s\n' "$HOST_DTB_FILENAME"
    printf 'usb-ncm-dtb=%s\n' "$PERIPHERAL_DTB_FILENAME"
    printf 'assets:\n'
    (cd -- "$stage" && sha256sum "$LOADER_FILENAME" zImage "$DTB_FILENAME" \
        "$HOST_DTB_FILENAME" "$PERIPHERAL_DTB_FILENAME")
} > "$stage/boot-manifest.txt"

mv -T --no-clobber -- "$stage" "$OUTPUT_DIR"
if [[ -d "$stage" ]]; then
    printf 'error: output directory appeared during build\n' >&2
    exit 1
fi
printf 'Fetched pinned %s boot bundle into %s\n' "$MODEL" "$OUTPUT_DIR"
