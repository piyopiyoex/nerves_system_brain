# Brain 実験機能移植の基本設計

更新日 2026-12-29。[移植元との差分調査](worklog/20261228-port-review.md)と[アプリの操作方法](../examples/hello_kiosk/README.md)を参照。

## 目的

`hello_kiosk_brain` の主要機能を PW-SH6 向け Nerves System と `examples/hello_kiosk` に段階的に移植する。動画・MIDI など容量の大きい任意デモは firmware のビルド時に選べるようにし、通常構成に不要な素材や helper を含めない。

## 責務

| 層 | 責務 |
|---|---|
| Nerves System | U-Boot、Linux、DTB、driver、firmware、機種固有設定と boot bundle。必要な kernel module は対象 kernel の source・config・toolchain と一致させる。 |
| `examples/hello_kiosk` | 画面・入力状態、周辺機器の利用例、電池・診断表示、任意デモ、更新操作。機能の利用可否は検出した機器と明示設定から判断する。 |
| Nerves 標準機構 | firmware build、`mix burn`、`mix upload`、A/B validation、VintageNet、NervesSSH を継続利用する。 |
| 検証 | host test、System build、firmware build、実機確認を分ける。各結果と未確認事項は `docs/worklog/` に記録する。 |

## 実装・配布の境界

- 固定 boot assets と実験用 bundle を分ける。bundle には source revision、patch、config、toolchain、対象機種、USB モード、成果物 hash を記録する。
- HOST と NCM は同じ DTS を起点にする。shared p1 の boot assets は A/B rootfs rollback の対象外なので、変更時は予備 SD と復旧 copy を使う。
- 実験的な kernel、充電、RTC、待機機能は明示 opt-in とする。未確認の機能を通常 firmware で有効にしない。
- 既存の入力、表示、音声、network、storage と A/B 更新の回帰を確認してから、機能固有の受入条件を追う。
- 回線選択は VintageNet で `eth0` / `wlan0` を設定する。開発接続用 `usb0` は全モードで維持し、interface を直接 kill したり USB port の給電を操作したりしない。
- 素材、native helper、kernel patch は出典、生成手順、license と配布条件を記録する。

詳細な移植元比較は [baseline worklog](worklog/20261217-experimental-feature-baseline.md)、機能別の実装と確認範囲は [worklog 索引](worklog/README.md) を参照。

## 対応範囲と残る確認

- [ノート](../examples/hello_kiosk/README.md#ノート)は番号付きと名前付きの文書を扱い、手書き認識とかな漢字変換は任意構成とした。[下書きの復元と改名](worklog/20261230-demo-polish.md)は実機で確認した。[実機試験](worklog/20261228-port-review.md)で候補生成と8 KiB の保存上限を確認した。認識モデルと辞書の再配布条件、ペンでの候補確定、再起動後の復元は未確認。漢字から読みを推定する検索と文節長の変更操作は未対応。
- [予定](worklog/20261228-kiosk-calendar.md)はローカルファイルと HTTPS 手動同期に対応。USB 経由の試験サーバーで取得を確認した。外部サービスとの通信、時計未設定時の案内、予定が多い月の操作と表示は未確認。繰り返しの複数曜日、BYMONTHDAY、複数 BYMONTH、RANGE=THISANDFUTURE は未対応。
- 機体名の再起動後の表示、設定保存失敗時の再試行、待機中の CPU 使用率は実機で確認する。低残量時の 4.2 V 経路復旧は保留し、[充電制御の方針](adr/0016-charge-controlは明示opt-inにする.md)を維持する。

## 起動直後の応答を調べる

[本体診断](worklog/20261226-kbd-console-keyboard.md)で計測を開始し、同じ給電・輝度・姿勢でホームとタッチ画面をキーで往復する。通常表示中の各方向を起動後180秒未満とそれ以降に分ける。直近256件が集計対象。復帰操作は除外する。

変更前に IEx で `HelloKioskBrain.ResponseBaseline.save(:physical)` を実行する。変更後に同じ手順で計測し、`HelloKioskBrain.ResponseBaseline.compare(:physical)` を実行する。合成入力は両方に `:injected` を指定する。保存すると同じ入力方法の基準を上書きする。比較結果には両方の firmware UUID と、条件ごとに両方が20件以上の行だけを表示する。各行の数値は件数、中央値と95パーセンタイル（ms）、300 ms 以上の件数の順。入力内容は保存しない。

## 機材・条件別の残作業

- [P13](worklog/20261221-touch-watch.md)・[P16](worklog/20261222-str-integration.md)　現機で TouchWatch の復旧と浅い standby 前後のデモ停止・復帰を確認する。
- [P12](worklog/20261222-p12-network-mode.md)・[P22](worklog/20261223-p22-vintage-net-wifi-recovery.md)　USB Wi-Fi 入手後、最後の接続先を削除し、再起動後の空一覧、再登録、抜き差しからの復帰を確認する。
- [P14](worklog/20261221-env-sensors.md)・[P18](worklog/20261222-midi-playback.md)　QR・ENV 機器の認識と抜き差し、動画・MIDI の表示と音声同期を対応機材・素材で確認する。
- [P11](worklog/20261217-storage-powercut.md)・[P23](worklog/20261223-p23-endurance-test-harness.md)　予備 SD と復旧経路を用意し、電源断後の checksum を照合する。STR・RTC は実験用 build と電池駆動で停止・再開、CSV、最大 30 周期を確認する。
- [P15](worklog/20261226-issue-96-power-diagnostics.md)・[P24](worklog/20261226-p24-cpufreq-readonly.md)　電池側の電流と USB 入力電流を区別して測る。待機電力と復帰遅延も比較する。現 kernel では cpufreq の操作口を確認できていない。
- [P17](worklog/20261222-in-app-firmware-update.md)　署名付き更新の通信断・容量不足・起動失敗は復旧可能な環境で確認する。
- [P19](worklog/20261222-feature-port-inventory.md)　SH1・SH5・SH7 の実機作業は各機種の入手後に行う。
- [P20](worklog/20261223-p20-dim-standby-settings.md)・[P21](worklog/20261223-p21-power-history-events.md)　カメラ URL・音声出力・減光設定の復元と履歴の検証は、設定変更前後と再起動後を比較する。

## 共通の受入基準

- formatter、host test、System check/build、firmware build、CI の結果を記録する。
- kernel / boot bundle 変更では HOST と NCM の両方を検査し、shared p1 の復旧手順を用意する。
- 実機確認は機種、給電、USB mode、SD、firmware UUID、boot bundle revision、実施操作と結果を記録する。
- 物理操作、画面の目視、音の聴取、実測電流など未実施の項目を、OTA やソフトウェア状態の確認で代替しない。
