# 花のワルツ: タネーエフ編ピアノ譜からの採譜

原典はチャイコフスキー《くるみ割り人形》の「花のワルツ」をタネーエフが編曲した Jurgenson 版ピアノ譜
(IMSLP #369135 / PMLP08586、パブリックドメイン)。対象は PDF 134〜143 ページ。

## 採譜データ

- `p134.txt` 〜 `p143.txt` は各ページの手入力採譜。行の形式は `part 小節 拍 音名 音価` で、`part` は `rh` または `lh`、和音は `+` で音名をつなぐ。
- `meter`, `tempo`, `bars`, `order` はページ先頭に置くメタデータ。`order` は演奏する小節範囲の順で、反復や括弧の展開を表す。
- 小節番号、臨時記号、音部記号の変更、8va、複数声部には採譜時の注意を要する。譜面を校正するときは必ず原典画像を根拠にし、別演奏の MIDI は不一致箇所を探す参考にとどめる。
- 反復を展開した演奏列は 389 小節、暫定 170 BPM で約 6 分 54 秒。テンポと一部の音は未確定なので、試聴・校正後に採譜テキストを更新する。

## WAV / ETF の再生成

再生成には Python パッケージ `mido`, `numpy`, `tinysoundfont`、`ffmpeg`、Erlang の `erl` と GeneralUser GS v2.0.3 SoundFont が必要。SoundFont ファイルはリポジトリに含めない。

```sh
export GENERALUSER_GS_SF2=/path/to/GeneralUser-GS.sf2
examples/hello_kiosk/scripts/build_midi_assets.sh
```

script は `build_midi.py` で各ページを結合して MIDI と小節ページ対応表を作り、`gen_midi_assets.py` で SoundFont 音源の 48 kHz ステレオ WAV と時刻付きノート列を生成する。最終 WAV は 22.05 kHz モノラル PCM に変換し、WAV と ETF を `examples/hello_kiosk/assets/midi/` に保存する。SoundFont は生成時だけ使い、機体に収録しない。

MIDI firmware には `BRAIN_DEMO_MIDI=1 just kiosk-firmware` で素材を収録する。通常 firmware には素材を staging しない。PW-SH6 の確認状況は [MIDI worklog](../../../../../docs/worklog/20261222-midi-playback.md) を参照。

## 出典とライセンス

採譜元、音源、SoundFont の記載は `examples/hello_kiosk/NOTICE.original-demos` とリポジトリ root の `NOTICE` にまとめる。GeneralUser GS の公開条件は [作者の案内](https://schristiancollins.com/generaluser.php) と SoundFont 配布物内の `LICENSE.txt` を確認する。
