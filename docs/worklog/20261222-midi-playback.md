# P18 MIDI 再生の移植

2026-12-22 時点の作業記録。移植元は
`/home/mnishiguchi/Projects/kurokouji/hello_kiosk_brain` の
`origin/feature/lid-tablet-mode`。対象は花のワルツの音声・鍵盤表示同期と、電池画面を開いている間の再生継続。

## 実装方針

- `BRAIN_DEMO_MIDI=1` を指定した Brain firmware にだけ MIDI の WAV/ETF を収録する。通常 firmware では素材を staging せず、デモ選択画面にもカードを出さない。
- PW-SH6 の CPU でソフト音源をリアルタイム実行しない。開発ホストで公開譜面から MIDI と WAV を作り、機体では既存 `Audio.play_file/2` とノート列を使う。
- WAV は 22.05 kHz、モノラル、16 bit PCM。収録サイズは 18,243,202 bytes。移植元の約 79 MB の WAV より小さくし、MIDI 機能単独でビルドできるよう video flag から独立させた。
- MIDI 再生中にキー 15 または画面下部の「電池」を選ぶと、音声 Port を Kiosk が保持したまま電池画面へ移る。下部の「デモ」を選ぶと鍵盤表示を再開する。ほかの画面へ移る、電源確認へ入る、または standby に入ると停止する。
- `resume_at/2` による STR からの途中再開は、動画 helper との不要な依存を避け P16 に送る。電池画面からの復帰は再生を継続したまま表示を再開する。

## 素材と権利情報

- 採譜元は IMSLP #369135 / PMLP08586 の Jurgenson 版、タネーエフ編ピアノ譜 (PDF 134〜143 ページ)。採譜テキストと過去の校正記録は `examples/hello_kiosk/scripts/score_tools/waltz_of_flowers/` に置いた。
- WAV は GeneralUser GS v2.0.3 (S. Christian Collins) を用いてホストで生成する。SoundFont 本体はリポジトリや firmware に含めない。NOTICE に出典と録音公開条件を記載した。
- 同梱 WAV は移植元の 48 kHz ステレオ render を `ffmpeg` で 22.05 kHz モノラルに変換したもの。今回 `build_midi_assets.sh` による全工程の再生成は行っていない (Python パッケージと SoundFont が未用意)。
- 再生成には Python の `mido`, `numpy`, `tinysoundfont`、`ffmpeg`、Erlang の `erl` と SoundFont が必要。`GENERALUSER_GS_SF2=/path/to/file examples/hello_kiosk/scripts/build_midi_assets.sh` を実行する。

## 確認状況

この節は各確認を実施した後に更新する。未確認項目を成功扱いにしない。

- [x] `bash -n`、`just app-format`、`just app-check` (87 件: doctest 1 件・test 86 件)、`reuse lint`、`git diff --check`。
- [x] MIDI のみ有効な firmware build を確認。release に WAV (18,243,202 bytes) と ETF (19,504 bytes) が入り、video helper は無い。firmware は 51,397,312 bytes。既存の PW-SH6 Buildroot output を使った firmware build で、System 全体の clean build はこの作業で実施していない。
- [x] 両 flag 無効の firmware build を確認。release から MIDI 素材が外れ、設定は `midi_demo: false`。video helper も無い。firmware は 39,179,569 bytes。
- [x] `make -n all` を MIDI-only / video-only / 両方 on で実行し、各 flag が独立して WAV/ETF と video helper の staging を選ぶことを確認。video-only / 両方 on の firmware build は未実施。
- [x] PW-SH6 (serial `d459321de09c20f2`) に OTA。UUID `d36ac88c-5ae3-5535-abe5-c761c7df0a5c`、slot A、Valid、38 applications started。OTA 転送は 1 分 23 秒。
- [x] IEx で `midi_demo: true`、`MidiDemo.available?() == true`、WAV 18,243,202 bytes を確認。`Audio.available?() == true`、出力カードは `Brain-BU26154`。
- [x] Kiosk に模擬 `{:key, code, :down}` を送って MIDI を開始。状態は `screen: :anim` / `MidiDemo`、`playing: true` となり、`t_prev` と点灯中の鍵盤状態が進んだ。
- [x] 再生中に key 15 で電池画面へ移ると `bg_anim` に MIDI 状態が移り、Audio Port (`#Port<0.259>`) と再生状態を保持。key 104 でデモへ戻ると同じ Port のまま鍵盤表示が再開した。
- [x] key 158 でデモを終了し、Kiosk が `:demo_menu` に戻り、Audio Port が `nil` になった。`/root/midi_play.log` に「開始」「中断」を確認。
- [x] 再生中の模擬蓋 close で standby に入り MIDI 状態と Audio Port が停止し、模擬 lid open で standby が解除された。

## 制約

- 再生速度は MIDI の作業データの暫定 170 BPM に基づく。詳細は曲の README にある採譜・校正記録を参照。
- 端末 clock は `2020-07-25` のまま未同期だった。`PowerLog` の MIDI イベントは同期後の flush を待つ pending queue に入り、`/root/midi_play.log` には端末時刻と起動経過時間で記録された。
- キーと蓋の入力は IEx から Kiosk に送った模擬イベント。物理キー/蓋スイッチの操作、表示の写真確認、実際の聴感、音ずれ、全曲通し再生は未確認。
