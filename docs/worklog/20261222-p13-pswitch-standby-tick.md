# 2026-12-22: PW-SH6 PSWITCH 後のstandby維持

## 実機で見えた挙動

- PW-SH6、USB NCM / SSH、firmware UUID `c4bc7f8f-7f72-504d-7b7c-4ccee01e03ba`、slot A / Valid。
- ユーザーが物理PSWITCHを短押しすると画面は消えたが、次の押下前にactiveへ戻ったと報告した。
- 起動時・復帰時の `display_status` は input ready、lid open、recovery error nil。P13 の通常表示と浅いstandbyは動作していた。

## 原因と修正

`Standby.event/3` は `:power_button` で `mode: :standby` にする一方、一般の `:tick` では `last` から idle state を毎回再計算していた。手動standby直後は `last` が古くないため、次のtickが `:dimmed` または `:active` を選び、画面が戻る。この挙動はユーザー報告と一致する。

- すでにstandbyの状態で届く `:tick` は standby を保つ。
- lid close によるstandby維持と、lid open / power button / activity による復帰は既存の規則を維持する。
- 回帰テストに「activeから短押しでstandbyへ入った後、次のtickでもstandby」を追加した。

## 確認

- `mise exec -- just app-check`: 107件成功（1 doctest、106 tests）。
- 修正後のfirmware build成功。PW-SH6へOTAし、UUID `996c44b9-1384-5720-17bb-86e0f785a625`、slot B / Valid、38 applications started を確認した。
- ユーザーの物理操作でPSWITCHがsleep / wakeを切り替えることを確認した。短押し後にstandbyが維持され、2回目の短押しで復帰した。
- 約2秒の物理長押しで電源確認画面が開き、「キャンセル」のタップでhomeへ戻ることを確認した。「切る」「再起動」は選択していない。
- 操作後のIEx確認: `HelloKioskBrain.Kiosk.display_status()` は `desired: :active`、`recovery.applied: :active`、`recovery.error: nil`。`HelloKioskBrain.PowerButton.alive?()` は `true`。
- GitHub CIのhost/check/licenseは成功し、system-buildは確認時点で実行中。
