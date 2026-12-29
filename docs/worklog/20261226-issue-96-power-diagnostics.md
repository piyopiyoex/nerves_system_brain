# Issue #96: PW-SH6 充電・電源経路の観測と制御

対象は [Issue #96](https://github.com/piyopiyoex/nerves_system_brain/issues/96)。通常 build と、接続中の PW-SH6 だけに適用する opt-in build の判断・確認を記録する。

## 調査結果

- 比較した移植元は `hello_kiosk_brain` の `feature/lid-tablet-mode`、調査時 HEAD `55dffd7`。同 branch の `charger.ex` は register code を `code * 10` と解釈しており、i.MX28 の field encoding と一致しない。
- i.MX28 の `BATTCHRG_I` は 10 mA 単位の整数ではなく、各 bit が 10 / 20 / 50 / 100 / 200 / 400 mA を表す加算フィールドである。`STOP_ILIMIT` も 10 / 20 / 50 / 100 mA の加算フィールドである。実験元の `code * 10` 解釈は、レジスタに書いた値と表示電流の両方を誤らせるため、重み付き bit field に修正した。
- 既存 UI の 50 / 80 / 120 / 200 / 300 mA は、レジスタ値 `0x04` / `0x07` / `0x0A` / `0x10` / `0x18` に対応する。移植元の実験記録に合わせ、150 mA (`0x0c`) を加えて上限を 200 mA にする。
- `CHARGE` の PWD と `BATTCHRG_I` は充電回路への要求状態を示す。`STS.CHRGSTS` は独立した raw status bit として保存し、単独で実電流や実充電の証拠にはしない。
- `DCDC4P2` から読めるのは 4P2 regulator の有効状態、DC-DC の入力選択、設定 target である。`STS.DCDC_4P2_BO` は brownout flag であり、出力電圧の実測値ではない。
- アプリの電池電圧は i.MX28 LRADC channel 7 の IIO 値、5V 有無は LRADC channel 15 の IIO 値を 4,000 mV と比較して判定する。SoC 温度は LRADC channel 8 から読めるが、電池温度ではない。現行アプリに実充電電流または 4P2 出力電圧の測定値はない。
- シャープの PW-SS6 / PW-SH6 / PW-SB6 共通取扱説明書は、Li-ion 充電池 1 個、公称 3.7 V / 1800 mAh、AC アダプター 5 V / 1 A、使用・充電温度 0〜40℃を記載する。一方、PW-SH6 セルの最大充電電流・終止電圧・温度センサー接続と保護回路の閾値は記載されていない。
- NXP AN4199 は充電前に電流と停止しきい値を設定し、最大充電電流は電池メーカーの datasheet から決めるよう説明する。Linux BSP の `u16ChargingCurrent` / `u16ChargingThresholdCurrent` に対応する値も、PW-SH6 の電池 datasheet が確認できないため確定していない。SoC の温度センサーや thermal shutdown を、電池の温度測定・保護が確認できた根拠にはしない。
- i.MX28 Reference Manual では LRADC channel 0 / 1 に外付け thermistor 用の driver がある。実機 IIO に対応 channel は存在するが、PW-SH6 基板上でどの部品につながるかを示す回路図・配線情報は見つかっておらず、電池 NTC の測定値とは判断できない。アプリが読んでいる `in_temp8_*` は SoC die 温度である。
- PW-SH6 の i.MX28 SoC thermal-overload shutdown は実機設定で無効だった。これは SoC の過熱 shutdown 状態であり、電池温度保護の有無を示さない。NXP AN4199 もこの回路の既定状態を disabled と説明している。
- 実験元 `feature/lid-tablet-mode` の `b150bff` には SH7 の低電圧後 4P2 recovery がある。SH6 での検証がなく、4P2 / 電源経路レジスタを書き換えるため、この変更は移植していない。
- 同じ実験ブランチの2026-11-25引き継ぎ書は対象を PW-SH6 と明記し、80 / 200 mA運用、200 mA上限、SoC温度75℃停止・65℃未満再開を3台に配備したと記録している。`.61` では試験用しきい値を使った停止・再開を確認している。これはSoC温度ガードの実機試験であり、電池温度や実充電電流の測定ではない。
- `brain-hackers/linux-brain` の `drivers/power/supply` と `drivers/power/reset` を確認したが、i.MX28 HW_POWER の充電制御 driver は見当たらない。Linux 側で charge write が必要になった理由と整合する。`brain-hackers/buildbrain` は `linux-brain` / `u-boot-brain` を submodule として使うため、Brainux と本 Nerves image は同じ kernel 系統を土台にするが、Brainux 独自 user-space が充電制御を行うかは公開資料だけで確定できなかった。
- `brain-hackers/u-boot-brain` の `regs-power-mx28.h` は `BATTCHRG_I` を 10 / 20 / 50 / 100 / 200 / 400 mA の各bit、`STOP_ILIMIT` を 10 / 20 / 50 / 100 mA の各bitとして定義している。Linux-brain repository は GitHub Issues を無効にしているため、同 repository の Issue history は対象外。
- upstream の履歴を追加確認した。`linux-brain` の power 関連 Pull Request 43件には、充電制御の変更は見当たらず、関連するものは `syscon-poweroff` の追加だった。`u-boot-brain` の register header の履歴5件はファイル移動・名称変更・ライセンス表記で、充電 field の定義変更は見つからなかった。独立した GitHub Issue 欄は無効だが、Pull Request の履歴は参照できる。
- NXP の i.MX28 EVK Linux Reference Manual Chapter 27 には `CONFIG_BATTERY_STMP3XXX` と `ddi_bc_*` の charger / power source manager state machine が記載されている。5 V 検出、電池電圧、die temperature、battery-temperature channel と安全電流の設定を扱う。ただしこれは EVK 用 Freescale BSP の実装資料であり、現行 `linux-brain` には同 driver がなく、PW-SH6 の基板配線や設定を示す資料でもない。
- `buildbrain` の submodule 定義と `os-brainux/setup_brainux.sh` を確認した。Brainux は `linux-brain` / `u-boot-brain` を使い、rootfs では `brain-config` を導入する。`brain-config` の公開 source は USB role やネットワーク等の設定を扱い、充電制御画面は見つからなかった。一方、標準 Brain OS と Nerves の同条件比較、起動時の USB / 5 V timing 比較、および Brainux の外部 package や実機で動く全処理の比較は未実施。
- `hello_kiosk_brain` の CE service menu 調査記録は、eMMC の read-only copy を逆アセンブルした推定であり、CE 実機での動作確認ではない。charger slow / fast / disable、THIN 温度表示、CE software 側の満充電停止処理が記述されているが、しきい値や分岐は未解読部分があるため、Nerves に移植する根拠にはしない。
- シャープの公開説明書で確認できるのは、内蔵 Li-ion 電池 1 個、3.7 V / 1800 mAh、付属 AC adapter 5 V / 1 A、充電温度 0〜40℃、目安の満充電時間約5時間までである。セル型番、許容充電電流、終止条件、thermistor の配線と閾値は公開説明書からは分からない。
- 測定値の取り方を整理した。電池電圧は現行アプリの LRADC 7 値を読む。充電電流は PMU の設定値や `CHRGSTS` bit ではなく、電池 path の実電流を外部計測器で測る必要がある。5 V 入力電流は 4P2 rail とシステム負荷との共有があるため電池充電電流の代用にならない。電池温度は thermistor を LRADC で読む設計が候補だが、PW-SH6 の thermistor 配線・チャンネル・校正は未確認であり、現時点で測定方法を実機に結び付けられない。


追加参照: [SHARP PW-SS6 / PW-SH6 / PW-SB6 共通取扱説明書](https://jp.sharp/support/dictionary/doc/pw_ss6_sh6_sb6_mn.pdf) は公称電圧・容量と充電温度を示すが、セル型番・許容充電電流・終止条件・温度センサー配線は示さない。[i.MX28 EVK Linux Reference Manual Chapter 27](https://community.nxp.com/pwmxy87654/attachments/pwmxy87654/imx-processors/77425/1/MX28_EVK_Linux_Reference_Manual.pdf)、[linux-brain power Pull Requests](https://github.com/brain-hackers/linux-brain/pulls?q=is%3Apr+power)、[linux-brain charger directory](https://github.com/brain-hackers/linux-brain/tree/brain/drivers/power/supply)、[u-boot-brain register header history](https://github.com/brain-hackers/u-boot-brain/commits/brain/arch/arm/include/asm/arch-mxs/regs-power-mx28.h)、[buildbrain submodules](https://github.com/brain-hackers/buildbrain/blob/master/.gitmodules)、[Brainux rootfs setup](https://github.com/brain-hackers/buildbrain/blob/master/os-brainux/setup_brainux.sh)、[brain-config source](https://github.com/brain-hackers/brain-config/blob/master/brain-config)。

## 実装

- `ChargerPolicy` の充電電流と停止電流の decode を weighted bit field に変更し、既存の mA preset を正しい bit field に変換する。
- `Charger.diagnostics/0` は `CHARGE`、`V5CTRL`、`DCDC4P2`、`THERMAL`、`STS` を一度ずつ読み、電池状態と直近の 5V 検出も返す。PMU レジスタへの書き込みは行わない。
- 診断結果では、充電要求、5V 検出、CHRGSTS raw bit、4P2 経路設定、実電流・4P2 出力電圧を別項目にする。実電流と 4P2 出力電圧は `:not_measured` とする。
- 充電設定画面は、レジスタ要求状態を「充電回路ON(実電流未測定)」と表示する。
- 明示 opt-in の書き込み経路は、要求電流を50 / 80 / 120 / 150 / 200 mAに制限する。SoC温度が75℃以上で停止し、65℃未満まで再開を保留する。温度を読めない場合も開始・再開しない。
- 開始・再開後に CHARGE register を読み返して PWD / current / STOP_ILIMIT を検証する。休止電圧測定の前にも PWD を読み返し、5V が再検出できないと再開しない。充電状態が読めないときは停止を試み、停止操作の失敗を log に残す。通常 build は引き続き PMU 書き込みを許可しない。

## PW-SH6 読み取り専用スナップショット

OTA 前に接続中の PW-SH6 で IEx から PMU register を読み取った。外部5Vは検出され、CHARGE register は PWD 状態だった。CHRGSTS raw bit は独立して保存し、単独で充電中とは判定しない。4P2 register は経路設定、実電圧ではない。PMU write は行わず、実電流・4P2 出力電圧・電池温度も測っていない。ホスト識別情報、firmware UUID、raw register 値は公開 worklog に記載しない。

### 充電制御の有効化判断

**判断: 接続中の PW-SH6 では opt-in build と 80 mA で充電制御を有効にする。** 移植元の同型3台で80 / 200 mA運用とSoC温度の停止・再開が記録されているため、この機体にも同じ低電流・温度ガードを適用する。通常 firmware は引き続き read-only とし、他機種・通常配布 build へ有効化を広げない。

移植元の実機記録は、SoC温度ガードを既定しきい値でも試験用しきい値でも確認している。今回の移植では75℃以上で停止、65℃未満で解除し、SoC温度が読めない場合は開始・再開しない。要求電流は80 mAを初期値、200 mAを上限とする。

セルのメーカー・型番・許容充電条件、電池 thermistor と LRADC channel の対応、外部実電流計測は依然未確認である。この有効化は、同一機種での過去の実運用を根拠にした当該PW-SH6限定の実験運用判断であり、電池温度保護・実電流測定を確認したことにはしない。通常 build へ有効化を広げる場合は、これらの確認と低電圧・満充電・温度異常・USB抜き差し・再起動時の停止 / 復旧記録を別途求める。

### 既定無効 firmware での確認

`BRAIN_KIOSK_CHARGER_CONTROL=0` で build した firmware について、生成 `sys.config` と実機 IEx の両方で register write が無効であることを確認した。`Charger.diagnostics()` は5V検出、CHARGE要求、4P2経路、SoC thermal設定を読み取り専用で返し、実電流と4P2出力電圧を未測定として区別した。識別子とraw値は公開 worklog に記載しない。

### opt-in firmware と PW-SH6 での有効化

移植元 `feature/lid-tablet-mode` の同型PW-SH6・3台の運用記録を根拠に、通常 build は read-only のまま、接続中の1台だけ opt-in firmware を適用した。生成 `sys.config` と実機 IEx で build opt-in が有効であり、ソフトウェア設定をONにした後、80 mA要求とCHARGE register readbackが一致することを確認した。以降の監視周期でもON状態が保たれた。公開 worklog には接続先、firmware UUID、raw値、電圧・温度の個別サンプルを含めない。

実電流・電池温度は未測定。実機で75℃停止を意図的に発生させる試験は行っていない。しきい値ロジックは host test で境界とヒステリシスを確認し、移植元では `.61` のPW-SH6で試験用しきい値による停止・再開が記録されている。通常 firmware は引き続き read-only。

### 再現手順

以下の `<PW-SH6 の Nerves 接続先>` は、実際に検証する機体の NervesSSH 接続先へ置き換える。接続先や個体識別子はログへ転記しない。

```sh
nerves_host="<PW-SH6 の Nerves 接続先>"
# 通常 build は診断のみ。charger register への書き込みは許可しない。
BRAIN_KIOSK_CHARGER_CONTROL=0 mise exec -- just upload "$nerves_host"
mise exec -- just console "$nerves_host"
```

IEx では `HelloKioskBrain.Charger.control_available?()` が `false`、`HelloKioskBrain.Charger.diagnostics()` が read-only snapshot を返すことを確認する。

当該 PW-SH6 に限定した opt-in 実験を再現する場合は、次の build / upload を行い、IEx から明示的にONにする。`set_enabled(true)` は PMU register に書き込む。

```sh
nerves_host="<PW-SH6 の Nerves 接続先>"
BRAIN_KIOSK_CHARGER_CONTROL=1 mise exec -- just upload "$nerves_host"
mise exec -- just console "$nerves_host"
```

```elixir
HelloKioskBrain.Charger.control_available?()
HelloKioskBrain.Charger.set_enabled(true)
Process.sleep(35_000)
HelloKioskBrain.Charger.diagnostics()
```

診断 snapshot で build opt-in、software enabled、5 V 検出、charge request、4P2 設定を別々に確認する。actual charge current と battery temperature はこの出力から得られないため、充電成功や電池保護の実測根拠にはしない。

追加の stop / restart smoke check では、実機 IEx から `Charger.set_enabled(false)` を呼んで停止 register readback が OFF になることを確認し、続けて `Charger.set_enabled(true)` を呼んだ。直後は開始電圧 policy により register が OFF のままだったが、次の policy cycle では 5 V が検出され、battery voltage が start threshold 以下になった状態で 80 mA request の register readback が ON に戻った。`status.actual_charge_current_ma` は引き続き `:not_measured`。これは制御要求と register readback の動作確認で、電池へ流れた実電流の測定ではない。

その後の読み取り専用 status 確認でも、opt-in と software control が有効、80 mA request と charge register ON が継続し、thermal hold は発生していなかった。実充電電流は引き続き `:not_measured`。これは制御状態のみの確認であり、満充電停止、USB 再接続、低残量での開始、電池温度保護の検証には当たらない。

後日の opt-in firmware の read-only `Charger.status/0` / `diagnostics/0` では、build opt-in と software control が有効、5 V present、LRADC battery voltage 4,125 mV、設定値80 mAだった。同じ snapshot で charge register は OFF、CHRGSTS raw bit は true。CHRGSTS は実電流の証明に使わず、実充電電流と電池温度は未測定のまま。これは先の policy cycle 後の register ON readbackより後に取得した別 snapshotであり、PMU write は行っていない。Brain clock は未同期。

## 確認結果と残作業

この issue の制御方針判断は完了した。通常 build / 他機種へ広げる前の残作業は次のとおり。

- PW-SH6 内蔵セルのメーカー・型番・許容充電電流・終止条件を一次資料で確認する。
- 電池 thermistor と LRADC channel の基板配線を確認し、電池温度を読めるようにする。SoC 温度 guard はこの項目を代替しない。
- 外部計測器で、5V adapter / cable / 4P2 系統を含む入力電流と電池充電電流を分けて測る。
- 今回の個体で USB 抜き差し、低電圧開始、満充電停止、再起動復帰を長時間記録する。異常温度を故意に作る実機試験は未実施。
- CE / Brainux / Nerves の起動・USB 接続タイミングを同一条件で比較する。Brainux user-space が別途 charge control を行うかは公開資料から確定できていない。

- `mise exec -- just app-format` — 成功。
- `mise exec -- just app-check` — 133 件成功 (1 doctest、132 tests)。
- `BRAIN_KIOSK_CHARGER_CONTROL=0 mise exec -- just kiosk-firmware` — 成功。既存ローカル System artifact を使用した firmware build で、System 自体の clean build は未実施。
- `BRAIN_KIOSK_CHARGER_CONTROL=0` build — 成功。read-only firmware の OTA 後、opt-in firmware に置き換えた。
- `BRAIN_KIOSK_CHARGER_CONTROL=1` build / OTA — 成功。既存ローカル System artifact を使用。firmware boot と opt-in config を実機で確認した。接続先と firmware UUID は公開 worklog に記載しない。
- 既定無効 firmware の OTA 起動と read-only `Charger.diagnostics()` — `charger_control_enabled: false`、charge register PWD、thermal register `0x80` を確認。
- `HW_POWER_THERMAL @ 0x80044120` の read-only実機診断でSoC thermal-overload shutdownが無効なことを確認。
- `Charger.diagnostics()` に `HW_POWER_THERMAL` の読み取りと SoC thermal-overload 設定値の decode を追加。電池温度保護と区別して表示する。
- opt-in PW-SH6 の `Charger.set_enabled(true)` — 成功。80 mA要求、register readback、ソフトウェア設定ONを確認。実電流は未測定。
- 判断: 接続中のPW-SH6は80 mA・SoC温度ガード付きで制御を有効化。通常 firmware と他機種はread-onlyを維持する。
