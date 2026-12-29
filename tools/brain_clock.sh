#!/usr/bin/env bash
# NervesSSH 経由でホストとの差を確認する。明示指定時のみ Linux 時計を補正する。
set -euo pipefail

mode=${1:-status}
host=${2:-172.31.85.213}
case "$mode" in
    watch)
        # 接続が戻ったら再試行する。未同期の PC からは設定しない。
        while true; do
            if [[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" == yes ]]; then
                bash "$0" sync-linux "$host" || echo "時計の確認を再試行します" >&2
            else
                echo "PC の NTP 同期を待っています" >&2
            fi
            sleep 60
        done
        ;;
    status|sync-linux) ;;
    *) echo "Usage: $0 [status|sync-linux|watch] [host]" >&2; exit 2 ;;
esac

# 機体側で設定条件を確認する。RTC 書き込みが有効な場合は set_time を呼ばない。
now=$(date +%s)
if ((now < 1704067200 || now >= 2147483647)); then
    echo "ホスト時刻が設定可能範囲外です" >&2
    exit 1
fi
code="alias HelloKioskBrain.BrainClock; epoch = $now; mode = \"$mode\"; "
code+='ntp = NervesTime.synchronized?(); rtc = BrainClock.rtc_writes_enabled?(); result = cond do
  mode == "status" -> :status
  ntp -> :ntp_synced
  rtc -> :rtc_writes_enabled
  function_exported?(BrainClock, :sync_from_host, 1) -> BrainClock.sync_from_host(epoch)
  abs(System.os_time(:second) - epoch) <= 2 -> :already_close
  true -> BrainClock.set_time(epoch)
end
stamp = case File.stat(NervesTime.FileTime.time_file(), time: :posix) do
  {:ok, stat} -> stat.mtime
  _ -> nil
end
{result, System.os_time(:second), ntp, rtc, stamp, BrainClock.read_rtc()}'
reply=$(timeout 15s ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=5 -- "$host" "$code")
end=$(date +%s)
pattern='^\{:([a-z_]+), ([0-9]+), (true|false), (true|false), ([0-9]+|nil), (.*)\}$'
if [[ ! $reply =~ $pattern ]]; then
    printf '時計の状態を取得できませんでした %s\n' "$reply" >&2
    exit 1
fi
result=${BASH_REMATCH[1]}
device=${BASH_REMATCH[2]}
ntp=${BASH_REMATCH[3]}
rtc=${BASH_REMATCH[4]}
printf '処理 %s  Linux %s  NTP 同期 %s  RTC 書込設定 %s  FileTime %s  RTC 読取 %s\n' "$result" "$device" "$ntp" "$rtc" "${BASH_REMATCH[5]}" "${BASH_REMATCH[6]}"
printf '端末とホストの差（端末 − ホスト） %d ～ %d 秒\n' "$((device-end))" "$((device-now))"
if [[ $mode == sync-linux ]]; then
    if [[ $result != ok && $result != already_close ]] || ((device < end-2 || device > end+2)); then
        echo "Linux 時計の補正を確認できませんでした" >&2
        exit 1
    fi
fi
