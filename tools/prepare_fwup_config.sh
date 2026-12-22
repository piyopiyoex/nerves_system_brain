#!/usr/bin/env bash
# Nerves が fwup を呼ぶ前に機種別 boot files を確定する。
# SPDX-FileCopyrightText: 2026 NISHIGUCHI Masatoshi
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

: "${NERVES_SYSTEM:?source the Nerves environment first}"
: "${NERVES_SDK_IMAGES:?source the Nerves environment first}"
MODEL=${BRAIN_MODEL:-sh6}
case "$MODEL" in
    sh1) BOOTLOADER_FILENAME=edsa1exe.bin ;;
    sh5 | sh6 | sh7) BOOTLOADER_FILENAME="ed${MODEL}exe.bin" ;;
    *) printf 'error: unsupported BRAIN_MODEL: %s\n' "$MODEL" >&2; exit 2 ;;
esac

SYSTEM_BOOT_DIR="$NERVES_SDK_IMAGES/brain-boot"
if [[ ! -d "$SYSTEM_BOOT_DIR" && -d "$NERVES_SYSTEM/boot" ]]; then
    SYSTEM_BOOT_DIR="$NERVES_SYSTEM/boot"
fi
if [[ -n ${BRAIN_BOOT_DIR:-} ]]; then
    BOOT_DIR=$BRAIN_BOOT_DIR
elif [[ "$MODEL" == sh6 ]]; then
    BOOT_DIR=$SYSTEM_BOOT_DIR
else
    BOOT_DIR="$NERVES_SDK_IMAGES/brain-boot/$MODEL"
fi
SELECTORS_DIR=${BRAIN_SELECTORS_DIR:-$SYSTEM_BOOT_DIR}
DTB_FILENAME="imx28-pw${MODEL}.dtb"
HOST_DTB_FILENAME="imx28-pw${MODEL}-host.dtb"
PERIPHERAL_DTB_FILENAME="imx28-pw${MODEL}-peripheral.dtb"

if [[ ! -s "$BOOT_DIR/$BOOTLOADER_FILENAME" || ! -s "$BOOT_DIR/zImage" ||
      ! -s "$BOOT_DIR/$DTB_FILENAME" || ! -s "$BOOT_DIR/$PERIPHERAL_DTB_FILENAME" ]]; then
    if [[ "$MODEL" == sh6 ]]; then
        "$NERVES_SYSTEM/scripts/fetch_boot_assets.sh" "$BOOT_DIR"
    else
        "$NERVES_SYSTEM/scripts/fetch_model_boot_assets.sh" "$MODEL" "$BOOT_DIR"
    fi
fi
for file in "$BOOTLOADER_FILENAME" zImage "$DTB_FILENAME" "$PERIPHERAL_DTB_FILENAME"; do
    if [[ ! -s "$BOOT_DIR/$file" ]]; then
        printf 'error: incomplete %s boot bundle: missing %s\n' "$MODEL" "$BOOT_DIR/$file" >&2
        exit 1
    fi
done
for file in uEnv.a.txt uEnv.b.txt uEnv.auto-a.txt uEnv.auto-b.txt; do
    if [[ ! -s "$SELECTORS_DIR/$file" ]]; then
        printf 'error: missing boot selector: %s/%s\n' "$SELECTORS_DIR" "$file" >&2
        exit 1
    fi
done

command -v fdtget >/dev/null 2>&1 || {
    echo 'error: fdtget is required to validate the selected boot bundle' >&2
    exit 1
}
expected_model="SHARP Brain PW-${MODEL^^}"
for dtb in "$DTB_FILENAME" "$PERIPHERAL_DTB_FILENAME"; do
    actual_model=$(fdtget -t s "$BOOT_DIR/$dtb" / model)
    if [[ "$actual_model" != "$expected_model" ]]; then
        printf 'error: %s identifies as %s, expected %s\n' "$dtb" "$actual_model" "$expected_model" >&2
        exit 1
    fi
done
if [[ $(fdtget -t s "$BOOT_DIR/$DTB_FILENAME" /ahb@80080000/usb@80080000 dr_mode) != host ||
      $(fdtget -t s "$BOOT_DIR/$PERIPHERAL_DTB_FILENAME" /ahb@80080000/usb@80080000 dr_mode) != peripheral ]]; then
    printf 'error: %s boot bundle must contain HOST and NCM DTBs\n' "$MODEL" >&2
    exit 1
fi

fwup_template="$NERVES_SDK_IMAGES/fwup.conf"
if [[ ! -s "$fwup_template" ]]; then
    printf 'error: missing fwup configuration: %s\n' "$fwup_template" >&2
    exit 1
fi

# path は fwup の quoted host-path に入るため、構文を変える文字を拒否する。
for path in "$BOOT_DIR" "$SELECTORS_DIR"; do
    case "$path" in
        *'"'* | *'$'* | *'|'* | *'&'* | *'\\'* | *$'\n'*)
            printf 'error: unsupported character in fwup path: %s\n' "$path" >&2
            exit 1
            ;;
    esac
done

build_path=${MIX_BUILD_PATH:-"$PWD/_build/brain_dev"}
conf_dir="$build_path/brain-fwup"
mkdir -p -- "$conf_dir"
fwup_conf="$conf_dir/$MODEL.conf"
sed \
    -e "s|\${BRAIN_BOOT_DIR}|$BOOT_DIR|g" \
    -e "s|\${BRAIN_SELECTORS_DIR}|$SELECTORS_DIR|g" \
    -e "s|\${BRAIN_BOOTLOADER_FILENAME}|$BOOTLOADER_FILENAME|g" \
    -e "s|\${BRAIN_DTB_FILENAME}|$DTB_FILENAME|g" \
    -e "s|\${BRAIN_HOST_DTB_FILENAME}|$HOST_DTB_FILENAME|g" \
    -e "s|\${BRAIN_PERIPHERAL_DTB_FILENAME}|$PERIPHERAL_DTB_FILENAME|g" \
    "$fwup_template" > "$fwup_conf"

printf '%s\n' "$fwup_conf"
