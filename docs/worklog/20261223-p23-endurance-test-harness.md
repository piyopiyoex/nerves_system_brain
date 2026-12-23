# P23 PW-SH6 endurance / STR cycle test

更新日 2026-12-23。移植元 `Endurance` の電池・RTC cycle記録を、既存のP11 `StoragePowerCutTest` と分けて実装する。

## 実装

- `HelloKioskBrain.EnduranceTest` はPW-SH6 targetでsuperviseするが、起動時に自動開始しない。IExの `start/2` でのみ新規runを始める。
- battery画面を表示し、入力初期化済み・蓋がopenと確認できた場合だけrunを開始する。
- 初期条件は5Vなし、電池電圧取得成功、標準では4,100 mV以上。各cycleのSTR前と復帰後に電池状態を再確認し、5V・不明値でpause、3,500 mV未満で終了する。試験用に `start_mv: 0` を指定して初期電圧条件を省く場合も、cycleごとの3,500 mV下限は維持する。
- 既定は4時間ごと、電池画面60秒、最大30 cycle。設定範囲はinterval 30秒〜24時間、表示5〜90秒、cycle 1〜30。90秒表示は既定の120秒無操作standbyに達する前に試験側からSTRへ移る。
- 既存のKiosk standby処理から `Str.suspend/2` にRTC wake秒数を渡す。STR module/flagが有効で5Vが無い場合だけ試験cycleへ入る。通常firmwareの浅いstandbyは変えない。
- 進捗はchecksum付き `/data/hello_kiosk/endurance.state`、記録は `/data/hello_kiosk/endurance.csv` に保存する。書込みは `DurableFile` でsyncする。`StoragePowerCutTest` のstate/checksum記録とは別ファイルで、目的も分ける。
- `stop/0` は表示中なら停止し、STR中なら復帰後に停止する。5V接続・条件不一致はpauseとして記録する。再起動時にrunning状態があれば自動継続せず `interrupted` とし、状態確認後の `resume/0` を必要とする。

## IEx操作

標準設定で開始する場合:

```elixir
HelloKioskBrain.EnduranceTest.start("sh6-endurance-1")
HelloKioskBrain.EnduranceTest.status()
HelloKioskBrain.EnduranceTest.stop()
```

短縮した2 cycleの試験を行う場合は、実験用STRが有効なbuildで次を指定する。初期電池電圧条件を省いても、各cycleの3,500 mV停止条件は残る。

```elixir
HelloKioskBrain.EnduranceTest.start(
  "sh6-short-2",
  interval_s: 180,
  show_s: 30,
  start_mv: 0,
  max_cycles: 2
)
HelloKioskBrain.EnduranceTest.status()
HelloKioskBrain.EnduranceTest.resume()
HelloKioskBrain.EnduranceTest.stop()
```

`stop/0` が `{:ok, :stop_after_wake}` を返した場合は、次のRTCまたは物理wake後に終了する。CSVは5Vを接続してから `/data/hello_kiosk/endurance.csv` を回収する。

## 確認

- `mise exec -- just app-format`: 成功。
- `mise exec -- just app-check`: 130件成功（1 doctest、129 tests）。設定範囲、battery gate、state checksum、Kiosk readinessをhost testで確認。
- `mise exec -- just check-license`: 成功（376/376）。
- `mise exec -- elixir tools/check_markdown_links.exs` と `git diff --check`: 成功。
- `mise exec -- tools/check.sh` と `mise exec -- tools/check_fwup.sh`: 成功。PW-SH6のHOST / NCM DTB整合と既存fwup taskも確認。
- P23用のSystem / firmware buildとCI: 実行待ち。
- 2026-12-23に `ping -c 1 -W 1 172.31.85.213` を実行したが応答なし。PW-SH6 OTA、STR flag/moduleによるRTC cycle、battery / 5V条件、cycle上限、実SDへのCSV永続化: 未確認。CI成功はこれらの物理試験を代替しない。

## 残作業

- 実験用STR buildをPW-SH6へOTAし、interval 30〜180秒・表示5〜30秒・max_cycles 2の短縮試験でalarm wakeとcycle上限を確認する。
- 5V接続によるpause、低電圧しきい値、run中再起動後の中断/resume、`stop/0` の動作を確認する。
- CSVの列、cycle番号、RTC時刻、電圧・推定残量、wake source、累積off秒を照合する。
