# 2026-11-30: hello_kiosk_brain 機能移植の再適用

## 基準と差分

- 移植元: `hello_kiosk_brain-20261129-203547.tar.gz`。
- 移植先: `nerves_system_brain-20261130-203825.tar.gz`。
- 参考: 11/13 のローカル WIP 移植と documentation patch。現行 snapshot にはその移植の大半が入っていない。
- 11/13 の移植先と比べると、現行 snapshot では network camera の module、C helper、テスト、資料と libjpeg 依存が削除されている。
  今回は現行 snapshot を優先し、camera を復活させない。
- `nerves_defconfig` には tinyalsa、BlueZ、BlueALSA、aplay/amixer が既に指定されていた。
  `prepare_brain_hardware` は `restore_brain_rtc`、USB gadget、BT speaker helper を呼ぶ。これらを変更しない。

## 実装の内容

| 領域 | 対応 | 未確認事項 |
|---|---|---|
| Kiosk | 7 ボタン、8 デモカード、設定、音量、BLE、音声 UI | 実機のタッチ座標、遷移、描画負荷 |
| Draw | `fill_triangle` を LovyanGFX へ接続 | pinned dependency での command 正規化 |
| Input / Memo | pen down/move/up と永続メモ | 連続描画、電源断時の末尾、容量上限 |
| Audio / Mixer / Recorder | USB/BT/codec 用アプリコード、設定保存、音声素材なし時の扱い | 音声デバイス、コントロール名、素材、録音 |
| SwitchBot / BtSpeaker | HCI scan / BlueALSA 排他 | USB dongle、firmware、実機の排他制御 |
| WifiConfig / WifiWatch | VintageNet へ委譲、90 秒確認後保存、失敗時旧設定へ戻す | 保存後の再接続、同時操作、失敗時回復、誤 PSK |
| RTC | 手動 Linux 時刻設定、ARMv5 の既存 helper と同じ上限 | 自動 RTC 書込は保留 |
| Battery / Backlight | 5V・電圧・温度、調光 API (既定無効) | 電池残量推定、PWM pinmux |
| Host | hardware child を起動しない | CI で compile/test |

アプリ設定は `/data/hello_kiosk/` に保存し、BT 設定は既存 System helper と同じ `/root/bt_speaker.conf` を利用する。
Wi-Fi の password 一覧は空文字で返し、設定エラーの生データをログに出さない。
充電の直接レジスタ書き込み、旧 SSH daemon、Wi-Fi watchdog、独自 USB reset、旧 boot/crash log (shutdown report 前提) は取り込まない。
調光は `backlight_enabled: true` と sysfs の存在の両方が必要。既定では書き込まない。
元の poweroff/reboot command と System USB helper を維持する。

## 素材とライセンス

世界地図・星表の変換済みデータと出典、生成スクリプトを移植した。音声 WAV、秘密鍵、実験時の生成済み native binary、DTB は移植元からコピーしていない。
`NOTICE.original-demos` と REUSE の注記を追加した。私的実験コードを公開する前には原著作者と配布許諾を確認する。
音声素材を生成・配布するときは flutetunes の編曲や HTS voice の条件を個別に確認する。

## 検証結果

- Python generator: AST parse。shell generator: `bash -n`。
- Git patch clean apply / round-trip、Markdown 相対リンク、camera/充電モジュール参照が残っていないことを確認する。
- host regression test を追加した（描画 command、Wi-Fi 入力検証、時計範囲、host で hardware worker 非起動）。
- この環境には Erlang/Elixir/Mix、dtc がなく、APT index 取得もタイムアウトした。format/compile/test、System build、firmware build、実機検証は未実施。
- したがって今回の差分は WIP。CI の formatter を最初に実行し、compile/test が通ってから別 SD で試す。

## 次に行うこと

[ロードマップ](../feature-port-roadmap.md) に従い、既存機能の回帰確認を先に行う。
その後、7 本の kernel patch の source revision と適用順を確定し、boot asset の再現手順を確立する。

## 2026-12-01 追記

- 移植元の比較基準は `hello_kiosk_brain` の `4a28d18`。VintageNet は設定値が同じ場合に保存を省略するため、適用と接続確認の後に VintageNet の永続化 backend へ正規化済みの設定を保存する。アプリ内の設定変更を直列化し、確認や保存に失敗した場合は以前の設定を再適用する。
- メモは最大 128 KiB。最後のレコードが途中で途切れた場合は次回の保存で修復する。起動トレースは `/data/hello_kiosk/boot.log` に保存し、64 KiB で 1 世代ローテーションする。
- 固定 release の Linux は `a9f534c7f53e7ee6bb2cb3581fd471cc964f1601`。Bootlin ARMv5 GCC 14.3.0 で、キーボード 2 本、BU26154 3 本、PWM 1 本の patch を適用した bundle を作成した。HOST と NCM の展開後の差分は USB0 の `dr_mode` のみ。手順は [boot assets](../../boot/README.md)。
- Elixir 1.20.2 / OTP 29.0.5 で host の 10 件、`scripts/check.sh`、既定・実験用 bundle での `scripts/check_fwup.sh` が通過。ローカル System と両方の Brain firmware をビルドした。fwup テストではディスクファイルへの書き込みと HOST/NCM の切り替えを確認した。
- 実機の旧 firmware で Ethernet SSH/IEx、slot A 起動、p4 の `/root` mount、USB Audio の列挙を確認。slot B と FAT p1 のバックアップは展開サイズと gzip の検査を通過。更新開始時は Ethernet で到達できず、`mix upload` は転送前に終了した。新しいアプリと kernel の起動、実機の A/B 往復、画面、音声、周辺機器の検証は未完了。
- 充電・スタンバイ・RTC 書込は安全性の確認、遠隔更新は配備先と認証・署名の設計が残る。音声素材を公開する場合は素材ごとに再配布条件を確認する。

### 実験元との動作差と再検証

- 実験元の先端は `4a28d18`。直近の矢印キーでのデモ選択、再起動の確認画面、手書きメモは移植済み。再起動と電源断は Nerves.Runtime に委譲し、erlinit への通知後に VM を正常終了する。
- 固定 kernel の `brain_defconfig` は Bluetooth が無効だった。実験用 bundle で Bluetooth Classic・LE・USB・Realtek 対応を組み込み、HOST/NCM の DTB 差分と fwup の検査を通した。実機ではスピーカー設定が p4 にあるため、Kiosk から mount 後にも起動 helper を呼ぶ。
- 実験元と同じ起動音・タッチ音・キー音、花火効果音、文字と時計の音声素材をローカル firmware に入れた。「パパパの二重唱」の WAV とタイムラインは実験元の checkout にも無く、利用には別途素材が必要。
- 実機への `mix upload` で slot B に新 rootfs を書き込み、B を読み取り専用で mount して音声 module と WAV を確認した。初回の起動は slot A に自動復帰した。crash dump の先頭に Erlang Heart の `init_handshake` 中の終了が記録された。Heart の起動猶予を 90 秒に設定した `MIX_ENV=prod` で再試行し、Ethernet SSH、B 起動、B の validation を確認した。
- B で入力イベントを送信し、ホーム、タッチ/キー、BLE、音声、設定、Wi-Fi、USB、音量、デモ選択、利用可能な 7 デモの往復を確認した。GeneralPlus USB Audio Device で ALSA の再生・録音は exit 0。mono の長時間再生は tinyplay が拒否したため、該当経路を `aplay plughw` に変更した。
- ペン入力でテスト用の 1 画を保存し、メモを開き直して確認した。Kiosk の確認画面から再起動を要求した後は Ethernet に到達できず、再起動後の保持確認とテスト用メモの消去は保留。実機には既定 kernel で rootfs のみ更新し、USB Bluetooth・PWM・BU26154 対応 build は予備 SD 向けに生成した。
- 時計設定の RTC 書き込み、電池充電、旧設定・メモの移行、起動理由・前回終了の診断履歴は実験元との動作差として残る。USB Bluetooth、PWM、BU26154、追加キーの確認には実験用 boot bundle を書いた予備 SD が必要。

### RTC・既存データ・全デモの追試

- Ethernet 復帰後に B の起動を確認した。前回のテスト用メモは再起動後も SHA-256 が一致したため消去した。
- 初回起動で旧 `/data/kiosk_settings.term` と `/data/memo_strokes.bin` を移行する。元のファイルと既存の移行先を保持し、移行後に消去したメモを次回起動時に復元しない。旧設定内の未知のキーは対応するキーの復元を妨げない。
- System の `brain-rtc` は PW-SH6 の Device Tree と kernel RTC 無効を確認する。実機の未設定 RTC に現在時刻を設定し、読み戻した秒が進むことを確認した。CE/JST 変換、busy、kernel 所有時の拒否、UNIX 時刻の範囲はホストで模擬レジスタを使って確認した。`BRAIN_KIOSK_RTC=1` で手動設定と同期済み NTP 更新を書き込める。電源断後の保持と NTP からの書き込みは未確認。
- 実機を B で再起動し、NTP が未同期の状態で RTC と Linux の時刻差が 0 秒になることを確認した。
- 起動ログに前回終了と電源投入要因を記録し、Erlang crash dump を 3 世代保存する。終了直前には電源レジスタを読み取り、充電の状態を調べる手がかりにする。
- `papa_link/pplp_master_fw` に二重唱の WAV とタイムラインを発見した。実験元の資料と同じ 38,683 ms、歌 57 イベントの組み合わせをローカル firmware に組み込んだ。
- System、既定 kernel のテスト firmware、PWM・RTC 書き込みを有効にした実験用 kernel の予備 SD firmware をビルドした。ホストの 12 件が通過した。
- 実機で B から A に戻し、`mix upload` で新しい B を確定した。旧メモの移行前後で SHA-256 が一致し、表示用の stroke も確認後にテストファイルを消去した。mono WAV は Kiosk の再生 API で exit 0。二重唱は再生開始からクレジットまで進んだ。
- 最終の予備 SD firmware で fwup のディスクイメージへの書き込みを実行し、kernel、両 DTB、RTC helper、二重唱素材の同梱を確認した。
- 充電制御には電池温度、実際に流れる充電電流、異常時停止の回路と検証記録が必要。

### 予備 SD の初回起動

- 実験用 kernel の firmware を 14.6 GiB の予備 SD に書き込み、実ファイルを照合した。実機では Nerves の起動を確認できなかった。
- 返却後も kernel、DTB、loader と slot A selector が書き込み時の内容に一致した。p2 は ext4、p4 はファイルシステムの署名が無かった。起動が止まった箇所は未確定。
- 予備 SD の p1 だけを変更し、実験用 kernel と DTB を退避して固定 release の組み合わせへ戻した。同じ SD、loader、slot selector、rootfs を使う対照試験とした。
- 元の SD の slot B で動作した firmware `6912567a-5a48-5c22-9223-c50ccef5321f` を、固定 kernel のまま `complete` で予備 SD に書き込んだ。書込み検証に加え、p1 の全ファイルを読み直して照合した。この構成でも予備 SD から起動できなかった。
- 元の SD は読み取り専用で調査した。予備 SD 用イメージとの比較で、MBR のブートコード、パーティション開始位置、FAT の構成、loader、kernel、DTB が一致した。両イメージの Nerves と U-Boot の環境 CRC は正常で、元の SD は B、予備 SD 用イメージは A を選択する。
- 元の SD の p4 には ext4 があり、二度目の起動失敗後も予備 SD の p4 は空だった。Nerves の初回フォーマット待ちを切り分けるため、予備 SD の p4 のみを元の SD と同じ ext4 機能で初期化した。Nerves の既定 UUID と 4096 バイトのブロックを使用し、実カードで `e2fsck -fn` が通過した。
- p4 の初期化後も純正の辞書画面が起動した。予備 SD の p2 と p4 はどちらもマウント回数が 0 だった。予備 SD の FAT から `edsh6exe.bin` のディレクトリエントリと 977 クラスタを読み出し、元の SD と開始セクタ・連続配置・内容が一致することを確認した。次回の起動に向けて、予備 SD の `uEnv.txt` に一時的な画面表示と 3 秒の待機を追加した。U-Boot の表示と純正画面でのカード認識を確認する。
- 診断用の設定を付けた最初の予備 SD でも同じ症状だった。別の 16 GB 予備 SD に同じ firmware と診断設定を書き込み、p4 を同じ ext4 機能で初期化した。書き込み検証、p1 の起動ファイル照合、p4 の `e2fsck -fn` が通過した。
- 2 枚目の予備 SD でも純正画面が起動し、元の SD に戻すと正常起動した。元の SD から先頭 577 MiB を読み取り専用で取得し、MBR、両ブート環境、p1、p2、p3 を 2 枚目の予備 SD にコピーした。実カードから 605028352 バイトを読み戻し、全バイトの一致を確認した。p4 は予備 SD の空の ext4 を使い、識別用ラベル `PW-SH6-SPARE` を付けた。`e2fsck -fn` が通過した。
- 複製した予備 SD で実機が起動した。Ethernet 経由の SSH で、p4 のラベル `PW-SH6-SPARE`、slot B、firmware `6912567a-5a48-5c22-9223-c50ccef5321f`、固定 kernel `6.1.70-ga9f534c7f53e` を確認した。Kiosk のプロセスが起動し、p4 は `/root` に書き込み可能な状態でマウントされた。`complete` で書き込んだカードが純正画面に戻った原因は未確定。

### 標準 `mix burn` の切り分け

- 上記の複製で起動した予備 SD に対し、通常の `MIX_TARGET=brain mix burn` で同じ firmware を書き込んだ。実カードから partition table、両ブート環境、loader、kernel、DTB、slot A selector を読み戻して照合した。p4 は空で、起動時の自動初期化を実機で確認する。
- 同容量のファイルへの書き込みと実カードを比較すると、先頭 1 MiB の差分は p4 の legacy CHS 終端フィールドだけだった。LBA の開始位置とサイズは一致した。`fwup` 1.17.1 の `lba_to_chs` は表現範囲外では出力を設定しない。この差が PW-SH6 の起動に影響するかは未確認。
- 標準 `mix burn` で書いた予備 SD で実機が起動した。Ethernet 経由の SSH で、slot A、`root=/dev/mmcblk1p2`、firmware `6912567a-5a48-5c22-9223-c50ccef5321f`、固定 kernel `6.1.70-ga9f534c7f53e`、Kiosk の起動を確認した。書き込み直後に空だった p4 は初回起動で ext4 に初期化され、`/root` に書き込み可能な状態でマウントされた。

### IEx とネットワークカメラ

- NervesSSH の IEx に `status()` と `restart_kiosk()` を追加した。Kiosk の遅延起動は維持し、画面プロセスを既存の application supervisor で管理する。
- `main` のネットワークカメラを取り込んだ。下部バーの「カメラ」をタッチして開く。追加したデモ、BLE、音声、設定には既存の物理キー割り当てを使う。
- JPEG 有効の System、既定サイズの firmware、実機試験用の 128 MiB rootfs firmware をビルドした。ホストの 17 件と、既定・実験用 boot bundle の fwup 検査が通過した。
- 予備 SD の A から更新し、実機で固定 kernel のまま B `fbd29d01-1ee0-5057-45cf-415cd0a6a1c5` の確定を確認した。ローカル HTTP 経由で JPEG を表示した状態で IEx から Kiosk を再起動し、同じ SSH セッションを維持したまま新しい画面プロセスでホームに戻った。カメラの描画は停止し、音声と入力のプロセスは継続した。

## 2026-12-02 起動時の復旧設定とデモ音源

- [PR #49](https://github.com/piyopiyoex/nerves_system_brain/pull/49) の VM 終了時の再起動と 4 秒の正常終了待ちを Kiosk firmware に適用した。System の立ち上げ用 shell を元に、Nerves の設定マージで Kiosk 用に上書きする。終了レポートと `prepare_brain_hardware` を生成済み firmware に確認した。USB0 の役割判定、gadget の `ln`、Wi-Fi の管理は既存の DTB、BusyBox、VintageNet の構成を使う。
- Nitech の Open JTalk 音声モデルと、歴史的な《魔笛》の譜面の抜粋から、開発ホストで音源を生成する手順を追加した。生成した WAV 144 件の 48 kHz / 16-bit 形式、36 秒の二重唱 WAV と 42 イベントのタイムラインを照合した。標準 firmware で読み上げ、時報、操作音、花火、二重唱の素材と `NOTICE` の同梱を確認した。
- Elixir のホスト試験 18 件が通過した。

### 予備 SD での実機追試

- Ethernet の NervesSSH `fwup` subsystem で B から A へ更新した。A `aff383a4-8485-5c9f-ae71-a907a205686b` が起動して `validated` になった。
- 実機上の WAV 144 件、二重唱タイムライン、`NOTICE` の SHA-256 をビルド入力と照合した。GeneralPlus USB Audio Device (`1b3f:2008`) で、時報の読み上げとチャイム、アルファベット、花火、タッチ効果音の再生が exit 0 で完了した。二重唱は Kiosk のデモ選択から再生し、exit 0、クレジット表示、ホーム復帰を確認した。聴感と映像の同期は目視・聴取していない。
- VM を `:erlang.halt(17, flush: false)` で終了させると手動操作なしで再起動し、A の Kiosk と SSH が復帰した。終了レポートには `Intentional exit: no`、`Erlang exit status: 17`、`Shutdown action: restart` が残った。
- SSH の IEx で `Nerves.Runtime.reboot/0` を待つ実行方法では 4 秒と 10 秒の両方で正常終了待ちが時間切れになった。SSH を閉じてから再起動する試験では、約 8 秒で正常終了した。
- 10 秒の終了待ちを組み込んだ firmware `aa34ba1a-f4b9-559a-6c48-c9d5597e9f6c` をスロット B に更新して確定した。USB 音声と二重唱の再生を再確認した。Kiosk の電源メニューからの再起動は 9.915 秒で正常終了した。終了待ちに余裕を持たせるため、Kiosk firmware の上限を 15 秒に変更した。
- 最終 firmware `4fb3c064-ba4e-56c6-8007-5ac187f83179` をスロット A に更新して確定した。音源一式の照合、USB 再生、二重唱のクレジット表示とホーム復帰を再確認した。Kiosk の電源メニューからの再起動では VM が 12.015 秒で正常終了し、同じスロットの Kiosk と SSH が復帰した。
- 最終 firmware でも同じ方法で VM を強制終了した。SSH は切断され、IPv4 と IPv6 の両方で再接続できなかった。実機の画面写真では U-Boot がスロット A を選び、SD からの kernel と DTB の読み込み、および DTB の再配置が `OK` だった。後続の `Starting kernel ...` は表示されず、Linux への制御移行は確認できなかった。 [固定版 U-Boot の DTB 再配置処理](https://github.com/brain-hackers/u-boot-brain/blob/e8fc0d0cf39d9cd06245ef1777d1cf54258e5cb6/common/image-fdt.c#L208-L219)
- 本体の物理リセットボタンを押すと、同じ予備 SD のスロット A から最終 firmware が起動した。A の `validated` 状態、Kiosk、Ethernet SSH、USB 音声出力の認識を確認した。保存された終了レポートの `Intentional exit: no`、`Erlang exit status: 17`、`Shutdown action: restart` は、VM の異常終了を `erlinit` が検知し、再起動を要求したことを示す。この試行では Kiosk までの復帰に物理リセットが必要だった。U-Boot の表示が止まった原因は未特定。
