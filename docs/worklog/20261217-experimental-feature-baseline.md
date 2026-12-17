# 2026-12-17: 実験機能の比較基準

## 対象と確認範囲

- 移植先 worktree: `nerves_system_brain` `59aa59fed604c95f80ff342c5671e440c77d2d1f`。ユーザー提示の snapshot 名は `nerves_system_brain-20261217-071410.tar.gz`。
- 移植元 main worktree: `hello_kiosk_brain` `4a28d181a4d62d3f4826c243f6f0d6d9f1a989b9`。ユーザー提示の snapshot 名は `hello_kiosk_brain-20261217-071407.tar.gz`。
- 移植元 feature: ローカル参照 `origin/feature/lid-tablet-mode`、`016d220`。
- worktree は調査開始時に clean。tar を `/tmp` に展開し、`.git`、`deps`、`_build` を除いて snapshot と比較した。
- 移植元 snapshot の内容は `hello_kiosk_brain` main worktree と一致した。
- 移植先 snapshot の内容は、調査開始時の worktree と一致した。現在の差分は今回追加した文書と、archive 外の boot assets・各種ローカル作業ディレクトリのみ。
- tar には git metadata がないため、commit はローカル参照とユーザー提示値で確認した。

feature branch は main から 245 files changed、37,340 insertions、314 deletions。差分には kiosk/UI・battery・net mode・lid/power button・QR reader・CP2112/ENV・read-only rootfs helper・遠隔更新・boot/power-cut/endurance harness・STR・動画/MIDI と大量の実験記録/素材が含まれる。feature branch の規模と実機記録は移植先での再現・検証を意味しない。

提示されたロードマップにある F01〜F18 を候補台帳へ追加した。移植先 System と example の境界、Nerves Runtime / VintageNet / NervesSSH / fwup A/B の維持、実験 bundle と安定 bundle の分離を共通条件とする。

## 現行 PW-SH6 の読み取り専用 baseline

ユーザーが利用可能とした `192.168.10.112` へ SSH/NervesSSH IEx 接続し、procfs と Nerves Runtime KV の読み取りだけを行った。更新・再起動・ファイル書込みは行っていない。

| 項目 | 採取値 |
|---|---|
| Model | SHARP Brain PW-SH6 |
| Firmware | `hello_kiosk_brain 0.1.0`、UUID `53a6298b-bd8c-5c38-82ee-9d039e0f2469`（接続時 banner） |
| Slot | `Nerves.Runtime.KV.get("nerves_fw_active")` は `"b"` |
| Root | `/dev/mmcblk1p3`、ext4、`rw` |
| Persistent data | `/dev/mmcblk1p4` を `/root` に ext4 `rw` mount |
| Kernel | `6.1.70-ga9f534c7f53e`、Buildroot `brain-nerves2-migration` |
| RAM | `/proc/meminfo` の `MemTotal` は 115,384 KiB |
| Boot args | `console=ttyAMA0,115200 console=tty1 root=/dev/mmcblk1p3 rw rootwait fbcon=font:ProFont6x11` |
| Network | Ethernet SSH 接続成功。提示された接続先は `192.168.10.112` |
| Clock | 接続時 banner は 2026-09-09、unsynchronized。実機時計を試験時刻として扱わない |

採取時は `ssh -F /dev/null -l mnishiguchi ...` で NervesSSH に接続し、IEx の `File.read/1` と `Nerves.Runtime.KV.get/1` で値を取得した。通常の shell コマンドは使えなかった。

## ホスト側の確認

- `mise exec -- bash tools/check.sh`: 成功。shell syntax、ShellCheck、tracked Markdown の相対リンク、DTS/DTB consistency、HOST/NCM DTB invariant を確認。
- `mise exec -- bash tools/check_fwup.sh`: 成功。一時 disk image で `complete` による slot A / HOST 初期化、NCM/HOST 切替、selector 維持、非ターゲットでの upgrade/runtime guard を確認。
- 上記は host 側の検査であり、実機 A/B fallback、firmware build、画面・音・周辺機器の確認ではない。

## Nerves 2 sample の build

- `examples/hello_kiosk/mix.exs` は最新公開 tag `lovyangfx_elixir` `v0.2.0` を参照する。公開 tags は `git ls-remote --tags --refs` で確認した。`mix.lock` は tag が指す commit `04a3264fdd4bb3058711be4be4500dfd7bfa6185` を固定する。
- `v0.2.0` が要求する LovyanGFX は `1.3.1`。vendored source は tag `1.3.1`、commit `6b09d5c3bec906ad1b4b736ef5bb0060f097cdf9`。
- Nerves 2 `MIX_TARGET=brain mix firmware` は成功し、`_build/brain_dev/nerves/images/hello_kiosk_brain.fw` を生成した。`fwup -l` は `complete`、`upgrade.a/b`、`usb_host/ncm` を列挙した。
- firmware SHA-256: `6835a373ccf57edfba565326f3351ec0cec84530a32ce442386a45b733fc3d50`。
- build 出力の `devmem` は ELF 32-bit ARM EABI5、LovyanGFX NIF も ELF 32-bit ARM EABI5。host logic suite は `LOVYANGFX_ELIXIR_SKIP_NATIVE=1 MIX_TARGET=host mix test` で 18 件成功（1 doctest、17 tests）。この host test は native NIF を実行しない。
- 初回 build では ignored vendor cache が不完全/旧版 (1.2.29) で停止した。旧 cache は `/tmp` に保持し、tag の Makefile が指定する 1.3.1 を取得して再 build した。また ignored な host `devmem` が release に混入したため `/tmp` に退避し、ARM helper を再生成した。tracked source の変更は dependency pin のみ。

## PW-SH6 への A/B upload

ユーザーが利用可能とした `192.168.10.112` に対し、標準 `MIX_TARGET=brain mix upload mnishiguchi@192.168.10.112` を実行した。upload 前に slot B、UUID `53a6298b-bd8c-5c38-82ee-9d039e0f2469` を確認している。

- fwup は inactive slot A (`/dev/mmcblk1p2`) への更新を完了し、処理時間は約 1 分 14 秒。p1 boot assets は更新していない。
- upload した firmware UUID は `craft-grit` (`39561c41-5b41-51d1-2624-c2e1fac3fd16`)。
- 再接続後、`Nerves.Runtime.KV.get("nerves_fw_active")` は `"a"`、`/proc/cmdline` は `root=/dev/mmcblk1p2`。p4 は引き続き `/root` に ext4 `rw` で mount された。
- 実機アプリ version は `0.1.0`、build commit 表示は `59aa59f+`、`Application.spec(:lovyangfx_elixir, :vsn)` は `0.2.0`。
- Kiosk process は起動。`LovyanGFX.Native` はロード済みで、NIF から framebuffer 854×480、rotation 0 を取得できた。
- Ethernet SSH/IEx に再接続できた。画面の見た目・キー、音声、Wi-Fi/BT/BLE、A 失敗時の B fallback は未実施。HOST/NCM の往復は後述の通り実機確認した。

### B slot と p4 保持

- A が正常稼働している状態で、`/data/hello_kiosk/.p9-persistence-check` に一時 sentinel (33 bytes) を作成し、SHA-256 `10dcc9c6f20fb8a2f1f7c2df846c3abbd0b6fb1270a96067c0685e439479aeb1` を記録した。
- 同じ firmware UUID `39561c41-5b41-51d1-2624-c2e1fac3fd16` を標準 `mix upload` し、fwup が inactive slot B を更新した。転送時間は約 1 分 18 秒。
- 再起動後 SSH が一時的に `Connection refused` / `No route to host` になったが、約 30 秒後に復帰した。`nerves_fw_active` は `"b"`、root は `/dev/mmcblk1p3`、Kiosk process と `lovyangfx_elixir 0.2.0` が起動し、p4 `/root` は ext4 `rw` mount された。
- sentinel は B 起動後も 33 bytes、同じ SHA-256 で存在した。確認後に sentinel を削除し、`File.exists?/1 == false` を確認した。
- この段階では A/B 両 slot への標準 upload と起動、および p4 のファイル保持を確認した。A/B candidate の意図的な起動失敗と自動 fallback は spare SD を使って後述のとおり別途確認した。

### 追加の読み取り専用実機観測

- `brain-usb-mode status`: 切替前は `host`。`VintageNet.all_interfaces()` は `eth0`, `lo`, `sit0`。Ethernet SSH/IEx は接続できた。NCM boot では `usb0` が現れ、NCM 経由の SSH/IEx に成功。Wi-Fi 接続試験は未実施。
- ALSA card 0 は GeneralPlus USB Audio Device (`1b3f:2008`)、`Audio.available?()` は `true`。音声再生の聴取確認は未実施。
- `/proc/bus/input/devices` に `brain-kbd-gpio` / `event0` を確認。追加キーの個別 evdev event は未採取。
- `BtSpeaker.status()` は `:off`、`SwitchBotScanner.scanning?()` は `false`。BT/BLE scan・センサーは未試験。
- `Battery.status()` は `mv: 3691`, `percent: 43`, `on_5v: true`。percent はソフトウェアの電圧推定値。CPU 温度 API は 47.8 ℃。`BrainClock.read_rtc()` は exit status 1 を返した。
- microSD sysfs name は `ASTC`、size は 31,207,424 sectors (約 16 GB)。SD の型番/個体 ID は未採取。実機 p1 boot asset の hash は次節に記録した。

## 実機 regression の試験表

### 追加の target 観測

HOST 復帰後、同じ Nerves 2 firmware UUID `39561c41-5b41-51d1-2624-c2e1fac3fd16` を読み取り中心に再確認した。

- `HelloKioskBrain.IExHelpers.status()` は model `SHARP Brain PW-SH6`、Kiosk running、`eth0` `192.168.10.112`、uptime 539 s、`MemAvailable` 65,896 KiB を報告。`Battery.status()` は 3,684 mV、43%（電圧推定）、`on_5v: true`。
- `BrainClock.read_rtc()` と `brain-rtc read` は `clock unset` / exit status 1。Linux clock は unsynchronized、`rtc_writes_enabled: false` のため RTC への書込みは試していない。
- `/sys/class/backlight/backlight@0` は存在し、`brightness=7`, `max_brightness=7`。sample の `backlight_enabled` は false、`Backlight.available?()` も false。5 段階を想定する調光 API は gated のため、PWM/backlight 値は変更していない。
- `/sys/class/bluetooth/hci0` と `/sys/class/bluetooth` は不在、BT speaker config も不在。`BtSpeaker.status()` は `:off`、BLE scan は false。Bluetooth scan/pairing はできていない。
- input devices は `brain-kbd-gpio` event0、`mxs-lradc-ts` event1、GeneralPlus USB Audio Device event2。event0/event1 を並行して 30 秒待受したが、event は受信しなかった。物理 key/touch 動作を否定する結果ではなく、待受中に入力操作がなかった記録。
- `:sys.get_state(HelloKioskBrain.Kiosk)` は `screen: :home`、`last_key: nil`、`last_touch: nil`。screen は state の確認であり、LCD の見た目を撮影/目視検証したものではない。
- ALSA `aplay -l` は card 0 の USB Audio playback PCM を列挙。`Audio.current_card()` は `1b3f:2008`、route `:speaker`、volume step 5/10、`Audio.available?()` true。短い 48 kHz/16-bit/440 Hz WAV を `/tmp` で一時生成して再生し、`audio_file_started` と `audio_file_done, 0` を確認後に削除した。実際に聞こえたかは未確認。
- release の `:code.priv_dir(:hello_kiosk_brain)/audio/key.wav` と worktree の `examples/hello_kiosk/priv/audio/` は不在。したがって既存 Kiosk 効果音素材の playback は検証していない。
- ユーザーが物理 key を押した後、Kiosk state は `screen: :touch`、`last_key: 34`、`last_touch: nil` となった。前回 `:home` / `last_key: nil` から変化しており、key event はアプリへ届いた。押した物理 key の名称と全 key の mapping は未確認。
- 追加で 48 kHz/16-bit stereo の 1 kHz/120 ms test tone を target 上で一時生成し、現在の `:speaker` route で `Audio.play_file/2` を実行した。`audio_file_started` と `audio_file_done, 0` を受け取り、WAV は削除した。これは playback process の成功であり、音響出力はユーザーの聴取確認待ち。
- その後、より聞き取りやすい 48 kHz/16-bit stereo の 1 kHz/500 ms tone も `:speaker` route で再生し、同じく `audio_file_started` と `audio_file_done, 0` を確認して WAV を削除した。音響出力の聴取確認は未完了。
- ユーザーは key press でも無音と再確認。spare SD の現行 A firmware (`essence-civil`) で `Audio.current_card()` は GeneralPlus USB Audio (`1b3f:2008`)、`Audio.key()` は `:unavailable`。音声出力経路を確認するため、48 kHz/16-bit stereo、約 436 Hz・約 1 秒の test WAV を IEx で作成し、`Audio.play_file/2` の `:speaker` route で再生した。`audio_file_started`、`audio_file_done, 0` を確認し、WAV を削除した。これもソフトウェア上の再生完了であり、実際に聞こえたかは未確認。
- 先行する sine 波の生成は SH6 上で遅かったため `Ctrl+C` で中断した。未生成の WAV を再生しようとした試行は exit code 1 で、tone file 不在を確認した後に一時ファイルを削除した。次の square-wave test は正常終了した。
- `Audio.key()` は `:unavailable`、release の `audio/key.wav` は存在しない。ユーザーは物理 key press 時に speaker/headphone のどちらからも聞こえなかったと報告しており、少なくとも key press 時は効果音素材が欠けている。現在の route は `:speaker`、card は GeneralPlus USB Audio (`1b3f:2008`) で、BU26154 headphone route は検出されていない。

### Spare SD の読み取り専用調査と復旧 copy

- host の USB removable device `/dev/sda` は 14.9 GiB、p1 64 MiB (vfat)、p2/p3 各 256 MiB (ext4)、p4 14.3 GiB (ext4)。p1 は host に `rw` で自動 mount 済みだったが、読み取りのみ行い書込みはしていない。他 partition は未 mount。
- spare p1 の `edsh6exe.bin`、`zImage`、HOST/NCM DTB の SHA-256 は PW-SH6 から採取した値と一致。p1 の `uEnv.txt` と raw one-shot environment の `brain_boot_state` はともに `b`。p2/p3 の release directory は両方 `0.1.0`。p4 は既存データを含むため、今回の標準 A/B upload では変更しない。
- 読み取り専用の復旧 copy として p1/p2/p3 の raw image を個別に zstd 圧縮し、各 archive の integrity test に成功した。SHA-256 は p1 `468c23a2b31dc0e869e9a82ac05a56d0bec959dfe03413d109b34fbc58d491a4`、p2 `18d94b9912a0d4b197583ddfb441661ab62802e430c9ecf73cc147f7b80cf692`、p3 `40843ca3bdd48fc9ff143ec009c80e8a1d8543fc52c538f8c2cbd6b2ec329b53`。試験完了後に一時 copy を削除した。検証後、p1 を安全に unmount した。SD の型番/個体 ID は未採取。
- candidate 起動失敗を試すため、一時的に `Application.start/2` が `{:error, :p9_intentional_startup_failure}` を返す firmware を build した（SHA-256 `b0818b1867123d1f362cf37831aa17f976d5cab2bae597f03ab28a2ab1f0ea11`）。tracked source を元に戻し、通常 firmware を再 build した（SHA-256 `c497a26fb97139fff677b23713d4ec6559d10101e9f70d104ae78a56089ac39b`、`fwup -l` で標準 task を確認）。

#### 意図的な app startup failure 試験

- spare SD を PW-SH6 に挿入して起動し、firmware UUID `gap-assume` (`6912567a-5a48-5c22-9223-c50ccef5321f`)、B / p3、Kiosk 起動、p4 `/root` mount を確認した。
- 標準 `mix upload` の `--firmware /tmp/p9-startup-fail-brain.fw` を使い、inactive A / p2 への upload が成功した。upload firmware UUID は `jump-trade` (`6ae8b3e4-8f36-5671-358b-c87443e7f5ef`)。
- 再起動後、A / p2 が `Not validated` で起動し、IEx banner は `37 started (hello_kiosk_brain not started)` を報告。IEx で `Nerves.Runtime.firmware_slots()` は `%{active: "a", next: "b"}`、`firmware_validation_status()` は `:unvalidated`。`StartupGuard` process と `:heart` callback (`Nerves.Runtime.StartupGuard.heart_check/0`) も確認した。
- StartupGuard の 15 分 timeout 後に SSH/IEx が切断し、再起動後は B / p3、`Valid (B)`、39 applications started で復帰した。`firmware_slots()` は `%{active: "b", next: "b"}`、validation は `:validated`、Kiosk process が起動した。candidate app failure → StartupGuard/heart reboot → U-Boot fallback を実機確認した。
- p4 は `/dev/mmcblk1p4` から `/root` に ext4 `rw` mount。既存 `/root/persistence-test` は 18 bytes、SHA-256 `92b64473e13834dd44d808890a166f2fab94677835caec8e910810ea6e39d98f`。B fallback と A 修復後も同じ値を確認した。
- B fallback 直後の `Nerves.Runtime.KV.get("nerves_fw_active")` は `"a"` を返したが、`firmware_slots()` と `/proc/cmdline` は B / p3 を示し、`KV.get_active("nerves_fw_uuid")` は B の UUID `6912567a-5a48-5c22-9223-c50ccef5321f` を返した。global active hint は rollback 後も candidate の値が残るため、実際の slot は `Nerves.Runtime.firmware_slots()` と root device で確認する。
- B で稼働中に normal firmware (`essence-civil`, UUID `592f7423-98fa-5fa0-75dd-8b6e69c47ec6`) を標準 `mix upload --firmware` で inactive A に再 upload した。global metadata hint が `a` のままでも fwup は root p3 を検出して A を選んだ。A / p2 は `Valid (A)` として起動し、`firmware_slots()` は `%{active: "a", next: "a"}`、validation は `:validated`、Kiosk process と `lovyangfx_elixir 0.2.0` が確認できた。spare SD は normal firmware で起動し、B の既存 firmware は validated fallback として残した。
- ユーザーが spare SD から再起動した後の IEx 読み取りでも、`firmware_slots()` は `%{active: "a", next: "a"}`、validation は `:validated`、`/proc/cmdline` は root p2、active firmware UUID は `592f7423-98fa-5fa0-75dd-8b6e69c47ec6` と確認した。`/root/persistence-test` は 18 bytes、Kiosk process は起動中、`lovyangfx_elixir` は `0.2.0`。この boot でも p4 の既存データが読める。

#### キー音素材の追加と spare SD 確認

- 既存 Kiosk は `Audio.key()` から `priv/audio/key.wav` を再生する設計だったが、checkout と firmware の両方で素材が欠落し、実機でも `:unavailable` を返していた。
- `examples/hello_kiosk/scripts/gen_demo_audio.py --key-only` を追加し、Open JTalk をインストールしていない環境でも短いキー音を再生成できるようにした。生成した `priv/audio/key.wav` は 48 kHz / 16-bit / stereo / 90 ms、SHA-256 `f66d77ffebd3595b4cb4e6140ec8c32334889b957c5bd4b8a53931553b2aa647`。この素材を通常 checkout と firmware に含め、他の生成音声は引き続き ignore する。
- host logic suite は 19 件成功（1 doctest、18 tests、NIF skip）。Nerves 2 firmware build は成功し、release の `lib/hello_kiosk_brain-0.1.0/priv/audio/key.wav` に素材が含まれた。
- 先行 upload は同じ IP に登録済みの別 SD host key で拒否された。既存 `~/.ssh/known_hosts` は変更せず、既知の spare SD fingerprint `SHA256:Da6nPReIT23lsGGIzLh8yPvEpcuk5YhQfRncSLfcYF4` を確認した一時 known-hosts file で標準 `mix upload` を再実行した。
- 標準 `mix upload 192.168.10.112` が active A の spare SD の inactive B へ firmware UUID `bone-sign` (`10bf1268-5762-584b-f705-3051b0cb7f9e`) を転送した。B は `Valid (B)` として起動し、`firmware_slots()` は `%{active: "b", next: "b"}`、validation は `:validated`。p4 は既存状態を保持している。
- B の IEx で `:code.priv_dir(:hello_kiosk_brain)/audio/key.wav` の存在（17,324 bytes、SHA-256 は生成元と一致）と `Audio.key() == :ok` を確認した。`/root/persistence-test` も 18 bytes、SHA-256 `92b64473e13834dd44d808890a166f2fab94677835caec8e910810ea6e39d98f` で保持された。`Audio.key() == :ok` は音声要求が queue に受理されたことを示す。
- cue-enabled B firmware 上でユーザーが Kiosk の表示と touch 操作を確認し、headphone で key tone を聴取したと報告した。先行報告では USB audio output から聴こえたとのこと。IEx の `Audio.current_card()` は GeneralPlus USB Audio (`1b3f:2008`)、`Mixer.route()` は `:speaker`、音量段階は 10。聴取は確認済みだが、BU26154 内蔵 codec 経由の headphone route と同じかは未確認。
- 同じ B firmware で IEx state は `screen: :touch`、`last_key: 33` を表示した。前の実機では code 34 も Kiosk へ届いており、少なくともこれらの物理 press はイベント処理に到達した。続けてユーザーが上段の 6 navigation key を個別に押し、すべて表示ページと期待どおり対応して動作したと確認した。個々の IEx event code は採取していない。

上段 6 キーの対応は `Kiosk.@bar` に定義されている。IEx state に見えた code 33/34 はこの navigation list 外のキーで、`:touch` screen では未割当キーとして音を鳴らす。ユーザーは現行 B で上段 6 キーを個別に押し、期待どおり動作したと確認した。個々の event code は実機 IEx で採取していない。

| evdev code | Kiosk action | 現行 B の個別押下 |
|---:|---|---|
| 1 | Home | 期待どおり動作（ユーザー確認） |
| 15 | Touch/Key | 期待どおり動作（ユーザー確認） |
| 104 | Demo | 期待どおり動作（ユーザー確認） |
| 109 | BLE sensor | 期待どおり動作（ユーザー確認） |
| 110 | Audio demo | 期待どおり動作（ユーザー確認） |
| 111 | Settings | 期待どおり動作（ユーザー確認） |
| 33 / 34 | Touch/Key 上の未割当キー音 | code 33/34 を観測、ユーザーが key tone 聴取を確認 |

| 項目 | 確認内容 | 状態 |
|---|---|---|
| Nerves 2 A/B | 意図的な app startup failure、StartupGuard 15 分 timeout、heart reboot、B fallback、p4 marker 保持、A 修復、キー音入り firmware を B に upload/validation まで確認 | 一部確認。A は旧 `essence-civil` rollback slot |
| USB mode / network | HOST→NCM boot、`usb0`、NCM SSH/IEx、NCM→HOST boot と Ethernet SSH/IEx を確認。Wi-Fi 正常/誤 PSK/切断、dongle 不在は未試験 | 一部確認 |
| Bluetooth / BLE | Bluetooth Classic/BLE、sensor scan、同時使用と USB dongle 再列挙 | 未実施。`hci0` 不在、status off / scan false |
| Keyboard | 追加キーの evdev code、組合せキー、Kiosk 選択/戻る操作 | 一部確認。physical codes 33/34 が Kiosk に届いた。ユーザーが上段 6 navigation key の個別押下と期待どおりのページ遷移を確認。組合せキーなど他の入力は未確認 |
| Audio / BU26154 | 内蔵 speaker、headphone、mic、USB audio、出力切替 | 一部確認。ユーザーが USB audio output に接続した headphone で key tone を聴取。GeneralPlus USB Audio を検出。BU26154 内蔵 codec、mic、出力切替は未試験 |
| PWM / RTC | PWM 無効/有効時の明るさ・復帰・I2C pinmux、明示 RTC 書込と再起動後の時刻 | 未実施。PWM gate false、RTC は clock unset/read exit 1 |
| UI / persistence | Kiosk process/NIF framebuffer と p4 sentinel 保持を確認。各画面、入力、音、メモ/設定保持 | 一部確認 |

接続前の読み取り baseline はユーザー提供 firmware 上で採取した。現行 Nerves 2 で確認した範囲は上の表のとおり。Kiosk 表示/touch、USB audio output に接続した headphone での key tone、6 navigation key の操作とページ対応はユーザー報告で確認済み。Wi-Fi/BT/BLE 実通信、BU26154 内蔵 codec、PWM 切替、RTC 書込は未実施。

### HOST ↔ NCM 切替と接続状態

Ethernet SSH を保ったまま NCM に切り替え、再接続できるかを確認しようとした。切替前に p1 を read-only mount して参照ファイルを確認し、active HOST DTB を p4 に退避した。

| p1 boot asset | byte 数 | SHA-256 |
|---|---:|---|
| `edsh6exe.bin` | 499,751 | `d26b7b0c35457d386410505cfc707ecfc358ea7131e932aac67f8677da952244` |
| `zImage` | 7,100,328 | `313ca53e692afdc1774841bd3d5dcdb334d8e2cba8c0312af0bda33581672092` |
| `imx28-pwsh6.dtb` (active HOST) | 24,421 | `c45cc5cccd9047f00283aca3e276bedd0f3468f10f55a766dcad20abff0a2df0` |
| `imx28-pwsh6-host.dtb` | 24,421 | `c45cc5cccd9047f00283aca3e276bedd0f3468f10f55a766dcad20abff0a2df0` |
| `imx28-pwsh6-peripheral.dtb` (NCM) | 24,425 | `52e1f9ae546a0c6d582a8f3864396c9b273c5cd55aef6236a0a0720de630b48d` |

- 最初の NCM reboot 後は `192.168.10.112` に到達できなかった。ユーザーが ThinkPad と Brain を USB data cable で直結した後、ThinkPad に `enx8a158b443a01` (`172.31.85.214/30`) が現れ、USB device `SHARP Brain (Nerves)` を確認した。
- `172.31.85.213` に NervesSSH/IEx 接続し、`brain-usb-mode status` は `ncm`、`VintageNet.info()` は `usb0` の `VintageNetDirect` / `:configured` / `:lan`、Brain 側 `172.31.85.213/30` を表示した。`eth0` は `Present: false`、`wlan0` は `Present: false`。
- NCM boot で active slot は `b`、root は `/dev/mmcblk1p3`、p4 は `/root` に ext4 `rw` mount。firmware UUID は `39561c41-5b41-51d1-2624-c2e1fac3fd16`、`lovyangfx_elixir` は `0.2.0`。
- p4 に退避した `/data/hello_kiosk/.p9-active-host.dtb` は 24,421 bytes、SHA-256 は `c45cc5cccd9047f00283aca3e276bedd0f3468f10f55a766dcad20abff0a2df0` で、元の active HOST DTB と一致。
- NCM 接続中に `brain-usb-mode host` は exit status 0 で `host` を返した。再起動前の `status` は稼働中の NCM DTB を読むため `ncm` のまま。その後 `Nerves.Runtime.reboot()` を実行し、NCM SSH は切断した。
- reboot 後、USB NCM link はなくなり、直後は ThinkPad から `192.168.10.112` へ `No route to host` となった。ユーザーが以前の Ethernet/LAN 経路を戻した後に同 IP へ NervesSSH/IEx 接続できた。
- 復帰後の実機では `brain-usb-mode status` が `host`、active slot は `b`、`/proc/cmdline` は `root=/dev/mmcblk1p3`、p4 は `/root` に ext4 `rw` mount。Kiosk process が存在し、`hello_kiosk_brain 0.1.0` / `lovyangfx_elixir 0.2.0` が稼働。
- p4 backup の SHA-256 が active HOST DTB と一致することを確認し、`File.rm/1` は `:ok`、削除後の `File.exists?/1` は `false` を返した。

## 未取得・未実施

- feature branch が参照する Linux/U-Boot fork の全 source/patch、正確な toolchain/config/hash の照合。
- clean Buildroot build、今回の source diff に対する CI。
- Wi-Fi/BT/BLE は現在の firmware で interface/controller が不在。PWM/backlight と RTC 書込みは明示 gate が無効のため試験していない。
- spare SD の型番/個体 ID は未採取。

未確認項目を完了扱いしない。spare SD 上の A/B candidate failure/fallback と修復、Kiosk の表示/touch、key cue の headphone 聴取、上段 6 navigation key の操作確認を記録した。P9 の完了条件を満たした。Wi-Fi/BT/BLE、BU26154、PWM、RTC など未実施項目は後続段階の test table に未確認として残す。
