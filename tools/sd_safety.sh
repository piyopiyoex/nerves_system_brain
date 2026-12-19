#!/usr/bin/env bash
# 指定されたデバイスの識別情報と安全性を再確認する。
sd_is_block() { [[ -b $1 ]]; }

check_target() {
    local link="$1"
    local dev="$2"
    local identity="$3"
    local size="$4"

    [[ $(realpath -e -- "$link") == "$dev" ]] || fail 'Device path changed'
    [[ $(lsblk -dn -o MAJ:MIN,SERIAL,MODEL -- "$dev") == "$identity" ]] || fail 'Device identity changed'
    [[ $(lsblk -dn -o TYPE -- "$dev") == disk ]] || fail 'Not a whole disk'
    [[ $(lsblk -dn -o TRAN -- "$dev") == usb ]] || fail 'Not USB transport'
    [[ $(blockdev --getss "$dev") == 512 ]] || fail 'Expected 512-byte logical sectors'
    [[ $(blockdev --getro "$dev") == 0 ]] || fail 'Read-only device'
    [[ $(blockdev --getsize64 "$dev") == "$size" ]] || fail 'Capacity mismatch'
    local nodes node holders mounts swaps
    nodes=$(lsblk -nrpo NAME -- "$dev") || fail 'Cannot enumerate device'
    [[ -n $nodes ]] || fail 'No device nodes'
    mounts=$(lsblk -nrpo MOUNTPOINTS -- "$dev") || fail 'Cannot inspect mounts'
    [[ -z ${mounts//[[:space:]]/} ]] || fail 'Mounted or swap device'
    swaps=$(swapon --noheadings --raw --show=NAME) || fail 'Cannot inspect swap'
    while IFS= read -r node; do
        sd_is_block "$node" || fail 'Invalid child device'
        holders=$(ls -A "/sys/class/block/${node##*/}/holders") || fail 'Cannot inspect holders'
        [[ -z $holders ]] || fail "Device has holders: $node"
        local mount_status=0
        findmnt -rn -S "$node" >/dev/null || mount_status=$?
        case $mount_status in
            0) fail "Mounted: $node" ;;
            1) ;;
            *) fail "Cannot inspect mount: $node" ;;
        esac
        if grep -Fqx "$node" <<< "$swaps"; then fail "Swap: $node"; fi
    done <<< "$nodes"
}
