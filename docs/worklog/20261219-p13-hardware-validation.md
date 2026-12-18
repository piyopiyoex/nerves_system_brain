# P13 実機検証: バックライトの互換性

## 確認済み

- PW-SH6 に USB Ethernet 経由で firmware を更新し、slot B から A に切り替わった。新 firmware UUID は `55c7ebb8-ad54-505f-af16-597fd42d5f4f`。起動、validation、SSH 接続を確認した。
- 修正前のホスト試験は 38 件成功。ARM 向け native helper のビルドと firmware 生成も成功した。
- sysfs の `max_brightness` は 7。従来の実装は 5 のみを許可していた。
- `backlight_enabled` は false。IEx で true に変更しても `available?()` は false だった。
- 入力デバイスはキーボードとタッチのみで、EV_SW は確認できなかった。

## 修正方針

- `just firmware` と `just upload` で `BRAIN_KIOSK_PWM=1` を明示する。他のビルドの既定値は変更しない。
- 最大輝度を sysfs から取得し、保存済みの段階は数値を維持して実機の範囲に収める。消灯は 0、減光は 1 とする。
- sysfs 書き込み失敗時は新しい輝度を保存しない。

## 修正後の実機検証（2026-12-19 JST）

- 対象: SHARP Brain PW-SH6、USB 給電・USB Ethernet 接続（`172.31.85.213`）。
- firmware: `hello_kiosk_brain 0.1.0 - monitor-all`、UUID `950fb7e5-914c-52bb-cd5b-e305529f0e9e`。
- USB upload 成功（65 秒）、slot A で起動、firmware は Valid。IEx 1.20.2、38 applications started。
- `Backlight.configured?()` と `available?()` はともに true、`max()` は 7。初期状態は active、適用状態も active、回復エラーなし。
- 実機の時計は未同期のため、試験日はホスト側の日付を採用する。

### 無操作時の状態遷移

10 秒間隔で IEx から観測した代表値。時刻は起動後の経過秒であり、無操作開始からの秒数ではない。

| uptime (秒) | 要求状態 | 適用状態 | 輝度 |
| ---: | --- | --- | ---: |
| 249–279 | active | active | 7 |
| 289–339 | dimmed | dimmed | 1 |
| 349–359 | standby | standby | 0 |

全 12 サンプルで `recovery.error` は nil。減光・消灯の間隔は設計上の 60 秒と整合する。無操作開始時刻は記録していないため、閾値の厳密な測定ではない。消灯中も BEAM と USB Ethernet / SSH が動作した。

### 復帰操作

| 操作 | 復帰後の要求 / 適用状態 | 輝度 | 結果 |
| --- | --- | ---: | --- |
| 物理キー | active / active | 7 | PASS |
| タッチ | active / active | 7 | PASS |
| 電源ボタン短押し | active / active | 7 | PASS |

各操作後に IEx で状態と輝度を確認し、回復エラーは nil。復帰操作によるメニュー誤入力の有無は未確認。

### 設定輝度の保持・復元

`Backlight.set_level(4)` は 4 を返した。以下は実測値。

| 状態 | 保存輝度 | sysfs 輝度 | 結果 |
| --- | ---: | ---: | --- |
| active | 4 | 4 | PASS |
| dimmed | 4 | 1 | PASS |
| standby | 4 | 0 | PASS |
| キーによる復帰 | 4 | 4 | PASS |
| 再起動後 | 4 | 4 | PASS |

`Nerves.Runtime.reboot()` で SSH が切断され、`just console` は終了コード 255 を返した。再接続後、同一 UUID、uptime 44.610 秒、Valid (A)、active / active、回復エラー nil を確認した。設定輝度 4 が再起動後も保持・反映された。終了コード 255 は今回の再起動に伴う切断と整合するため、Justfile で一律に無視しない。

## 再現手順

```sh
just app-format
just app-check
just check-license
just upload
just console
```

IEx で以下を実行し、無操作・復帰・再起動の前後で比較する。

```elixir
{
  HelloKioskBrain.Kiosk.display_status(),
  HelloKioskBrain.Backlight.level(),
  HelloKioskBrain.Backlight.get()
}
```

## 残課題・判定範囲

- バックライト制御と基本的な浅い standby は実機確認済み。P13 全体の完了とはしない。
- 蓋・タブレット検出は未対応。観測した入力デバイスに EV_SW がなく、lid は unknown のまま。kernel / DTB を別途調査する。
- 復帰時の誤入力防止、長時間・多数回の耐久試験、障害回復の実機試験は未確認。
- USB 接続下での試験であり、電池駆動時の消費電力削減や STR は未検証。sysfs の値は物理輝度の測定値ではない。
- 修正後の host テスト件数・REUSE 結果は今回のログにないため、コミット前に再確認する。
- `handle_info/2` のグルーピングと到達不能な `paint_header_only/1` の警告は別途整理する。
- partition usage の表示が 73 MB から 1 MB に変化した理由は未調査。輝度設定の保持は確認したが、他の永続データの完全性は未確認。
