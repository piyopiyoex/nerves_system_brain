defmodule HelloKioskBrain.Kkc do
  @moduledoc """
  かな漢字変換の窓口。常駐プログラム `priv/input_helpers/kkconv`(Anthy)を Port でつなぐ。

      Kkc.convert("きょうはいいてんきです")
      # => {:ok, [%{read: "きょうは", cands: ["今日は", "きょうは", ...]}, %{read: "いい", ...}, ...]}
      Kkc.resize(0, -1)   # 直前の convert の、0 番目の文節を 1 字縮める → 同じ形の結果

  変換は VM の外で動き、1 文 0.1〜0.3 秒。呼んだ側はその間待つ(時間切れ #{3} 秒)。
  プログラムは最初の依頼で起動し、#{300} 秒使わなければ終了する(そのあとの `resize/2` は
  `{:error, :no_context}`)。辞書は同梱の `priv/kkc/anthy.dic`(母艦で Anthy を作るとできる。GPL v2)、
  無ければ `/root/kkc/anthy.dic`(手で置いたもの)。Anthy が書く場所(HOME)は、どちらの場合も `/root/kkc/home`。
  辞書かプログラムが無い機体では `available?/0` が false。学習はしない。
  """
  use GenServer

  @dir "/root/kkc"
  @idle_ms 300_000
  @timeout_ms 3_000
  @max_kana 60

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "辞書とプログラムがそろっているか"
  def available?, do: File.exists?(Path.join(dir(), "anthy.dic")) and File.exists?(bin())

  @doc "1 度に変換できる長さ(字)"
  def max_kana, do: @max_kana

  @doc "ひらがなの文を変換する"
  def convert(kana) when is_binary(kana), do: call({:ask, "C\t" <> kana, :convert})

  @doc "直前の変換の、文節 i を d(+1 / -1)字だけ伸ばす・縮める"
  def resize(i, d) when is_integer(i) and d in [1, -1], do: call({:ask, "R\t#{i}\t#{d}", :resize})

  def status, do: GenServer.call(__MODULE__, :status)

  @doc "使う辞書のフォルダー"
  def dict_dir, do: dir()

  defp call(msg) do
    GenServer.call(__MODULE__, msg, @timeout_ms + 2_000)
  catch
    _, _ -> {:error, :down}
  end

  # 試験のときは、設定(:kkc_dir・:kkc_bin)で場所を差し替えられる
  # 辞書のフォルダー: 試験用の指定 → 同梱(priv/kkc)→ /root/kkc(手で置いたもの)
  defp dir do
    priv = Path.join(to_string(:code.priv_dir(:hello_kiosk_brain)), "kkc")

    cond do
      d = Application.get_env(:hello_kiosk_brain, :kkc_dir) -> d
      File.exists?(Path.join(priv, "anthy.dic")) -> priv
      true -> @dir
    end
  end

  # Anthy が書く場所。同梱の場所には書かない
  defp home, do: Path.join(Application.get_env(:hello_kiosk_brain, :kkc_dir, @dir), "home")

  defp bin,
    do:
      Application.get_env(:hello_kiosk_brain, :kkc_bin) ||
        Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "input_helpers", "kkconv"])

  @impl true
  def init(_), do: {:ok, %{port: nil, idle: nil, count: 0, last_ms: nil, context: false}}

  @impl true
  def handle_call(:status, _from, st),
    do: {:reply, %{running: st.port != nil, count: st.count, last_ms: st.last_ms}, st}

  def handle_call({:ask, _line, :resize}, _from, %{context: false} = st),
    do: {:reply, {:error, :no_context}, st}

  def handle_call({:ask, line, kind}, _from, st) do
    t0 = System.monotonic_time(:millisecond)

    case ensure(st) do
      {:ok, st} ->
        Port.command(st.port, [String.replace(line, ["\n", "\r"], ""), "\n"])

        case read_line(st.port, @timeout_ms) do
          {:ok, "OK\t" <> rest} ->
            st =
              rearm(%{
                st
                | count: st.count + 1,
                  last_ms: System.monotonic_time(:millisecond) - t0,
                  context: true
              })

            {:reply, {:ok, parse(rest)}, st}

          {:ok, "NG\t" <> why} ->
            {:reply, {:error, why}, rearm(%{st | context: st.context and kind == :resize})}

          other ->
            # 返事が来ない・途中で終わった: 作り直す(次の依頼で起動)
            {:reply, {:error, other}, close(st)}
        end

      {:error, why} ->
        {:reply, {:error, why}, st}
    end
  end

  @impl true
  def handle_info(:idle, st), do: {:noreply, close(st)}

  def handle_info({port, {:exit_status, _}}, %{port: port} = st),
    do: {:noreply, %{st | port: nil, context: false}}

  def handle_info(_, st), do: {:noreply, st}

  defp ensure(%{port: nil} = st) do
    if available?() do
      File.mkdir_p(home())

      # 起動できない(実行できない場所にある、など)ときも、この窓口は落とさない
      try do
        port =
          Port.open({:spawn_executable, bin()}, [
            :binary,
            :exit_status,
            {:line, 16_384},
            {:args, [dir()]},
            {:env, [{~c"HOME", String.to_charlist(home())}]}
          ])

        case read_line(port, @timeout_ms) do
          {:ok, "READY" <> _} ->
            {:ok, %{st | port: port, context: false}}

          other ->
            safe_close(port)
            {:error, {:start, other}}
        end
      rescue
        e -> {:error, {:start, e}}
      catch
        _, e -> {:error, {:start, e}}
      end
    else
      {:error, :unavailable}
    end
  end

  defp ensure(st), do: {:ok, st}

  defp read_line(port, timeout) do
    receive do
      {^port, {:data, {:eol, line}}} -> {:ok, line}
      {^port, {:data, {:noeol, _}}} -> :too_long
      {^port, {:exit_status, rc}} -> {:exited, rc}
    after
      timeout -> :timeout
    end
  end

  defp parse(rest) do
    for seg <- String.split(rest, "\t", trim: true) do
      [read | cands] = String.split(seg, <<1>>)
      # 読み(ひらがな)は必ず候補に入れる
      %{read: read, cands: if(read in cands, do: cands, else: cands ++ [read])}
    end
  end

  defp rearm(st) do
    if st.idle, do: Process.cancel_timer(st.idle)
    %{st | idle: Process.send_after(self(), :idle, @idle_ms)}
  end

  defp close(%{port: nil} = st), do: %{st | context: false}

  defp close(st) do
    safe_close(st.port)
    if st.idle, do: Process.cancel_timer(st.idle)
    %{st | port: nil, idle: nil, context: false}
  end

  defp safe_close(port) do
    Port.close(port)
  catch
    _, _ -> :ok
  end
end
