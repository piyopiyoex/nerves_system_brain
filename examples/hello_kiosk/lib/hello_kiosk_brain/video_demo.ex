defmodule HelloKioskBrain.VideoDemo do
  @moduledoc """
  動画デモ(提案書 docs/20261123_動画再生_提案書.md の A 方式と、docs/20261201_MPEG-4動画再生_提案書.md の MPEG-4 方式)。

  動画は SD の `/root/video/` に置く(大きいので priv には入れない。Wi-Fi で送るときは `sftp -l 3000` で 8 MB ずつ):

    * `名前.mp4`   — MPEG-4 Part 2 の映像(母艦で `scripts/make_mp4.sh` が作る。480×320・毎秒 15 コマ・250 kbps 前後。
                     画面に収まる最大の 720×480 に拡大)。`.mjpeg` と両方あれば `.mp4` を使う
    * `名前.mjpeg` — JPEG を連結した映像(母艦で `scripts/make_video.sh` が作る。428×240 なら全画面に 2 倍拡大)
    * `名前.idx`   — `.mjpeg` の各コマの先頭位置(uint32 LE、コマ数 + 1 個)
    * `名前.wav`   — 音(44.1 kHz・ステレオ。無くてもよい)。`.mp4` に音(MP3)が入っていれば不要で、
                     `.wav` があればそちらを優先する(`.mp4` の音は鳴らさない)
    * `名前.txt`   — 1 行目が題名、残りがクレジット。`fps=12` の行でコマの速さ(既定 12)、
                     `size=480x320` の行で `.mp4` の寸法(既定 480×320、幅・高さは 8 の倍数)

  再生はヘルパーを Port で動かし、画面に直接出させる。経過時間でコマを選び、遅れたコマは飛ばすので音とずれない。
  Port を閉じると(標準入力が閉じて)止まる。

    * `.mjpeg` — `priv/bin/vplay`(`src/vplay.c`)。tjpgd でデコードして `/dev/fb0` に描く
    * `.mp4`   — `priv/bin/pxplay`(`src/pxplay.c`)。`priv/bin/ffmpeg`(静的ビルド)を自分で起動してデコードさせ、
                 色変換と拡大は i.MX28 の PXP(ハードウェア)で行い、fbdev の経路で画面に送る。`.mp4` の音は pxplay が
                 2 つ目の ffmpeg で名前付きパイプへ WAV を流し、Port に `audio <パス>` を出すので、Kiosk が Audio で鳴らす
  """

  @dir "/root/video"
  @default_fps 12
  @default_size {480, 320}
  @max_fps 30
  @allowed_sizes [{480, 320}]

  @doc "再生できる動画(拡張子を除いたパス)の一覧。`.mp4` を先に(それぞれ名前順)。「動画」は先頭を再生する"
  def list do
    mp4 = Path.wildcard(@dir <> "/*.mp4") |> Enum.map(&Path.rootname/1) |> Enum.sort()

    mjpeg =
      Path.wildcard(@dir <> "/*.mjpeg")
      |> Enum.map(&Path.rootname/1)
      |> Enum.filter(&File.exists?(&1 <> ".idx"))
      |> Enum.sort()

    Enum.uniq(mp4 ++ mjpeg)
  end

  def available?, do: Enum.any?(list(), &(player(&1) != nil))

  @doc "題名・クレジットの行・コマの速さ・寸法・音のパス。"
  def info(base) do
    lines =
      case File.read(base <> ".txt") do
        {:ok, s} -> s |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
        _ -> []
      end

    {keys, text} = Enum.split_with(lines, &String.match?(&1, ~r/^(fps|size)=/))

    fps = Enum.find_value(keys, @default_fps, &parse_fps/1)
    size = Enum.find_value(keys, @default_size, &parse_size/1)

    {title, credit} =
      case text do
        [t | rest] -> {t, rest}
        [] -> {Path.basename(base), []}
      end

    wav = if File.exists?(base <> ".wav"), do: base <> ".wav", else: nil
    %{title: title, credit: credit, fps: fps, size: size, wav: wav}
  rescue
    _ ->
      %{title: Path.basename(base), credit: [], fps: @default_fps, size: @default_size, wav: nil}
  end

  @doc "再生を始める(Port を返す。終わると呼び出し元に `{port, {:exit_status, rc}}`)。`start_sec` > 0 なら途中から(MP4 の pxplay だけ対応。MJPEG は先頭から)。"
  def start(base, fps, start_sec \\ 0) do
    case player(base) do
      {:mp4, pxplay, ffmpeg} ->
        {w, h} = info(base).size

        Port.open({:spawn_executable, pxplay}, [
          :binary,
          :exit_status,
          {:line, 256},
          args:
            [
              base <> ".mp4",
              Integer.to_string(w),
              Integer.to_string(h),
              Integer.to_string(fps),
              ffmpeg
            ] ++
              if(File.exists?(base <> ".wav"), do: ["noaudio"], else: []) ++
              if(is_number(start_sec) and start_sec > 0,
                do: ["start=#{Float.round(start_sec / 1, 2)}"],
                else: []
              )
        ])

      {:mjpeg, vplay} ->
        Port.open({:spawn_executable, vplay}, [
          :binary,
          :exit_status,
          {:line, 256},
          args: [base <> ".mjpeg", base <> ".idx", Integer.to_string(fps)]
        ])

      nil ->
        nil
    end
  rescue
    _ -> nil
  end

  def stop(port) when is_port(port) do
    Port.close(port)
  rescue
    _ -> :ok
  end

  def stop(_), do: :ok

  @doc "再生の結果(ヘルパーの最後の行)を /root/video/play.log に残す。"
  def log(line) do
    ts = DateTime.utc_now() |> DateTime.add(9 * 3600) |> Calendar.strftime("%Y-%m-%d %H:%M:%S")
    File.write(@dir <> "/play.log", "#{ts} JST #{line}\n", [:append])
  end

  defp parse_fps("fps=" <> value) do
    case Integer.parse(value) do
      {fps, ""} when fps in 1..@max_fps -> fps
      _ -> nil
    end
  end

  defp parse_fps(_), do: nil

  defp parse_size("size=" <> value) do
    case Regex.run(~r/^(\d+)x(\d+)$/, value) do
      [_, width, height] ->
        size = {String.to_integer(width), String.to_integer(height)}
        if size in @allowed_sizes, do: size, else: nil

      _ ->
        nil
    end
  end

  defp parse_size(_), do: nil

  # 動画に合う再生器(ヘルパーが揃っていなければ nil)。.mp4 を優先
  defp player(base) do
    if File.exists?(base <> ".mp4") do
      case {helper("pxplay"), helper("ffmpeg")} do
        {pxplay, ffmpeg} when is_binary(pxplay) and is_binary(ffmpeg) -> {:mp4, pxplay, ffmpeg}
        _ -> mjpeg_player(base)
      end
    else
      mjpeg_player(base)
    end
  end

  defp mjpeg_player(base) do
    with true <- File.exists?(base <> ".mjpeg"),
         true <- File.exists?(base <> ".idx"),
         vplay when is_binary(vplay) <- helper("vplay") do
      {:mjpeg, vplay}
    else
      _ -> nil
    end
  end

  # priv のヘルパーを /root にコピーして使う(pswatch・devmem と同じ)。大きさが違うか、priv の方が新しければ入れ替える
  # (大きさが同じまま中身が変わる版があった。ffmpeg は 5 MB あるので中身の比較はしない)
  defp helper(name) do
    src = Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "bin", name])
    dst = "/root/" <> name

    cond do
      File.exists?(src) and stale?(src, dst) ->
        with {:ok, _} <- File.copy(src, dst),
             :ok <- File.chmod(dst, 0o755),
             do: dst,
             else: (_ -> nil)

      File.exists?(dst) ->
        dst

      true ->
        nil
    end
  rescue
    _ -> nil
  end

  defp stale?(src, dst) do
    case {File.stat(src, time: :posix), File.stat(dst, time: :posix)} do
      {{:ok, a}, {:ok, b}} -> a.size != b.size or a.mtime > b.mtime
      _ -> true
    end
  end
end
