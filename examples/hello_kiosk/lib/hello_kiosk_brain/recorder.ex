defmodule HelloKioskBrain.Recorder do
  @moduledoc """
  マイク録音の動作確認用(音声デモ画面の「録音」ボタン)。`arecord`(alsa-lib)で録音する。

  tinyalsa の `tinycap` は本体コーデック(BU26154)で開始閾値の問題から使えない(実機確認)ため alsa-lib の plughw を使う。
  録音は 44.1kHz S16_LE ステレオ固定(本体マイクは左チャンネルのみに入る)。ビープ(タッチ音)の後に開始し、終了後に
  同じ出力先で再生する。進行は `{:rec_state, 文字列}` を呼び出し元へ送る。
  """
  alias HelloKioskBrain.Audio

  @compile {:no_warn_undefined, MuonTrap}
  @arecord "/usr/bin/arecord"
  @path "/tmp/hkb_rec.wav"
  @secs 5

  @doc "録音デバイスの ALSA 名。録音できるカードが無ければ nil(BT のみ等)。"
  def capture_device do
    case Audio.current_card() do
      %{id: "BrainBU26154"} ->
        "plughw:CARD=BrainBU26154,DEV=1"

      %{id: id, card: card} when is_binary(id) ->
        if File.exists?("/dev/snd/pcmC#{card}D0c"),
          do: "plughw:CARD=#{id},DEV=0"

      _ ->
        nil
    end
  end

  # 内蔵マイクの SAIF1 は SAIF0 のクロックを使う。起動時や STR 復帰後に
  # 経路が解除されている場合だけ、DIGCTL_CTRL_SET でビット 11 を立てる。
  def ensure_clock("plughw:CARD=BrainBU26154,DEV=1") do
    tool = Application.app_dir(:hello_kiosk_brain, "priv/bin/devmem")

    with {"0x" <> hex, 0} <- System.cmd(tool, ["0x8001C000"], stderr_to_stdout: true),
         {value, ""} <- Integer.parse(String.trim(hex), 16),
         0 <- Bitwise.band(value, 0x800) do
      System.cmd(tool, ["0x8001C004", "0x800"], stderr_to_stdout: true)
    end

    :ok
  rescue
    _ -> :unavailable
  end

  def ensure_clock(_), do: :ok

  def available?, do: File.exists?(@arecord) and capture_device() != nil

  # 本体マイクで左チャンネルが 8192 の倍数に偏り、大音量の雑音になる場合がある。
  # 約 6 ms ごとに調べ、無音は異常として数えない。
  @doc false
  def abnormal_pcm?(pcm), do: check_frames(pcm, 0, 0)

  defp check_frames(_, _, 64), do: true
  defp check_frames(pcm, 256, _), do: check_frames(pcm, 0, 0)

  defp check_frames(<<left::signed-little-16, _right::16, rest::binary>>, n, hits) do
    hit = if left != 0 and rem(left, 8192) == 0, do: 1, else: 0
    check_frames(rest, n + 1, hits + hit)
  end

  defp check_frames(<<>>, _, _), do: false

  defp playable?("plughw:CARD=BrainBU26154,DEV=1") do
    # arecord の固定形式（44 バイトの WAV ヘッダーと 5 秒分の PCM）を確認する。
    case File.read(@path) do
      {:ok,
       <<"RIFF", _::32, "WAVEfmt ", 16::little-32, 1::little-16, 2::little-16, 44100::little-32,
         _::48, 16::little-16, "data", size::little-32, pcm::binary>>}
      when size == @secs * 44100 * 4 and byte_size(pcm) == size ->
        not abnormal_pcm?(pcm)

      _ ->
        false
    end
  end

  defp playable?(_), do: true

  @doc "別プロセスで 録音→再生 を実行し、状態を `parent` へ通知する。"
  def start(parent) do
    spawn_monitor(fn -> run(parent) end)
  end

  defp run(parent) do
    dev = capture_device()

    cond do
      not File.exists?(@arecord) ->
        send(parent, {:rec_state, "arecord が無い"})

      dev == nil ->
        send(parent, {:rec_state, "録音デバイスなし"})

      true ->
        # マイク感度は保存済み設定を反映してから録る
        HelloKioskBrain.Mixer.apply_saved()
        ensure_clock(dev)
        Audio.touch()
        Process.sleep(900)
        send(parent, {:rec_state, "録音中… #{@secs} 秒"})
        File.rm(@path)

        {out, rc} =
          MuonTrap.cmd(
            @arecord,
            [
              "-q",
              "-D",
              dev,
              "-f",
              "S16_LE",
              "-r",
              "44100",
              "-c",
              "2",
              "-d",
              Integer.to_string(@secs),
              @path
            ],
            timeout: (@secs + 4) * 1000,
            stderr_to_stdout: true
          )

        cond do
          rc == :timeout ->
            send(parent, {:rec_state, "マイクから音が届きません"})

          rc == 0 and not playable?(dev) ->
            send(parent, {:rec_state, "録音データ異常のため再生を中止"})

          rc == 0 ->
            send(parent, {:rec_state, "再生中…"})
            Audio.play_path(@path)
            Process.sleep(@secs * 1000 + 500)
            send(parent, {:rec_state, "録音 #{@secs} 秒 → 再生 完了"})

          true ->
            send(parent, {:rec_state, "録音失敗: " <> String.slice(String.trim(out), 0, 40)})
        end
    end
  end
end
