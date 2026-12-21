# P17 Nerves firmware の HTTPS 更新

2026-12-22 の作業記録。移植元は
`/home/mnishiguchi/Projects/kurokouji/hello_kiosk_brain` の
`feature/lid-tablet-mode`。移植先は PW-SH6 用 `hello_kiosk`。

## 方針と実装

- 移植元の更新 UI と署名済み配信一覧を参考にし、Nerves 標準 `.fw` と `fwup` A/B task を使う。rootfs を直接書かず、実行中 rootfs と partition layout の既存 guard に適用を任せる。
- Kiosk 設定画面から更新確認、署名済み `.fw` の取得・検証・適用、再起動、検証済み inactive slot への手動 rollback を行う。自動適用はしない。
- Ed25519 署名、PW-SH6 model、`brain-arm`、サイズ、SHA-256、firmware UUID/version と fwup metadata を確認する。
- HTTPS は System の CA bundle を使う。配信先 `/root/fw_url`、管理者 CA `/root/fw_ca.pem` をサポートする。
- 電源状態と p4 の空き領域を取得・適用前に確認する。ダウンロードは HTTP streaming で manifest のサイズを上限とし、完了後に SHA-256 と fwup metadata を再確認する。
- candidate UUID/sequence を p4 に保存する。再起動後は Nerves slot validation を確認し、60 秒後に sequence を確定して staged firmware を削除する。起動 fallback の詳細は既存 Nerves StartupGuard と U-Boot one-shot slot state に任せる。
- `publish_firmware_update.py` は fwup metadata を読み、SHA-256 名の firmware と署名済み manifest を作る。秘密鍵はホストに置き、リポジトリにも firmware にも含めない。

## ホストと firmware build

- `mise exec -- just app-format` と `mise exec -- just app-check` が成功。ExUnit は 92 件 (doctest 1 件、test 91 件)。
- `mise exec -- bash tools/check_fwup.sh`、`mise exec -- just check-license` (331/331)、publisher script の `py_compile` と `--help` が成功。
- Buildroot output `/tmp/nerves-brain-video/o/brain` を使って Brain firmware を作成。`.config` は `BR2_PACKAGE_CA_CERTIFICATES=y`、生成 firmware rootfs に `/etc/ssl/certs/ca-certificates.crt` (216,590 bytes) があることを確認した。
- ターゲット firmware build UUID は `6667c4ee-142b-594c-e6ef-e977cb20e5eb`。video と MIDI は無効。clean System build は GitHub Actions で確認する。
- `tools/check.sh` は worklog を追加した後に再実行し、全項目が成功した。

## PW-SH6 実機

- 機体 serial `d459321de09c20f2`。NCM の device `172.31.85.213`、host `172.31.85.214`。開始時は slot A / valid、UUID `d36ac88c-5ae3-5535-abe5-c761c7df0a5c`。
- 最初の P17 firmware UUID `9181119c-891f-56d9-3e94-a196cacfd557` を標準 `mix upload` で slot B に配置。再起動後に slot B / valid、`SelfUpdate` process 起動、CA bundle と OTP `inets` / `ssl` の存在を確認した。
- 時計は開始時 `2020-07-25` で、更新確認は想定どおり時計未同期エラーを返した。実機の `rtc_writes_enabled?()` は `false`。署名・TLS 統合試験のため `BrainClock.set_time/1` で system clock だけを host 時刻に合わせた。
- 一時 Ed25519 test key と NCM 専用 HTTPS server/CA を使い、public key override は IEx の `Application.put_env` のみで設定した。秘密鍵・CA key は一時 `/tmp` に置き、リポジトリ・firmware には含めていない。
- 署名済み manifest を HTTPS で取得し、PW-SH6、platform/architecture、UUID、サイズ、SHA-256 と fwup metadata を受理。firmware `5157022c-6b94-5ac1-bb77-485057cd4545` (34,474,984 bytes) の取得・検証・inactive slot への fwup 適用が成功し、再起動後 slot A / valid になった。
- 起動後 pending sequence 1 を 60 秒後に確定し、`confirmed_seq: 1`、`pending: false`、staged `/root/fw_update.fw` の削除を確認した。
- 上限付き streaming を含む firmware UUID `6667c4ee-142b-594c-e6ef-e977cb20e5eb` を `mix upload` し、slot B / valid で起動した。
- seq 2 の試験では、署名済み manifest のサイズを firmware 実サイズより 1 byte 小さくしてから再署名し、実機が Content-Length 応答を拒否して `.part` を残さないことを確認した。続けて正しい manifest を使い、firmware UUID `647fd314-bd56-5d2e-0835-744d2df6689a` の bounded streaming 取得、検証、inactive slot への適用を確認した。
- 再起動後は slot A / valid、candidate UUID の一致を確認。60 秒後に `confirmed_seq: 2`、`pending: null`、`/root/fw_update.fw` と `.part` の削除を確認した。
- 試験用 `/root/fw_url` と `/root/fw_ca.pem` は終了後に削除済み。test public key override は IEx のメモリー上だけで、再起動後は残っていない。

## 未確認

- production Ed25519 秘密鍵はホストに見つからなかったため、移植元の既定公開鍵に対応する本番配信物は作成・検証していない。実機試験では使い捨て test key を IEx のメモリー上で一時使用した。
- 誤機種・不正署名・unsafe path は host tests で拒否を確認。実機ではサイズ超過を拒否した。通信断・容量不足・起動失敗 fallback の故障注入と物理 UI 操作は未確認。
- clean Buildroot からの System build、firmware build と MBR check を含む CI は全件成功。PR #76 は squash merge され、main commit `e6998904419fa337d0b6490aaa9cd9668421ef0c` となった。
