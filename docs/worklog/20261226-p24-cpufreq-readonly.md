# P24 CPU frequency policy の読み取り確認

## 対象と手順

2026-12-26、接続中の PW-SH6 に NervesSSH / IEx で接続し、CPU frequency policy の sysfs を読み取りだけで調べた。
ファイルやレジスタへの書き込み、standby、充電動作の変更は行っていない。

```elixir
for path <- [
      "/sys/devices/system/cpu/cpu0/cpufreq/scaling_available_frequencies",
      "/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor",
      "/sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq",
      "/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq",
      "/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq",
      "/sys/devices/system/cpu/cpu0/cpufreq/stats/time_in_state"
    ],
    do: IO.inspect({path, File.read(path)})

IO.inspect(File.ls("/sys/devices/system/cpu/cpufreq"))
```

## 結果

列挙した `cpu0/cpufreq` の全 path は `{:error, :enoent}`、`/sys/devices/system/cpu/cpufreq` も `{:error, :enoent}` だった。
`/proc/cpuinfo` では ARM926EJ-S rev 5 が 1 processor として見えた。個体識別情報は記録しない。

この観測だけでは、kernel 内部に別の clock 制御経路があるか、SoC が実際に周波数を切り替えているかは判断できない。
現在の rootfs から governor を選択する通常の cpufreq policy interface は確認できていないため、P24 では policy を追加・変更しない。
idle / standby 中の電力、standby 復帰遅延、通常操作時の性能も未測定であり、P24 の判断は未完了。
