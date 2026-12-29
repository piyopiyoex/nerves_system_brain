# Nerves 2 系を標準にする

- 日付: 2026-12-16
- 対象: `nerves_system_brain`、`nerves_toolchain_brain`、`examples/hello_kiosk`
- 状態: Nerves 2 firmware build、CI、PW-SH6 の起動・ネットワーク・画面表示を確認済み。

## 変更内容

- System、toolchain、サンプルアプリの `nerves` を `2.0.0-pre.14` に固定し、Nerves 1 系への互換範囲を外した。
- Root project と sample app の bootstrap archive 要件を `~> 1.17` にした。Justfile / CI は 1.17.4 をインストールする。
- 両方の lockfile を Nerves 2.0.0-pre.14 と Nerves Discovery 0.1.7 に更新した。
- Nerves 1 の `nerves: [compile: true]` を削除した。
- サンプルアプリの release 設定を `Nerves.erts/0` / `Nerves.init_release/1` に更新し、
  Shoehorn の起動順設定を Nerves 2 の `:application_sort` に移して依存から外した。
- PW-SH6 の A/B rootfs は ext4 なので、サンプル firmware の Nerves 2 `rootfs_type` を `:ext4` に設定した。
- `just local-env` が Buildroot output から System artifact directory を準備し、Nerves 2 の
  `NERVES_SYSTEM` / `NERVES_TOOLCHAIN` override を設定するようにした。
- CI に clean Buildroot build 後の Nerves 2 firmware build を追加した。
- `just local-env` は Buildroot の `nerves-env-helper.sh` を使う。Brain の Buildroot 設定は
  `nerves-env.sh` を出力しないため、ローカル build output の標準ディレクトリを検査する。
- Nerves 2 が package file list を検証するため、削除済みの `sd/` を package list から除いた。
- Nerves 2 の local System override を使って `mix eval` から再利用 Buildroot 出力を staging する。
  Nerves 1 用 `Nerves.Env.package/1` は Nerves 2 で削除されているため、Mix の dependency paths を使う。

## 確認結果

- Nerves 2.0.0-pre.14 の compatibility layer は、旧 `nerves_package` metadata から NervesV1System / Toolchain build actions を作る。
- この System の firmware script は Buildroot output だけでなく `tools/`、`boot/`、`rootfs_overlay/` も参照するため、
  `NervesSystemBrain.Platform` の既存 staging 処理を Nerves 2 の環境 override から使う。
- Nerves 2.0.0-pre.14 の公式 Mix lock と custom system build guide を参照した。
- `just local-env` が既存の `/home/mnishiguchi/nerves_systems/o/brain` を使ってローカル artifact と
  Nerves cross-compilation 環境を設定することを確認した。

commit `b460726` の CI run 96 は clean Buildroot build と Nerves 2 firmware build を含め、全 job が成功した。
Nerves 2 firmware job の初回失敗から、Brain System が
`nerves-env.sh` を出力しないこと、Nerves 2 が package file list に存在しない `sd/` を許容しないこと、
Nerves 1 の `Nerves.Env.package/1` が削除済みであること、Nerves 2 firmware packaging が
`BRAIN_BOOT_DIR` を必要とすることが分かった。Local environment、package metadata、Nerves 2 の firmware
configuration を更新した。ローカル firmware は生成でき、`fwup -V` で検証した。fwup archive の
`data/rootfs.img` も ext4 filesystem と確認した。

最初の firmware (`5521fec3-91e0-58af-771f-cf60210320fa`) を `mix upload` で slot B に送ったところ、Nerves 2 の
既定 rootfs が SquashFS だったため、PW-SH6 の ext4 partition を mount できず、起動時に root filesystem
error が出た。電源再投入後、slot A への fallback と SSH 接続を確認した。

サンプル firmware の `rootfs_type: :ext4` を設定して再ビルドし、`fwup -V` と rootfs の `e2fsck -fn` で検証した。
修正版 (`53a6298b-bd8c-5c38-82ee-9d039e0f2469`) を `mix upload` で slot B に送り、起動後と電源再投入後の両方で
slot B が active/next であること、SSH 接続、`hello_kiosk_brain` 0.1.0 の起動を確認した。
`/proc/cmdline` は `/dev/mmcblk1p3` を root として指定し、kernel は `6.1.70-ga9f534c7f53e`、OTP は 29、
Elixir は 1.20.2、framebuffer は 854×480 だった。ユーザーは電源再投入後に物理画面が正常に表示されることを確認した。

独立 toolchain artifact の生成・公開経路は旧式 adapter に依存しており、この変更では未移行。

## 同日に確認したビルド環境と配布条件

- `just local-setup` で `nerves_system_br` 1.34.3 を取得した。未公開の v0.1.0 artifact は 404 だったが、Mix の依存取得には成功した。当日の Just の検査はレシピ展開まで。出力先は後に [checkout 内に変更](20261219-restore-standard-nerves-build.md)した。
- CI では各プロジェクトの `.tool-versions` を参照するようにした。PR #57 の run 80 は全ジョブ成功。配布対象に `LICENSES/*`、`NOTICE`、ルートの `.tool-versions` を追加し、Atheros と Realtek の firmware にライセンス文を同梱した。`reuse lint` は当時の215ファイルで成功した。Hex パッケージのビルドと公開は未実施。
