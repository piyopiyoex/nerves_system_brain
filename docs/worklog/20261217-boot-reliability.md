# 2026-12-17: P10 起動信頼性と boot bundle

## 目的

固定版の起動資産を保ったまま、移植元の U-Boot 起動対策を再現 build し、SH6 用実験 bundle として比較できるようにする。stock asset と実験 asset を分け、実機の boot partition は検証前に更新しない。

## baseline

- P9 の確認を commit `1ba335a` に保存した。
- 実機へ読み取り専用で問い合わせた時点で spare SD は slot B、firmware UUID `10bf1268-5762-584b-f705-3051b0cb7f9e`、validation `:validated`、`Battery.status().on_5v == true`。`/dev/mmcblk1p3` から起動している。
- spare SD p1 にある stock `edsh6exe.bin` は 499,751 bytes、SHA-256 `d26b7b0c35457d386410505cfc707ecfc358ea7131e932aac67f8677da952244`。この hash は固定 buildbrain release と一致する。
- stock kernel `zImage` は 7,100,328 bytes、SHA-256 `313ca53e692afdc1774841bd3d5dcdb334d8e2cba8c0312af0bda33581672092`。HOST DTB と NCM DTB も P9 の実機記録にある hash と一致する。

## source と patch の由来

- stock release: buildbrain `2026-03-25-024518`、buildbrain commit `3fb1dea6f15ac35023a285814c0e161b17e77f3d`、U-Boot source revision `e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6`。
- U-Boot source archive SHA-256: `f54d7aba5db1d1a41b4c607643f302e9f902699129f68b02c9048d31f036ce46`。
- early RTC watchdog patch は `hello_kiosk_brain` commit `e3e2034` 由来。`board_early_init_f` の先頭で RTC watchdog を 150 秒に設定し、Linux application が解除する。
- reliable-boot patch stack は `hello_kiosk_brain` commit `949c03e` にある `0004`〜`0007` を、`0001` の後に適用する。`0002`/`0003` はクロック仮説を調べる one-shot 試験で、reliable variant には含めない。
- reliable-boot は preboot 段階の記録、eMMC を boot order から外す変更、LCDIF DMA の freeze/frame wait/reset を含む。これらの原因説明と効果は移植元の記録であり、この実機で再現した結果ではない。
- source patch hash と各出力 asset hash は各 bundle の `boot-manifest.txt` に記録する。

## host build の実施

- `scripts/package_edsh6exe.py` を追加した。stock release の `release/u-boot.bin` を B000FF 形式へ再梱包し、release の `edsh6exe.bin` と `cmp` で完全一致した。両方 499,751 bytes、SHA-256 `d26b7b0c35457d386410505cfc707ecfc358ea7131e932aac67f8677da952244`。
- `scripts/build_experimental_boot_assets.sh` は `early-wdog` / `reliable-boot` を別々の新規 output dir に build する。U-Boot source checksum、GCC 14.3.0 target triple、16 KiB environment、A/B one-shot に必要な `env import/export` と raw `mmc write` command を確認し、fixed buildbrain kernel/DTB と asset manifest を同梱する。2回目 build を容易にする `BRAIN_BOOT_ASSET_DIR` 入力と kernel/DTB hash 検証も追加した。
- `reliable-boot` host build は成功し、`o/pwsh6-reliable-boot/` に bundle を生成した。実験 loader SHA-256 は `8b52742e06b933b8b92e9c76753f43f724854fc300c8150be2af882bc747b61e`。kernel/DTB は stock asset の hash と一致した。
- asset directory と固定 source archive を明示して2回目の build を行い、`edsh6exe.bin` と `boot-manifest.txt` が最初の build と byte 単位で一致した。再 build 側は `o/pwsh6-reliable-boot-rebuild/`。
- U-Boot 2021.07 の host build では `strncpy`、`fclose`、linker segment に関する既存 warning が出たが、fatal error はなく `u-boot.bin` と B000FF loader を生成した。
- script は `boot/` のファイルを上書きしない。`mix upload` は p1 の shared U-Boot を更新しない。現時点で予備 SD の p1 は変更していない。

## early-wdog host build

`early-wdog` host build も成功し、`o/pwsh6-early-wdog/` に bundle を生成した。実験 loader SHA-256 は `03444e89f5c9a4b6e3084466850fe80efd2e9416662820b47c2ac337a781810b`。両 variant の kernel/DTB 4 asset のうち Linux kernel と2 DTBは byte 一致し、U-Boot loader のみが異なる。

## watchdog ownership

- U-Boot candidate が RTC watchdog を arm するのは boot chain の所有範囲。
- `BRAIN_KIOSK_UBOOT_WDOG=1` を明示して build した example だけが `HelloKioskBrain.BootTrace` 起動時に watchdog を解除し、`HW_POWER_RESET` register と RTC persistent marks を記録する。
- 既定設定は無効。Nerves StartupGuard / Erlang heart は application startup の fallback を担当し、U-Boot watchdog は Linux 起動前を担当する。
- `boot/README.md` によると移植元の記録では watchdog reset が電池のみの機体を停止状態に残した例がある。候補 U-Boot の電池駆動 reset 試験はまだしていない。実機試験は外部給電から始める。

## build / app checks

- `scripts/package_edsh6exe.py` の stock byte-compare、`shellcheck`、Python compile check は成功。
- `mix format` と `MIX_TARGET=host LOVYANGFX_ELIXIR_SKIP_NATIVE=1 mix test` が成功し、21 tests (1 doctest) passed。
- clean Nerves System build は `/tmp/nerves_systems/o/brain` で成功し、`images/rootfs.ext4` を生成した。
- `BRAIN_KIOSK_UBOOT_WDOG=1` を付けた Nerves 2 firmware build が成功。UUID は `431c69c2-f81b-564e-9cca-210d26624c9e`、firmware SHA-256 は `0575d97ca198befe83087ba10e290f7756790175142ec59244123d36368ad5ca`。
- BootLoop の UUID/起動 mark 記録修正後に作った normal firmware v2 は UUID `f0e5d5f0-0ab1-5272-0f5b-6f9912238aa4`、SHA-256 `abe76b17507f0afdf956651fe6a463ccc9e2ba74f669cd2fc252148062f9ee92`、pre-app hang config は `false`。
- `BRAIN_KIOSK_TEST_PRE_APP_HANG=1` の fault-injection firmware は sys.config で watchdog=true / hang=true を確認した。UUID `b55a7db7-82d1-5698-23c5-5002bfd7ccd1`、SHA-256 `5b7791f41ac66347011be1ed0ac8fa2dff452f821fd5e3f074449539ae469608`。実機の inactive A に upload して fallback を確認後、normal firmware に戻した。
- reset-register の log key 修正後に作った最終 normal firmware v3 は UUID `cb449292-08ba-5261-3143-8cba7a046ee7`、SHA-256 `9817e47cdaed05609cbeb22fe5107d108244662a5bc246dbca94f60c299ff280`。pre-app hang config は `false`。

## target firmware と復旧 copy

- spare SD は serial `d459321de09c20f2`、起動 root `/dev/mmcblk1p3`、外部給電 `Battery.status().on_5v == true`。内蔵 eMMC は操作していない。
- SSH host key `SHA256:Da6nPReIT23lsGGIzLh8yPvEpcuk5YhQfRncSLfcYF4` を一時 `known_hosts` で照合した。初回 upload は local System/toolchain 環境の未指定による GitHub asset 404、次は既定 `~/.ssh/known_hosts` の古い entry による host key 拒否で、どちらも firmware 送信開始前に終了した。repository の `local-env` を読み込み、確認済み fingerprint を持つ `/tmp/p10-ssh` wrapper を `PATH` に入れた後は、標準 `mix upload --firmware` を使用した。
- normal firmware v2 を試験中に A/B へ upload し、両方 `:validated` になることを確認した。最終 firmware v3 UUID `cb449292-08ba-5261-3143-8cba7a046ee7`、SHA-256 `9817e47cdaed05609cbeb22fe5107d108244662a5bc246dbca94f60c299ff280` は後述のとおり A/B 両方で確認した。
- fault-injection firmware UUID `b55a7db7-82d1-5698-23c5-5002bfd7ccd1`、SHA-256 `5b7791f41ac66347011be1ed0ac8fa2dff452f821fd5e3f074449539ae469608`。実機では inactive A に upload 後、normal firmware を A に再 upload し、続いて B も normal firmware に戻した。
- p4 marker `/root/persistence-test` は A/B upload、watchdog fallback、修復後も `survives-ab-update` のまま保持された。normal config は `experimental_pre_app_hang: false`。
- p1 を変更する前に stock `edsh6exe.bin` を確認し、SHA-256 `d26b7b0c35457d386410505cfc707ecfc358ea7131e932aac67f8677da952244` の stock copy を p1 と `/root/p10-recovery/edsh6exe.stock.bin` に保存した。64 MiB の raw p1 image を `/root/p10-recovery/p1-stock.img` と host の `o/p10-recovery/p1-stock.img` に保存し、両 copy は SHA-256 `aa10a100dc870b68730138b2951f5ff848eee1ea4dd3af0a92f436ee3e5acd15`。
- reliable candidate `edsh6exe.bin` を p4 から p1 へ配置し、元 loader を `edsh6exe.stock.bin` として p1 に残した。最終 read-only 照合で candidate SHA-256 `8b52742e06b933b8b92e9c76753f43f724854fc300c8150be2af882bc747b61e`、stock copy `d26b7b0c...`、raw p1 backup `aa10a100...` を確認。p1 の `zImage` と HOST DTB はそれぞれ固定値 `313ca53e...`、`c45cc5cc...` のまま。
- host の raw recovery copy と boot bundle は `o/p10-recovery/`、`o/pwsh6-reliable-boot-final/` にある。`o/` は git ignore 対象なので、これらは commit artifact ではない。

## stock U-Boot baseline

- 予備 SD の B slot で `HelloKioskBrain.BootLoop.start_test("p10-stock-30", 30, 5)` を明示実行した。開始時 `on_5v == true`、active/next はともに B、validation は `:validated`。
- host が SFTP で取得した `/tmp/p10-ssh/p10-stock-30.csv` は data row 30件、unique boot ID 30件。全件が B/B、`:validated`、`on_5v=true`。開始時 firmware UUID は `431c69c2-f81b-564e-9cca-210d26624c9e`。
- baseline firmware の古い recorder は idx が `0, 2, 3, …, 30` となった。CSV data row 数と boot ID で30 bootを集計した。新しい firmware では recorder を修正し、連番になることを次の candidate CSV で確認した。

## target verification

- reliable-boot p1 candidate で手動 software reboot 後に B/B、`:validated`、外部 5V、p4 marker を確認。BootTrace に `uboot_watchdog_disable=:ok`、`uboot_previous_mark=0x0b000050`、`uboot_current_mark=0x0b000048`、`app_mark_write=:ok` を記録した。
- candidate BootLoop は明示的に `HelloKioskBrain.BootLoop.start_test("p10-reliable-100", 100, 5)` で開始した。依頼に合わせて30件後に停止 marker を送ったが、転送が再起動直前に間に合わず、計33件を記録して停止した。host CSV `/tmp/p10-ssh/p10-reliable-100.csv` の33件は全て unique boot ID、B/B、`:validated`、normal firmware UUID `f0e5d5f0-0ab1-5272-0f5b-6f9912238aa4`、`on_5v=true`。全件 `uboot_watchdog_disable=:ok`、`app_mark_write=:ok`。旧 firmware の log key `reset_status=0x00000000` は `0x80044100` の値である。NXP の [i.MX28 Applications Processor Reference Manual, §11.12.16](https://www.nxp.com/docs/en/reference-manual/MCIMX28RM.pdf) でこの address は `HW_POWER_RESET` と定義されるため、code の log key を `power_reset_register` に修正した。この値は reset 原因を判定する status として扱わない。target `/data/hello_kiosk/boot.log` は `BootLoop finished run_id=p10-reliable-100 reason=stopped` を記録した。CSV は local `/tmp` に保存し、repository には含めない。
- pre-app hang firmware を inactive A に標準 upload した。150秒 watchdog window の間は SSH が復帰せず、その後 B / p3、normal UUID、B/B `:validated` で自動復帰した。p4 marker は保持された。復帰時 BootTrace は `uboot_previous_mark=0x0b000040`、`uboot_current_mark=0x0b000048`、`uboot_watchdog_disable=:ok` を記録した。時間経過、A candidate の未 validation、B fallback、RTC mark は watchdog 経路の証拠だが、`HW_POWER_RESET` の生値から reset 原因は判定していない。
- P9 では別の app startup failure を使い StartupGuard/heart timeout 後の A/B fallback を確認済み。この P10 pre-app hang は application callback の完了前に止めるため、U-Boot watchdog と one-shot fallback を対象にした。
- fallback 後、normal firmware v2 を A/B に戻した。続いて reset-register の log key を含む firmware v3 を A に upload し、active/next A、`:validated`、UUID `cb449292-08ba-5261-3143-8cba7a046ee7`、`on_5v=true`、p4 marker を確認した。v3 の BootTrace は `power_reset_register=0x00000000`、`uboot_watchdog_disable=:ok`、`uboot_previous_mark=0x0b000050`、`uboot_current_mark=0x0b000048`、`app_mark_write=:ok` を記録した。その後同じ v3 を B に upload し、active/next B、`:validated`、同 UUID、`on_5v=true`、p4 marker を確認した。最終状態は B/B、root は p3。p1 の stock loader copy と raw image backup は保持され、p1 は candidate loader のまま。

本回の P10 endurance gate は stock 30 boot と candidate 30 boot 以上とし、candidate は停止転送の遅れにより33 bootを記録した。100/300 boot は追加の長時間安定性目標で、この commit では未実施。電池のみの watchdog reset は移植元に復帰失敗報告があるため未実施。`reset` の反復は物理電源断試験とは区別する。

BootLoop は明示的な設定、最大100回、stop file、外部給電 gate、CSV 出力を持ち、通常起動では再起動試験を始めない。候補 boot assets は stable `boot/` に入れず、raw p1 backup と stock loader copy から spare SD を復旧できる。
