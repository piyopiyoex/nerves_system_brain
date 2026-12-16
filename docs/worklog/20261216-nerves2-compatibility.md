# Nerves 2 系を標準にする

- 日付: 2026-12-16
- 対象: `nerves_system_brain`、`nerves_toolchain_brain`、`examples/hello_kiosk`
- 状態: 実装中。Nerves 2 系での CI firmware build と実機確認待ち。

## 変更内容

- System、toolchain、サンプルアプリの `nerves` を `2.0.0-pre.14` に固定し、Nerves 1 系への互換範囲を外した。
- Root project と sample app の bootstrap archive 要件を `~> 1.17` にした。Justfile / CI は 1.17.4 をインストールする。
- 両方の lockfile を Nerves 2.0.0-pre.14 と Nerves Discovery 0.1.7 に更新した。
- Nerves 1 の `nerves: [compile: true]` を削除した。
- `just local-env` が Buildroot output から System artifact directory を準備し、Nerves 2 の
  `NERVES_SYSTEM` / `NERVES_TOOLCHAIN` override を設定するようにした。
- CI に clean Buildroot build 後の Nerves 2 firmware build を追加した。

## 確認結果

- Nerves 2.0.0-pre.14 の compatibility layer は、旧 `nerves_package` metadata から NervesV1System / Toolchain build actions を作る。
- この System の firmware script は Buildroot output だけでなく `scripts/`、`boot/`、`rootfs_overlay/` も参照するため、
  `NervesSystemBrain.Platform` の既存 staging 処理を Nerves 2 の環境 override から使う。
- Nerves 2.0.0-pre.14 の公式 Mix lock と custom system build guide を参照した。

CI firmware build と PW-SH6 での firmware install / boot / network / display 確認はまだ実施していない。
独立 toolchain artifact の生成・公開経路は旧式 adapter に依存しており、この変更では未移行。
