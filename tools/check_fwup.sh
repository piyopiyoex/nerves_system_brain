#!/usr/bin/env bash
# Exercise fwup.conf tasks against a temporary disk image without real hardware.
set -euo pipefail

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

require_command()
{
    command -v "$1" >/dev/null 2>&1 || {
        printf 'error: required command not found: %s\n' "$1" >&2
        exit 1
    }
}

require_file()
{
    [ -s "$1" ] || {
        printf 'error: required file not found or empty: %s\n' "$1" >&2
        exit 1
    }
}

require_command fwup
require_command fw_printenv
require_command fw_setenv
require_command mcopy
require_command cmp
require_command cut
require_command dd
require_command grep
require_command mktemp
require_command sed
require_command sha256sum
require_command truncate
require_command cp
require_command printf
require_command rm
require_command strings

BRAIN_BOOT_DIR=${BRAIN_BOOT_DIR:-"$REPO_ROOT/boot"}
BRAIN_MODEL=${BRAIN_MODEL:-sh6}
case "$BRAIN_MODEL" in
    sh1) BRAIN_BOOTLOADER_FILENAME=edsa1exe.bin ;;
    sh5 | sh6 | sh7) BRAIN_BOOTLOADER_FILENAME="ed${BRAIN_MODEL}exe.bin" ;;
    *) printf 'error: unsupported BRAIN_MODEL: %s\n' "$BRAIN_MODEL" >&2; exit 1 ;;
esac
BRAIN_DTB_FILENAME="imx28-pw${BRAIN_MODEL}.dtb"
BRAIN_HOST_DTB_FILENAME="imx28-pw${BRAIN_MODEL}-host.dtb"
BRAIN_PERIPHERAL_DTB_FILENAME="imx28-pw${BRAIN_MODEL}-peripheral.dtb"

require_file "$BRAIN_BOOT_DIR/$BRAIN_BOOTLOADER_FILENAME"
require_file "$BRAIN_BOOT_DIR/zImage"
require_file "$BRAIN_BOOT_DIR/$BRAIN_DTB_FILENAME"
require_file "$BRAIN_BOOT_DIR/$BRAIN_PERIPHERAL_DTB_FILENAME"
require_file "$REPO_ROOT/boot/uEnv.a.txt"
require_file "$REPO_ROOT/boot/uEnv.b.txt"
require_file "$REPO_ROOT/boot/uEnv.auto-a.txt"
require_file "$REPO_ROOT/boot/uEnv.auto-b.txt"
require_file "$REPO_ROOT/fwup-ops.conf"
require_file "$REPO_ROOT/fwup_include/provisioning.conf"

for selector in uEnv.a.txt uEnv.b.txt uEnv.auto-a.txt uEnv.auto-b.txt; do
    if ! grep -Eq 'sdroot=/dev/mmcblk1p[23] ro rootwait|setenv sdroot /dev/mmcblk1p[23] ro rootwait' \
        "$REPO_ROOT/boot/$selector"; then
        printf 'error: %s does not select a read-only rootfs\n' "$selector" >&2
        exit 1
    fi
    if grep -Eq 'sdroot=/dev/mmcblk1p[23] rw rootwait|setenv sdroot /dev/mmcblk1p[23] rw rootwait' \
        "$REPO_ROOT/boot/$selector"; then
        printf 'error: %s still selects a writable rootfs\n' "$selector" >&2
        exit 1
    fi
done

# automatic selector は固定 U-Boot に含まれる command のみを使う。
# boot bundle が非互換の build に変わった場合は、ここで検出する。
strings "$BRAIN_BOOT_DIR/$BRAIN_BOOTLOADER_FILENAME" | grep -F 'env export [-t | -b | -c]' >/dev/null
strings "$BRAIN_BOOT_DIR/$BRAIN_BOOTLOADER_FILENAME" | grep -F 'env import [-d] [-t [-r] | -b | -c]' >/dev/null
strings "$BRAIN_BOOT_DIR/$BRAIN_BOOTLOADER_FILENAME" | grep -F 'mmc write addr blk# cnt' >/dev/null

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/nerves-brain-fwup.XXXXXX")
trap 'rm -rf -- "$work_dir"' EXIT

system_dir="$work_dir/system"
firmware="$work_dir/test.fw"
ops_firmware="$work_dir/ops.fw"
disk_image="$work_dir/disk.img"
active_dtb="$work_dir/active.dtb"
boot_file="$work_dir/boot-file"
upgrade_log="$work_dir/upgrade.log"
ops_log="$work_dir/ops.log"
fw_env_config="$work_dir/fw_env.config"
boot_state_env_config="$work_dir/boot-state-fw_env.config"

mkdir -p -- "$system_dir/images/fwup_include" "$system_dir/images/brain-boot"
printf 'ci-rootfs\n' > "$system_dir/images/rootfs.squashfs"
cp -- "$REPO_ROOT/fwup_include/provisioning.conf" \
    "$system_dir/images/fwup_include/provisioning.conf"
cp -- "$REPO_ROOT"/boot/uEnv.*.txt "$system_dir/images/brain-boot/"
ln -s images/brain-boot "$system_dir/boot"

NERVES_SYSTEM="$system_dir"
NERVES_SDK_VERSION=ci
NERVES_FW_VCS_IDENTIFIER=ci
NERVES_FW_MISC=ci
export NERVES_SYSTEM BRAIN_BOOT_DIR NERVES_SDK_VERSION BRAIN_MODEL
export BRAIN_BOOTLOADER_FILENAME BRAIN_DTB_FILENAME BRAIN_HOST_DTB_FILENAME
export BRAIN_PERIPHERAL_DTB_FILENAME
export NERVES_FW_VCS_IDENTIFIER NERVES_FW_MISC

printf '==> create fwup archive\n'
fwup -c -f "$REPO_ROOT/fwup.conf" -o "$firmware"

printf '==> create runtime operations archive\n'
fwup -c -f "$REPO_ROOT/fwup-ops.conf" -o "$ops_firmware"

printf '==> available fwup tasks\n'
tasks=$(fwup -l -i "$firmware")
printf '%s\n' "$tasks"
for task in complete set-rootfs-ro.a set-rootfs-ro.b usb_host usb_ncm upgrade.a upgrade.b upgrade.unsupported; do
    printf '%s\n' "$tasks" | grep -Fxq "$task" || {
        printf 'error: fwup task not found: %s\n' "$task" >&2
        exit 1
    }
done

printf '==> available runtime operation tasks\n'
ops_tasks=$(fwup -l -i "$ops_firmware")
printf '%s\n' "$ops_tasks"
for task in factory-reset prevent-revert.a prevent-revert.b prevent-revert.fail \
    revert.a revert.b revert.fail status.ab status.ba status.aa status.bb status.fail \
    status.try-ab status.try-ba \
    validate.a validate.b validate.fail; do
    printf '%s\n' "$ops_tasks" | grep -Fxq "$task" || {
        printf 'error: runtime fwup task not found: %s\n' "$task" >&2
        exit 1
    }
done

# p1 starts at block 2048; p2/p3 are 256 MiB each. p4 has a 256 MiB
# minimum and expands to the remaining media capacity on real devices.
boot_offset_bytes=$((2048 * 512))
disk_size_bytes=$(((2048 + 131072 + 524288 + 524288 + 524288) * 512))
truncate -s "$disk_size_bytes" "$disk_image"

extract_boot_file()
{
    local name=$1
    local destination=$2

    rm -f -- "$destination"
    mcopy -i "${disk_image}@@${boot_offset_bytes}" "::$name" "$destination"
}

assert_boot_file_matches()
{
    local name=$1
    local expected=$2
    local description=$3

    extract_boot_file "$name" "$boot_file"
    if ! cmp -s "$boot_file" "$expected"; then
        printf 'error: %s does not match expected content\n' "$description" >&2
        exit 1
    fi
}

assert_active_dtb()
{
    local expected=$1
    local mode=$2

    extract_boot_file "$BRAIN_DTB_FILENAME" "$active_dtb"
    if ! cmp -s "$active_dtb" "$expected"; then
        printf 'error: active DTB does not match %s mode reference\n' "$mode" >&2
        exit 1
    fi
}

partition_hash()
{
    local offset=$1
    local count=$2

    dd if="$disk_image" bs=512 skip="$offset" count="$count" status=none | sha256sum | cut -d ' ' -f1
}

printf '==> complete selects slot A and HOST\n'
NERVES_WIFI_SSID="ci network" NERVES_WIFI_PASSPHRASE=ci-password NERVES_WIFI_FORCE=true \
NERVES_SERIAL_NUMBER=ci-serial fwup -a -d "$disk_image" -i "$firmware" -t complete
assert_active_dtb "$BRAIN_BOOT_DIR/$BRAIN_DTB_FILENAME" HOST
assert_boot_file_matches zImage "$BRAIN_BOOT_DIR/zImage" 'kernel'
assert_boot_file_matches "$BRAIN_HOST_DTB_FILENAME" "$BRAIN_BOOT_DIR/$BRAIN_DTB_FILENAME" 'HOST DTB reference'
assert_boot_file_matches "$BRAIN_PERIPHERAL_DTB_FILENAME" \
    "$BRAIN_BOOT_DIR/$BRAIN_PERIPHERAL_DTB_FILENAME" 'NCM DTB reference'
assert_boot_file_matches uEnv.a.txt "$REPO_ROOT/boot/uEnv.a.txt" 'slot A selector reference'
assert_boot_file_matches uEnv.b.txt "$REPO_ROOT/boot/uEnv.b.txt" 'slot B selector reference'
assert_boot_file_matches uEnv.auto-a.txt "$REPO_ROOT/boot/uEnv.auto-a.txt" 'slot A automatic selector reference'
assert_boot_file_matches uEnv.auto-b.txt "$REPO_ROOT/boot/uEnv.auto-b.txt" 'slot B automatic selector reference'
assert_boot_file_matches uEnv.txt "$REPO_ROOT/boot/uEnv.auto-a.txt" 'active automatic slot selector'
rootfs_a_offset=$((boot_offset_bytes / 512 + 131072))
rootfs_b_offset=$((rootfs_a_offset + 524288))
app_offset=$((rootfs_b_offset + 524288))
printf '==> PW-%s MBR keeps the partition layout\n' "${BRAIN_MODEL^^}"
expected_mbr="$work_dir/expected.mbr"
dd if="$disk_image" of="$expected_mbr" bs=512 count=1 status=none
printf '\043\374\177' | dd of="$expected_mbr" bs=1 seek=499 conv=notrunc status=none
# shellcheck source=tools/burn_brain_sd.sh
source "$REPO_ROOT/tools/burn_brain_sd.sh"
fix_brain_mbr "$disk_image" "$((disk_size_bytes / 512))"
cmp -n 512 "$expected_mbr" "$disk_image"
printf '%s 0x2000 0x2000\n' "$disk_image" > "$fw_env_config"
test "$(fw_printenv -c "$fw_env_config" -n wifi_ssid)" = "ci network"
test "$(fw_printenv -c "$fw_env_config" -n wifi_passphrase)" = ci-password
test "$(fw_printenv -c "$fw_env_config" -n wifi_force)" = true
if [ "$(fw_printenv -c "$fw_env_config" -n nerves_serial_number)" != ci-serial ]; then
    printf 'error: burn-time NERVES_SERIAL_NUMBER was not provisioned\n' >&2
    exit 1
fi
if [ "$(fw_printenv -c "$fw_env_config" -n brain_app_partition_state)" != fresh ]; then
    printf 'error: blank-media provisioning did not mark p4 fresh\n' >&2
    exit 1
fi
printf '%s 0x4000 0x4000\n' "$disk_image" > "$boot_state_env_config"
if [ "$(fw_printenv -c "$boot_state_env_config" -n brain_boot_state)" != a ]; then
    printf 'error: fresh burn did not commit boot state A\n' >&2
    exit 1
fi
fw_setenv -c "$boot_state_env_config" brain_boot_state try-b
if [ "$(fw_printenv -c "$boot_state_env_config" -n brain_boot_state)" != try-b ]; then
    printf 'error: 16 KiB one-shot boot state is not writable\n' >&2
    exit 1
fi
fw_setenv -c "$boot_state_env_config" brain_boot_state a
if [ "$(fw_printenv -c "$fw_env_config" -n nerves_serial_number)" != ci-serial ]; then
    printf 'error: boot state update modified Nerves firmware metadata\n' >&2
    exit 1
fi

# selector がまだ `rw` の既存カードを作り、明示的な p1 migration task を実行する。
# task は指定 slot を選び、rootfs slot と p4 を byte 単位で変更しないこと。
rw_selector="$work_dir/uEnv.rw.txt"
for selector in uEnv.a.txt uEnv.b.txt uEnv.auto-a.txt uEnv.auto-b.txt; do
    sed 's/ ro rootwait/ rw rootwait/g' "$REPO_ROOT/boot/$selector" > "$rw_selector"
    mcopy -o -i "${disk_image}@@${boot_offset_bytes}" "$rw_selector" "::$selector"
done
mcopy -o -i "${disk_image}@@${boot_offset_bytes}" "$rw_selector" ::uEnv.txt

rootfs_a_before=$(partition_hash "$rootfs_a_offset" 524288)
rootfs_b_before=$(partition_hash "$rootfs_b_offset" 524288)
app_before=$(partition_hash "$app_offset" 524288)

assert_data_partitions_unchanged()
{
    if [ "$(partition_hash "$rootfs_a_offset" 524288)" != "$rootfs_a_before" ] ||
        [ "$(partition_hash "$rootfs_b_offset" 524288)" != "$rootfs_b_before" ] ||
        [ "$(partition_hash "$app_offset" 524288)" != "$app_before" ]; then
        printf 'error: set-rootfs-ro task modified a rootfs slot or p4\n' >&2
        exit 1
    fi
}

printf '==> set-rootfs-ro.a migrates selectors and preserves data partitions\n'
fwup -a -d "$disk_image" -i "$firmware" -t set-rootfs-ro.a
for selector in uEnv.a.txt uEnv.b.txt uEnv.auto-a.txt uEnv.auto-b.txt; do
    assert_boot_file_matches "$selector" "$REPO_ROOT/boot/$selector" "$selector after A migration"
done
assert_boot_file_matches uEnv.txt "$REPO_ROOT/boot/uEnv.auto-a.txt" 'active selector after A migration'
if [ "$(fw_printenv -c "$boot_state_env_config" -n brain_boot_state)" != a ]; then
    printf 'error: set-rootfs-ro.a did not select slot A\n' >&2
    exit 1
fi
assert_data_partitions_unchanged

printf '==> set-rootfs-ro.b selects B and preserves data partitions\n'
fwup -a -d "$disk_image" -i "$firmware" -t set-rootfs-ro.b
assert_boot_file_matches uEnv.txt "$REPO_ROOT/boot/uEnv.auto-b.txt" 'active selector after B migration'
if [ "$(fw_printenv -c "$boot_state_env_config" -n brain_boot_state)" != b ]; then
    printf 'error: set-rootfs-ro.b did not select slot B\n' >&2
    exit 1
fi
assert_data_partitions_unchanged

printf '==> usb_ncm selects peripheral DTB without changing slot selector\n'
fwup -a -d "$disk_image" -i "$firmware" -t usb_ncm
assert_active_dtb "$BRAIN_BOOT_DIR/$BRAIN_PERIPHERAL_DTB_FILENAME" NCM
assert_boot_file_matches uEnv.txt "$REPO_ROOT/boot/uEnv.auto-b.txt" 'active slot selector after usb_ncm'

printf '==> usb_host restores HOST DTB without changing slot selector\n'
fwup -a -d "$disk_image" -i "$firmware" -t usb_host
assert_active_dtb "$BRAIN_BOOT_DIR/$BRAIN_DTB_FILENAME" HOST
assert_boot_file_matches uEnv.txt "$REPO_ROOT/boot/uEnv.auto-b.txt" 'active slot selector after usb_host'

# The real upgrade.a/upgrade.b tasks require / to be mounted from a PW-SH6
# rootfs slot. On the CI host they must fall through to the explicit guard task.
printf '==> upgrade prefix rejects non-target host context\n'
if fwup -a -d "$disk_image" -i "$firmware" -t upgrade >"$upgrade_log" 2>&1; then
    printf 'error: upgrade unexpectedly succeeded outside a PW-SH6 rootfs slot\n' >&2
    exit 1
fi
grep -Fq 'mix upload must run on a PW-SH6 booted from the current A/B + application-data layout' "$upgrade_log" || {
    cat "$upgrade_log" >&2
    printf 'error: upgrade guard did not report the expected message\n' >&2
    exit 1
}

# Runtime slot operations also require / to be mounted from a PW-SH6 rootfs
# slot. The explicit fallback makes accidental host execution fail clearly.
printf '==> runtime status rejects non-target host context\n'
if fwup -a -d "$disk_image" -i "$ops_firmware" -t status >"$ops_log" 2>&1; then
    printf 'error: runtime status unexpectedly succeeded outside a PW-SH6 rootfs slot\n' >&2
    exit 1
fi
grep -Fq 'Unable to detect firmware slot status' "$ops_log" || {
    cat "$ops_log" >&2
    printf 'error: runtime status guard did not report the expected message\n' >&2
    exit 1
}

printf 'fwup task checks passed.\n'
