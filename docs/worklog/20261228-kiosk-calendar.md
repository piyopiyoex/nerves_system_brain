# 2026-12-28 入力復旧と日付別手書きメモ

[移植差分](20261228-port-review.md)を基に、`examples/hello_kiosk` へ実装した。以降の予定は[ロードマップ](../feature-port-roadmap.md)を参照。

## 操作手順

1. 「デモ」から「カレンダー」を開く。日本時間の今日を枠で、選択日を緑で示す。時刻が設定可能な範囲外なら案内を表示し、2024 年 1 月から始める。ネットワーク接続は不要。
2. 日付をタップするか、左右で 1 日、上下で 1 週移動する。キー 104 と 109 で前後の月、決定で今日に移動する。時刻が有効なら日付変更時に今日の表示を更新する。別の日を選択中は選択を維持する。
3. 「メモ」またはキー 15 で選択日のメモを開く。ペンを離すと 1 画ずつ保存する。「戻る」で月表示に戻り、保存済みの日に黄色い点が付く。「消去」は開いている日のファイルだけを削除する。カレンダーからは「戻る」でデモ一覧に戻る。
4. 日付別の保存先は `/data/hello_kiosk/memo-YYYY-MM-DD.bin`。従来の「お絵描きメモ」は `memo_strokes.bin` を使い続ける。上限は各 128 KiB。読取エラーや不正なレコードを検出した場合はペン入力を止め、「消去」を「再読込」に変更する。電源断などで途中までしか書かれていない末尾は次の保存で修復する。

## 診断

- `/root/unit_name` に 12 文字以内の機体名を 1 行で置く。文字、数字、空白、ピリオド、ハイフン、下線を使える。ホームは Kiosk 起動時に読み、未設定や不正な内容では「未設定」とする。IEx の `HelloKioskBrain.DeviceReport.snapshot()` は呼び出し時の名前、firmware UUID、稼働秒数、入力統計、履歴保存状態、姿勢とタッチ監視の集計を返す。
- standby から active に戻ると、専用のスイッチ入力デバイスで EVIOCGSW を 300 ms 間隔で 2 回読む。両方のスイッチが一致し、その間に別の通知が届かなければ、読み取り結果で状態を補正する。`posture.resync_count` は補正回数。端子の直接読み取りは行わない。
- TouchWatch は既定で従来どおり 1 回ずつ再測定する。実験用に `config :hello_kiosk_brain, rapid_touch_recovery: true` を設定した場合だけ、20 ms 後に再確認し、同じチャネルと IRQ 数が続く間は最大 48 回まで書き込む。上限後は通常監視へ戻る。`touch.kicks` は書き込み成功回数、`touch.cleared` は検出許可が戻った回数。物理タッチの復帰は別に確認する。試行終了時に `/data/hello_kiosk/touch_watch.log` に回数と結果を記録する。

## 検証記録

- Elixir 1.20.2 / OTP 29。アプリのディレクトリで `MIX_TARGET=host mix format --check-formatted` と `MIX_TARGET=host mix test` が成功（162 件、うち doctest 1 件）。模擬レジスタで 15 回後の検出復帰、上限と異常終了、模擬通知で姿勢補正と古い結果の破棄を確認した。2024 年の全 366 日のタップ位置、閏日、日付変更、日別ファイルの独立性、読込・追記失敗からの復帰も試験した。
- 既存のローカル System でリポジトリ直下の `just kiosk-firmware` と `just kiosk-check` が成功。後者は一時イメージの検査。System の再ビルドは行っていない。
- 更新前の PW-SH6 に USB ネットワークから SSH 接続し、slot B、UUID `c4a93ee4-046f-5e62-fab9-3ff8aa15a41b`、待機中、TouchWatch は通常状態（566 回確認、再測定 0 回）を観測した。SD、給電条件、boot bundle revision は未確認。新機能の実機確認は別途行う。

## PW-SH6 への OTA と画面確認（b6ff480）

- USB ネットワークで接続した上記の機体で、slot B が Valid、充電制御が有効であることを確認し、`BRAIN_KIOSK_CHARGER_CONTROL=1 mise exec -- just upload 172.31.85.213` を実行した。再起動後は slot A、UUID `7c80e3d4-177b-5698-58a4-2fedeb9dd9d9`、`Nerves.Runtime.firmware_valid?()` は true。充電制御は有効。共有 boot assets は変更していない。
- IEx から Kiosk にキー 104、タッチ (680,310) を送り、デモ一覧から月表示に移動した。2028 年 2 月に移動後、(310,330) で 29 日を選び、右・左で 3 月 1 日と 2 月 29 日を往復した。キー 15 で MemoDemo を開き、(780,450) で同じ日へ戻った。854×480 の framebuffer で 29 日の選択と下段のボタンを確認し、ホームに戻した。物理入力、液晶の目視、実機での筆跡保存は未確認。
- 起動直後は UNIX 秒が 62 で、月表示は時計未設定の初期値になった。その後の端末日付は日本時間 12 月 23 日、ホストは 12 月 28 日。RTC 読み取りは終了値 1、`NervesTime.synchronized?()` は false。日付が有効範囲に入っても正確とは限らない。時計の手動設定は行っていない。

## ローカル予定と時刻の案内（a7b437e まで、実機未転送）

`/data/hello_kiosk/calendar.ics` に UTF-8 のファイルを置き、月表示で日を選んで「予定」またはキー 110 を押す。開くたびに別プロセスで読み、7 件ずつ表示する。矢印、キー 104 / 109 または下段のボタンでページを移動し、「月表示へ」で戻る。外部通信やファイルへの書き込みは行わない。

```text
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
DTSTART;TZID=Asia/Tokyo:20280229T090000
DTEND;TZID=Asia/Tokyo:20280229T093000
SUMMARY:打ち合わせ
END:VEVENT
END:VCALENDAR
```

- 最大 128 KiB、先頭 256 件、予定の長さは 31 日まで。終日、UTC、日本時間、タイムゾーン指定なし（日本時間扱い）、日次・週次の INTERVAL / COUNT、EXDATE に対応。終日の終了日は含めない。月次、UNTIL、BYDAY、個別変更などには未対応。読み飛ばした予定があれば注意を表示する。個別変更を元の系列に反映できないため、元の日時が残ることがある。
- 時計が有効範囲内でも NTP 未同期と同期状態不明を区別して月表示に案内する。選択した日付を確認してメモを開く。
- ホストの書式検査と全 168 件の試験が成功。`BRAIN_KIOSK_CHARGER_CONTROL=1 mise exec -- just kiosk-firmware` と `mise exec -- just kiosk-check` が成功。実機は上記の b6ff480 のまま。

## USB 直結時の時計の診断

同じ PW-SH6 の slot A で `just clock-status` を実行した。端末の Linux 時計はホストより約 486,435 秒遅れていた。VintageNet は `:lan`、NTP は未同期で最終同期記録なし。RTC 書き込み設定は無効。`/usr/bin/brain-rtc read` は `brain-rtc: clock unset` を返した。これだけでは RTC の故障や電源断による保持失敗とは判断できない。

実機の NervesTime は FileTime を使用していた。保存ファイルの更新時刻は UNIX 秒 1797962212。端末時刻 1797962993、稼働時間 800.3 秒から、起動約 19 秒後に保存時刻を採用したと考えると整合する。FileTime はファイルの更新時刻を使うため、電源が切れていた時間は補えない。ホスト時刻との差は SSH の実行前後に取得した秒から求める。

- `f2dedd0` で `HelloKioskBrain.BrainClock.diagnostics()` と `DeviceReport.snapshot().clock` に Linux 時刻、RTC 読取結果、書込設定、NTP 状態をまとめた。RTC の未設定とロック失敗、レジスタ使用不可、機種条件不一致を区別する。未知の読取エラーは初期化の対象から外した。
- `just clock-sync-linux` は NTP 同期済み、または RTC 書き込み有効なら補正せず終了する。差が 2 秒以内なら設定を省く。補正後の端末時刻と SSH 終了時のホスト時刻の差が 2 秒を超える場合も失敗とする。通信遅延で確認に失敗しても時計が変更されている場合があるので、再実行前に `just clock-status` で確認する。
- Elixir 1.20.2 / OTP 29 のホストで書式検査、全 171 件、ShellCheck、模擬 SSH の補正条件と結果判定を確認した。既存 System と `BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0` で `just kiosk-firmware`、`just kiosk-check` が成功。実機では状態取得だけを行い、診断版の OTA と時計の変更は行っていない。

### Linux 時計の補正と再確認

同じ PW-SH6 の slot A で、NTP 未同期、RTC 書き込み無効を確認し、`just clock-sync-linux` を実行した。設定結果は `:ok` だったが、直後の `System.system_time(:second)` は補正前と同じ約 486,435 秒の遅れを示した。再設定せずに再確認すると、`System.os_time(:second)`、`System.system_time(:second)`、`/bin/date +%s` は一致し、ホストとの差は −1 秒だった。カレンダーの日本時間は 2026-12-28、ハードウェア RTC は引き続き未設定、firmware は Valid。

補正判定と診断の Linux 時刻を `System.os_time(:second)` に変更した。修正後の再実行は `already_close` で書き込みを省き、時刻差は −1 秒だった。ShellCheck、書式検査、ホスト試験 171 件が成功。修正後の大きな時刻差での再試験と再起動後の保持確認は行っていない。

## 繰り返し予定の変更と読込中断（1c1db7e）

`1032f68` で個別変更と取消、`b5633a9` で終了日時と複数曜日を追加した。上記の初版から対応範囲が変わった。次の例では月・水の朝会のうち、12 月 28 日だけを 10 時半に変更し、30 日を取り消す。元の時刻で照合するため、変更後の DTSTART を RECURRENCE-ID に入れない。

```text
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:meeting@example.invalid
DTSTART;TZID=Asia/Tokyo:20261221T090000
RRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20261230T000000Z
SUMMARY:朝会
END:VEVENT
BEGIN:VEVENT
UID:meeting@example.invalid
RECURRENCE-ID:20261228T000000Z
DTSTART;TZID=Asia/Tokyo:20261228T103000
SUMMARY:朝会（時刻変更）
END:VEVENT
BEGIN:VEVENT
UID:meeting@example.invalid
RECURRENCE-ID:20261230T000000Z
STATUS:CANCELLED
END:VEVENT
END:VCALENDAR
```

- UNTIL と同じ時刻に始まる回を含める。COUNT とは併用しない。週次の BYDAY は DTSTART の曜日を含める。週の起点は WKST で指定でき、既定は月曜。UTC の曜日は日本時間に直す前に判定する。
- 月次・年次、日次の BYDAY、RANGE=THISANDFUTURE、同じ回に対する複数の更新の新旧判定は未対応。未対応の変更を読み飛ばすと、変更前の予定が残る場合がある。
- 予定画面を閉じるか、読込開始から 5 秒経過すると処理を中断する。時間切れ後や別の日の画面に届いた応答は破棄する。
- Elixir 1.20.2 / OTP 29 で書式検査と全 180 件のホスト試験が成功。うち `14a2871` で上限と週の起点に関する試験を追加した。既存のローカル System で `BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0 mise exec -- just kiosk-firmware` と `mise exec -- just kiosk-check` が成功。

### PW-SH6 での検証

- `1c1db7e` を上記の設定で USB ネットワークから OTA 転送した。slot B、UUID `3c721c84-a0a5-50ff-994a-86552c3adb08`、Valid、充電制御有効、RTC 書き込み無効。ハードウェア RTC は未設定で NTP は未同期。SD の型番、給電条件、boot bundle revision は未確認。
- 既存の `calendar.ics` がないことを確認し、上記の例を排他作成した。SSH のコマンドに日本語を直接埋め込むと文字化けしたため、ホストの UTF-8 データを Base64 で渡し、端末で復号して再試験した。IEx のキー 110 とタッチ (775,30) で 28 日は 10 時半の 1 件、30 日は 0 件と確認した。framebuffer でも NTP 未同期の案内と「朝会（時刻変更）」を確認した。物理入力と液晶の目視は未実施。
- 2020-01-01 09:00 開始、毎週月・水・金の 256 件を 131,072 bytes に調整した。実機 IEx で `:timer.tc(fn -> HelloKioskBrain.LocalAgenda.day(HelloKioskBrain.LocalAgenda.parse(data), ~D[2026-12-28]) end)` を実行し、全件取得に 1,749、1,888、2,022 ms を要した。空の VCALENDAR は約 3 ms、上限を 1 byte 超えるとエラー 1 件。いずれもファイル I/O と描画を含まない。
- 同じ上限サイズのファイルで、読込開始直後にキー 158 で戻り、106 で翌日に移動した。読込プロセスの終了をモニターで確認し、2.1 秒後にも Kiosk は同じ PID で翌日の月表示を維持していた。内容を照合して試験ファイルだけを削除し、ホームへ戻した。

### 起動直後の日付表示（3ebe694）

Linux 時刻が UNIX 秒 1798450018 まで復元された時点で BEAM の `System.system_time(:second)` は 61、カレンダーは 2024 年 1 月の仮表示だった。約 12 秒後の再確認では両時計が一致した。日付の取得、ヘッダー、時刻設定の初期値に `System.os_time(:second)` を使い、時刻復元前に利用者が別の日へ移った場合は選択を維持するよう変更した。ホストの書式検査と全 181 件の試験、同じ設定での firmware ビルド、一時イメージ検証が成功。時計表示の修正版は実機未転送。

後続の OTA 後に `System.os_time(:second)` が UNIX 秒 1798451685、カレンダーの日付が 2026-12-28 であることを確認した。実機は slot B / Valid、充電制御有効、RTC 書き込み無効。Linux 時刻からの表示を確認したが、液晶の目視は未実施。


## 日付移動時の解析再利用とキャッシュ

予定一覧を開いたときの ICS 解析結果を画面状態に保持し、前日・翌日へ移るときは対象日の予定だけを抽出する。さらに一覧を表示している間は日別結果を直近31日分まで保持する。画面を閉じて開き直したときはファイルを読み直すため、外から編集した内容も反映する。読み込み中の画面終了と 5 秒の上限は維持する。

ホスト試験は全183件が成功し、書式検査も成功した。テストで読み込み関数を画面内の日付移動時に再度呼ばないこと、31日を超えた古い結果を破棄して直近の日付を再利用すること、画面を開き直すと変更後のファイルを読み直すことを確認した。`BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0` で firmware ビルドと `just kiosk-check` が成功した。

PW-SH6 では firmware UUID `9c5ce81f-0026-576e-53ad-b088a63b21ad` を slot B へ OTA し、slot B が Valid、充電制御有効、RTC 書き込み無効を確認した。端末の Home からデモ・カレンダー・予定画面へ通常の Kiosk キー／タッチイベントを送って検証した。正確に131,072 bytes、日次繰り返し予定256件の ICS で20日進み、続けて20日戻ったとき、前進操作の中央値は210 ms（最大312 ms）、キャッシュに戻った操作の中央値は101 ms（最大136 ms）だった。測定後は Home に戻り、内容が一致する試験ファイルを削除した。物理キーと液晶表示の目視確認は行っていない。

## 月次・年次の繰り返し予定

`FREQ=MONTHLY` は DTSTART と同じ日付、`FREQ=YEARLY` は DTSTART と同じ月日を使う。`INTERVAL`、`COUNT`、`UNTIL`、`EXDATE` を適用し、存在しない日付（例: 月末31日や非うるう年の2月29日）は飛ばして COUNT に数えない。前の月・年に始まった予定が選択日に続く場合も表示する。月次・年次の `BYDAY`、`BYMONTHDAY`、`BYMONTH`、`RANGE=THISANDFUTURE`、同じ回に対する複数更新の新旧判定は未対応。

ホストで書式検査と全189件の試験が成功した。月末31日、月次29日のうるう年・平年、隔月、回数と終了日時、除外日、翌日に続く予定、年次のうるう日を確認した。`BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0` の firmware build と `just kiosk-check` が成功した。

PW-SH6 へ UUID `9c3a1d97-9084-5573-d8f6-cb7478405e0d` を OTA し、slot A / Valid、充電制御有効、RTC 書き込み無効を確認した。実機 IEx で3系列の ICS を解析し、月次・年次の12日付について期待する結果を確認した。月末31日の COUNT、非うるう年の月次29日、年次うるう日と INTERVAL を含む。液晶表示と物理入力は未確認。

## 同じ繰り返し回への複数更新

同じ UID と RECURRENCE-ID を持つ変更が複数ある場合、SEQUENCE が大きいものを採用し、同じ SEQUENCE なら DTSTAMP が新しいものを選ぶ。同順位なら ICS 内で後に現れた変更を採用する。SEQUENCE の省略は 0、DTSTAMP の省略は未設定として扱う。

ホスト試験では、後の日付の DTSTAMP を持つ低い SEQUENCE より高い SEQUENCE を優先すること、同じ SEQUENCE では新しい DTSTAMP を優先すること、両者が同じ場合はファイル内の後の変更を採用することを異なる入力順で確認した。Elixir 1.20.2 / OTP 29 で書式検査と全190件のホスト試験が成功した。

`BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0` で firmware build と `just kiosk-check` が成功。UUID `811fc44c-f375-5674-72c4-ea8a16ca0c45` を PW-SH6 の slot B へ OTA し、Valid、充電制御有効、RTC 書き込み無効を確認した。実機 IEx で2通りの VEVENT 順を使い、2月29日の元予定が除外され、3月2日に順位規則どおりの振替予定だけが表示されることを確認した。実機ファイルの作成・変更は行っていない。液晶表示と物理入力は未確認。

## 月次・年次の序数付き曜日

月次では `BYDAY=1MO` など単一の序数付き曜日、年次では `BYDAY=1MO`（年内の序数）と `BYMONTH=11;BYDAY=4TH`（指定月内の序数）に対応する。5回目が存在しない月・年は飛ばし、COUNT に数えない。DTSTART が指定パターンに合わない系列、序数なし・複数の BYDAY、複数 BYMONTH、BYMONTHDAY、RANGE=THISANDFUTURE は未対応として読み飛ばす。曜日と序数の扱いは [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10) に従う。

ホスト試験で月末金曜、月次の5回目、年次の第4木曜、年内の第1月曜、COUNT と未対応規則を確認した。Elixir 1.20.2 / OTP 29 で書式検査と全192件の試験が成功した。256 件の月次5回目予定を含む ICS の解析はホストで334 msだった（日時抽出・描画を含まない）。

`BRAIN_KIOSK_CHARGER_CONTROL=1 BRAIN_KIOSK_RTC=0` で firmware build と `just kiosk-check` が成功。UUID `48f1b31b-4693-5446-9168-6ebdefd3ccbe` を PW-SH6 の slot A へ OTA し、Valid、充電制御有効、RTC 書き込み無効を確認した。実機 IEx で毎月最終金曜、11月第4木曜、年内第1月曜の予定と COUNT 後の終了を確認した。ICS はメモリ上で解析し、端末ファイルは変更していない。物理キーと液晶表示の確認は未実施。

## 2026-12-29 境界日の修正と本体診断

上記の slot A の確認後、年末から逆に数える序数の符号と、UTC の予定が日本時間で翌日に移る場合の基準日を修正した。月次の BYMONTH は無視せず警告対象とした。年末から2番目の月曜と、UTC の最終金曜が日本時間で翌月に入る例を含めてホスト試験193件が成功した。

本体診断の「キー応答」ではホームとタッチの往復を方向・起動時期ごとに分け、20件までの残数を表示する。20件以上でも実件数を示す。入力元の自動識別や版をまたぐ比較は未実装。examples/hello_kiosk で mix format --check-formatted と mix test（194件）が成功した。既存 System と上記の充電・RTC 設定で just kiosk-firmware と just kiosk-check が成功した。System の再構築と CI は未実施。

PW-SH6 に USB NCM で UUID `edf76735-0ffe-53c7-9a4c-f4e7f48c839a` を OTA し、Valid、充電制御有効、RTC 書き込み無効を確認した。SSH で上記の2系列の 2025-12-22 と 2024-06-29 を照合した。診断用の模擬集計で1件の行は「あと19件」、未計測の3行は「あと20件」となった。物理操作と液晶の目視、給電条件、SD 型番、boot bundle revision は未確認。
