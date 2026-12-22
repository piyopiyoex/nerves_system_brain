# 2026-12-22: PW-SH6 OTA firmware / runtime 確認

## 対象

- PW-SH6、USB NCM / SSH: `172.31.85.213`
- local checkout: `86eeca6e7d1c0eaebda14b25ebce33f4d28896ad`。この後の remote main の2 commit は boot bundle / P19 関連で、比較結果に `examples/hello_kiosk` の変更はない。
- 通常 firmware を使用。STR build option は無効。

## build と OTA

- 初回 `mise exec -- just firmware` は LovyanGFX NIF が x86_64 のまま残っていて失敗した。
- Nerves 用 environment で `mix deps.compile lovyangfx_elixir --force` を実行後、`mise exec -- just firmware` は成功。
- 生成 NIF は ARM EABI5。firmware は 55,517,176 bytes。
- `mise exec -- just upload` は slot A への書き込みに成功。firmware UUID は `c4bc7f8f-7f72-504d-7b7c-4ccee01e03ba`。
- 再起動後、38 applications started、firmware slot A は `Valid`。

## 起動後に読み取った状態

`HelloKioskBrain.Kiosk.display_status()`:

- `enabled: true`
- `lid: :open`, `tablet: false`
- `startup_input_ready: true`, `startup_display_pending: false`
- `desired: :active`, `recovery.applied: :active`, `recovery.error: nil`

STR gate は `{Str.flag?(), Str.loaded?(), Str.enabled?(), Battery.on_5v_now()}` が `{false, false, false, true}`。flag がなく module も未ロードで、NCM 接続中は 5V を検出した。STR への移行は試していない。A/B OTA では boot assets / kernel は更新されない。

`PowerButton.alive?()` は `true`。無操作後に display 状態が `standby / standby` へ進み、IEx から synthetic `{:display_switch, :activity}` を送ると `active / active` に戻った。試験後は active に戻した。

## 物理 PSWITCH 短押しで確認した問題

この記録後、修正前 firmware で物理 PSWITCH を短押ししたところ、画面が消えた後、次の押下前に active へ戻る挙動を確認した。手動 standby 後の `:tick` が古い最終操作時刻から表示モードを再計算していた。修正は [PR #86](https://github.com/piyopiyoex/nerves_system_brain/pull/86) にあり、修正版の OTA / 再確認は未実施。

## 未確認

- 物理 PSWITCH 長押し。
- 実画面の目視、キー・タッチでの復帰、動画 / MIDI の停止と復帰後の画面。
- 外部 5V を外した状態での STR / RTC 起床、kernel module runtime、USB・音声・network の復帰。
- P19 で追加された boot bundle の HOST/NCM 切替と物理 boot。今回の OTA は rootfs のみ。
