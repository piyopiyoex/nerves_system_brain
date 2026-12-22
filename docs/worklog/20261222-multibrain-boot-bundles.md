# 2026-12-22: PW-SH 系 model 別 boot bundle

## 対象

P19 の最初の範囲として、PW-SH1 / PW-SH5 / PW-SH6 / PW-SH7 向けの通常 boot assets を選択して初回 SD firmware を作れるようにする。
モデル別 NK/U-Boot loader、Linux DTB、USB HOST/NCM の DTB 名を混ぜない。

固定 buildbrain release `2026-03-25-024518` の release asset を使用する。Linux archive には `zImage` と PW-SH 系の各 DTB があり、U-Boot archive は各 SH model ごとに分かれている。取得した ZIP 全体の SHA-256 を検証してから必要なファイルを展開する。

## 実装

- `tools/fetch_model_boot_assets.sh` が `sh1`, `sh5`, `sh6`, `sh7` を受け付け、model 別 loader / DTB と `zImage` を新しい出力先へ抽出する。
- DTB の `model` / `compatible` と HOST `dr_mode` を検査し、USB0 `dr_mode` だけを `peripheral` に変えた NCM DTB を生成する。
- `tools/prepare_fwup_config.sh` が機種別 bundle を選び、Nerves の firmware action が読む静的 `fwup.conf` を生成する。Nerves は任意の `BRAIN_*` 環境変数を fwup に渡さないため、target config からこの helper を呼ぶ。
- `tools/check_fwup.sh` は同じ `complete`, `usb_host`, `usb_ncm` tasks を各 model の fake SD image で確認する。
- `/usr/bin/brain-usb-mode` は `/proc/device-tree/model` を読み、該当 model の active DTB と HOST/NCM reference を選ぶ。
- PW-SH6 の既定 build と既存の実験 kernel bundle path は維持する。

## 機種別ハードウェアの状況

本作業は boot asset の選択と fwup 上のモデル名整合までである。PW-SH5 / PW-SH7 のキー・蓋・USB wiring、PW-SH1 の audio codec と 800×480 UI、各モデルの実機 boot と復旧は未確認である。PW-SH6 向け experimental kernel patches、STR module、追加 keymap / lid overlay は通常 release bundle に含めない。

## 確認

- `bash -n` と ShellCheck: fetcher、`rel2fw.sh`、`check_fwup.sh` は成功。
- `just --list` と Markdown link check: 成功。
- `tools/check_fwup.sh`: 4 model の合成 boot bundle で `complete` / `usb_host` / `usb_ncm` task を確認。loader / kernel / DTB は合成 fixture のため、release asset の確認ではない。
- CI run #156: clean Buildroot System build と pinned kernel bundle は成功。通常 firmware build は、最終 fwup に `BRAIN_*` が渡らず失敗した。
- CI run #157: model bundle / fwup task、System project、REUSE check は成功。host test では Nerves 環境なしに target config を読む2件が失敗したため、`NERVES_SYSTEM` がある firmware build 時だけ helper を実行するよう修正した。
- CI run #158: clean Buildroot System、pinned kernel / STR bundle、通常・実験 firmware、module packaging と fake image write が成功。host test の battery marker assertion は最初の実行だけ失敗し、failed job の再実行は成功した。最終 conclusion は success。
- `tools/prepare_fwup_config.sh` で生成した SH6 config を使う `fwup -9 -c` archive 作成もローカルで成功。

## 未確認

- 4機種それぞれの実機 boot、HOST/NCM 切替、USB peripheral enumeration、復旧手順。
- SH1 / SH5 / SH7 向けの audio・keymap・lid・screen profile の動作。
