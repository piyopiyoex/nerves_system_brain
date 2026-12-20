#!/usr/bin/env bash
# Linux ホストで PW-SH6 の起動用 microSD を作る。

fail()
{
    printf 'burn-sd: %s\n' "$1" >&2
    exit 1
}

check_target()
{
    local device=$1
    local transport
    local types

    [[ -b "$device" && "$(lsblk -dnro TYPE -- "$device")" == disk ]] ||
        fail "カード全体のデバイスを指定してください。"
    transport=$(lsblk -dnro TRAN -- "$device")
    [[ "$transport" == usb || "$(lsblk -dnro RM -- "$device")" == 1 ]] ||
        fail "USB またはリムーバブル媒体を指定してください。"
    [[ "$(lsblk -dnro RO,LOG-SEC -- "$device")" == "0 512" ]] ||
        fail "書き込み可能な 512 バイト論理セクタの媒体が必要です。"
    types=$(lsblk -nro TYPE -- "$device")
    [[ -z "$(sed '/^disk$/d; /^part$/d' <<< "$types")" ]] ||
        fail "カード上で使用中のデバイスがあります。"
    [[ -z "$(lsblk -nro MOUNTPOINTS -- "$device" | tr -d '[:space:]')" ]] ||
        fail "カードのパーティションをアンマウントしてください。"
}

# fwup が作った LBA の配置を確認し、p4 の終了 CHS の 3 バイトだけを補正する。
fix_brain_mbr()
(
    set -euo pipefail
    local target=$1
    local sectors=$2
    local work i offset start count
    local -a entry starts=(2048 133120 657408 1181696)
    local -a counts=(131072 524288 524288 "$((sectors - 1181696))")
    local -a types=(12 131 131 131) flags=(128 0 0 0)
    (( sectors >= 1705984 && sectors <= 4294967295 )) ||
        fail "カードの容量はこの MBR レイアウトに対応していません。"

    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    dd if="$target" of="$work/mbr" bs=512 count=1 status=none
    [[ "$(od -An -tx1 -j 510 -N 2 "$work/mbr")" == " 55 aa" ]] ||
        fail "fwup の書き込み結果に MBR がありません。"

    read -r -a entry <<< "$(od -An -v -w64 -tu1 -j 446 -N 64 "$work/mbr")"
    for i in 0 1 2 3; do
        offset=$((i * 16))
        start=$((entry[offset + 8] | entry[offset + 9] << 8 |
                 entry[offset + 10] << 16 | entry[offset + 11] << 24))
        count=$((entry[offset + 12] | entry[offset + 13] << 8 |
                 entry[offset + 14] << 16 | entry[offset + 15] << 24))
        (( entry[offset] == flags[i] && entry[offset + 4] == types[i] &&
           start == starts[i] && count == counts[i] )) ||
            fail "p$((i + 1)) の MBR エントリが PW-SH6 の想定と異なります。"
    done

    # Issue #64 の実機試験で起動したバイト列。
    printf '\043\374\177' | dd of="$work/mbr" bs=1 seek=499 conv=notrunc status=none
    if ! cmp -s -n 512 -- "$work/mbr" "$target"; then
        dd if="$work/mbr" of="$target" bs=512 count=1 conv=notrunc,fsync status=none
    fi
    cmp -s -n 512 -- "$work/mbr" "$target" || fail "補正した MBR の読み戻しが一致しません。"
)

check_image()
(
    set -euo pipefail
    local image
    local sectors=$((16 * 1024 * 1024 * 1024 / 512))
    image=$(mktemp)
    trap 'rm -f -- "$image"' EXIT
    truncate -s "$((sectors * 512))" "$image"
    fwup -q -a --verify-writes --no-eject -d "$image" -i "$1" -t complete
    fix_brain_mbr "$image" "$sectors"
    # ext のスーパーブロックで slot A のファイルシステムを確認する。
    [[ "$(od -An -tx1 -j "$((133120 * 512 + 1024 + 56))" -N 2 "$image")" == " 53 ef" ]] ||
        fail "slot A に ext ファイルシステムがありません。"
    printf 'PW-SH6 firmware image verified\n'
)

burn()
{
    local device firmware sectors identity answer card_fd
    device=$(realpath -e -- "$1")
    firmware=$(realpath -e -- "$2")
    [[ -f "$firmware" ]] || fail "firmware ファイルを指定してください。"
    check_target "$device"
    [[ "$(fwup -m --metadata-key meta-platform -i "$firmware")" == brain ]] ||
        fail "Brain 向けの firmware を指定してください。"
    sectors=$(blockdev --getsz "$device")
    (( sectors >= 1705984 && sectors <= 4294967295 )) ||
        fail "カードの容量はこの MBR レイアウトに対応していません。"
    identity=$(stat -Lc '%d:%i:%t:%T' -- "$device")
    printf '%s (%s MiB) の内容を消去します。続行しますか [y/N]? ' "$device" "$((sectors / 2048))"
    read -r answer
    case "$answer" in
        y|Y|yes|YES) ;;
        *) printf '書き込みを中止しました。\n'; return ;;
    esac
    [[ "$(stat -Lc '%d:%i:%t:%T' -- "$device")" == "$identity" ]] ||
        fail "書き込み先が変更されました。"
    check_target "$device"
    exec {card_fd}<>"$device"
    fwup -a --verify-writes --no-eject -d "$device" -i "$firmware" -t complete
    [[ "$(stat -Lc '%d:%i:%t:%T' -- "$device")" == "$identity" &&
        "$(blockdev --getsz "$device")" == "$sectors" ]] ||
        fail "書き込み中にカードが変更されました。"
    check_target "$device"
    fix_brain_mbr "/proc/$$/fd/$card_fd" "$sectors"
    exec {card_fd}>&-
    printf 'PW-SH6 MBR verified\n'
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    if [[ "$#" == 2 && "$1" == --check-image ]]; then
        check_image "$2"
    elif [[ "$#" == 2 ]]; then
        burn "$1" "$2"
    else
        fail "使い方: $0 DEVICE FIRMWARE または $0 --check-image FIRMWARE"
    fi
fi
