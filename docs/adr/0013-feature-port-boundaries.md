# 0013: 実験成果は System と example の責務を分けて段階移植する

## 状態

採用（移植の方針。個別ハードウェアの動作確認は未完了）

## 背景

実験元では Kiosk のデモ、音声、BLE、設定とともに、物理キー、PWM 調光、BU26154 codec の kernel/DTB 実験が進んだ。
現行 System は固定 buildbrain の boot assets を使用し、A/B rootfs 更新を提供している。
実験元固有の SSH daemon、Wi-Fi daemon 管理、SD 書き換えをそのまま取り込むと、既存の開発・復旧経路と競合する。

## 決定

- application のデモ、設定、入力、周辺機器の利用例は `examples/hello_kiosk` へ置く。
- hardware driver、kernel config、DTB、boot asset の生成・配布は System の責務とする。
- 描画は LovyanGFX、通信は VintageNet/NervesPack/NervesSSH、USB 切替と A/B 更新は現行 System の機構を維持する。
- 既存の固定 kernel/DTB は app 移植時に変更しない。再現可能な kernel build を別段階で導入する。
- 充電制御・RTC 自動書込・未検証の PWM は初期状態で有効化しない。実験用 debugfs DCS は通常配布に含めない。
- 私的実験の素材は公開ライセンスを確認するまで同梱しない。

## 理由

他の Nerves application も hardware support を使えることが目標であり、Kiosk 独自の OS 管理は不要。
固定 boot asset と rootfs 更新の分離を維持することで、アプリの回帰と kernel の回帰を区別できる。

## 影響

内蔵音声と物理キーは [実験用 boot bundle](../../boot/README.md#実験用カーネルと-dtb) で検証できる。
調光 UI は明示的な有効化と対象の sysfs を必要とする。
System の `brain-rtc` が、kernel 側の RTC が無効な PW-SH6 で CE/JST 起点を変換する。
起動時は読み取りに使用する。`BRAIN_KIOSK_RTC=1` は Kiosk の手動設定と NTP 同期からの書き込みを有効にする。
shared FAT boot partition の変更は既存 A/B rootfs rollback の対象外である。

## 再評価条件

対応 kernel source revision、config、cross toolchain、生成された HOST/NCM DTB と boot asset の復旧手順が揃ったとき。
PWM/音声/充電/RTC の各実機検証が完了し、公開・配布の条件を確認したときに、個別 ADR で既存判断を置き換える。
