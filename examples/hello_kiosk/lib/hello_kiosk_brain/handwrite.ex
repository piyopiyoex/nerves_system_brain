defmodule HelloKioskBrain.Handwrite do
  @moduledoc """
  手書き文字認識の窓口。常駐プログラム `priv/input_helpers/hwrecog`(Zinnia の特徴+整数の照合)を Port でつなぎ、
  1 文字ぶんの筆跡(画ごとの点の列)を渡して、候補の文字を確からしい順に受け取る。

  認識は Erlang VM の外で動く(1 文字 0.2〜0.4 秒。この機体では VM の中で重い計算をしない)。
  画面の側を止めないよう、頼む(`request/1`)と受け取る(`take/1`)を分けてある。

      ref = Handwrite.request([[{x, y}, ...], ...])   # 1 文字ぶんの画のリスト
      Handwrite.take(ref)   # まだなら nil / {:ok, ["明", "朋", ...], ミリ秒} / {:error, 理由}

      ref = Handwrite.request_many([文字 1 の画のリスト, 文字 2 の画のリスト, ...])
      Handwrite.take(ref)   # まだなら nil / {:ok, [["明", ...], ["日", ...], ...], 合計ミリ秒} / {:error, 理由}

  新しい依頼が来ると、途中の依頼は捨てる(`{:error, :superseded}`)。書き足すたびに頼み直す使い方のため。

  プログラムは最初の依頼で起動し、#{120} 秒使わなければ終了する(モデル 13 MB のキャッシュを手放す)。
  モデルは同梱の `priv/handwriting/handwriting-ja.hwq`(`scripts/hw_convert_model.py` で作る整数版を、画面のフォントに
  ある字だけに絞ったもの。zinnia-tomoe、LGPL 2.1)。無ければ `/root/handwriting/handwriting-ja.hwq`(手で置いたもの)。
  モデルかプログラムが無い機体では `available?/0` が false。
  """
  use GenServer
  require Logger

  @model_root "/root/handwriting/handwriting-ja.hwq"
  @idle_ms 120_000
  @timeout_ms 8_000

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "モデルとプログラムがそろっているか"
  def available?, do: model() != nil and File.exists?(bin())

  @doc "1 文字の認識を頼む。strokes = [[{x, y}, ...], ...](画のリスト)。結果は take/1 で受け取る"
  def request(strokes) do
    ref = make_ref()
    GenServer.cast(__MODULE__, {:request, ref, [strokes], :one})
    ref
  end

  @doc "何文字かをまとめて頼む。chars = [1 文字ぶんの画のリスト, ...]。結果は take/1 で、文字ごとの候補のリスト"
  def request_many(chars) when is_list(chars) do
    ref = make_ref()
    GenServer.cast(__MODULE__, {:request, ref, chars, :many})
    ref
  end

  @doc "結果を受け取る(1 回だけ)。まだなら nil"
  def take(ref) do
    GenServer.call(__MODULE__, {:take, ref}, 1_000)
  catch
    _, _ -> nil
  end

  def status, do: GenServer.call(__MODULE__, :status)

  @doc "使うモデルの場所(無ければ nil)"
  def model_path, do: model()

  defp bin,
    do: Path.join([to_string(:code.priv_dir(:hello_kiosk_brain)), "input_helpers", "hwrecog"])

  # 同梱のモデルが先。無ければ /root に手で置いたもの。どちらも無ければ nil
  defp model do
    Enum.find(
      [
        Path.join([
          to_string(:code.priv_dir(:hello_kiosk_brain)),
          "handwriting",
          "handwriting-ja.hwq"
        ]),
        @model_root
      ],
      &File.exists?/1
    )
  end

  # job = 進行中の依頼 %{ref, kind, todo: 残りの文字, acc: 済んだ候補(逆順), ms: 合計, tref: 時間切れのタイマー}
  @impl true
  def init(_), do: {:ok, %{port: nil, job: nil, done: %{}, idle: nil, count: 0, last_ms: nil}}

  @impl true
  def handle_call({:take, ref}, _from, st) do
    case Map.pop(st.done, ref) do
      {nil, _} -> {:reply, nil, st}
      {res, done} -> {:reply, res, %{st | done: done}}
    end
  end

  def handle_call(:status, _from, st),
    do:
      {:reply,
       %{running: st.port != nil, busy: st.job != nil, count: st.count, last_ms: st.last_ms}, st}

  @impl true
  def handle_cast({:request, ref, chars, kind}, st) do
    # 途中の依頼は捨てる。常駐プログラムが 1 文字ぶんの返事を出し終えるのを待たずに次を送ると返事がずれるので、
    # 進行中があれば、プログラムごと作り直す(起動は一瞬。モデルはファイルのキャッシュに残っている)
    st =
      case st.job do
        nil ->
          st

        job ->
          Process.cancel_timer(job.tref)
          close(%{st | job: nil, done: Map.put(trim(st.done), job.ref, {:error, :superseded})})
      end

    case chars do
      [] ->
        {:noreply, rearm(%{st | done: Map.put(st.done, ref, finish(kind, [], 0))})}

      _ ->
        {:noreply,
         send_next(%{st | job: %{ref: ref, kind: kind, todo: chars, acc: [], ms: 0, tref: nil}})}
    end
  end

  @impl true
  def handle_info({port, {:data, {:eol, line}}}, %{port: port, job: job} = st) when job != nil do
    case String.split(to_string(line), "\t") do
      ["OK", cands, ms] ->
        Process.cancel_timer(job.tref)
        ms = String.to_integer(ms)

        job = %{
          job
          | todo: tl(job.todo),
            acc: [String.split(cands, " ", trim: true) | job.acc],
            ms: job.ms + ms
        }

        st = %{st | count: st.count + 1, last_ms: ms}

        if job.todo == [],
          do:
            {:noreply,
             rearm(%{
               st
               | job: nil,
                 done: Map.put(st.done, job.ref, finish(job.kind, Enum.reverse(job.acc), job.ms))
             })},
          else: {:noreply, send_next(%{st | job: job})}

      ["ERR" | _] ->
        # 読めなかった文字は、候補なしとして先へ進む
        Process.cancel_timer(job.tref)
        job = %{job | todo: tl(job.todo), acc: [[] | job.acc]}

        if job.todo == [],
          do:
            {:noreply,
             rearm(%{
               st
               | job: nil,
                 done: Map.put(st.done, job.ref, finish(job.kind, Enum.reverse(job.acc), job.ms))
             })},
          else: {:noreply, send_next(%{st | job: job})}

      _ ->
        {:noreply, st}
    end
  end

  def handle_info({port, {:data, _}}, %{port: port} = st), do: {:noreply, st}

  def handle_info({port, {:exit_status, rc}}, %{port: port} = st) do
    Logger.warning("Handwrite: hwrecog exited rc=#{rc}")
    {:noreply, rearm(fail_job(%{st | port: nil}, {:error, :exited}))}
  end

  def handle_info({:timeout, ref}, %{job: %{ref: ref}} = st) do
    Logger.warning("Handwrite: timeout, restarting hwrecog")
    {:noreply, rearm(fail_job(close(st), {:error, :timeout}))}
  end

  def handle_info(:idle, %{job: nil} = st), do: {:noreply, close(%{st | idle: nil})}
  def handle_info(_, st), do: {:noreply, st}

  defp finish(:one, [cands], ms), do: {:ok, cands, ms}
  defp finish(:one, _, _), do: {:error, :empty}
  defp finish(:many, list, ms), do: {:ok, list, ms}

  # 進行中の依頼の、次の 1 文字を送る
  defp send_next(%{job: %{todo: [strokes | _]} = job} = st) do
    st = ensure_port(st)

    if st.port do
      Port.command(st.port, [encode(strokes), "\n"])

      rearm(%{
        st
        | job: %{job | tref: Process.send_after(self(), {:timeout, job.ref}, @timeout_ms)}
      })
    else
      rearm(%{st | job: nil, done: Map.put(st.done, job.ref, {:error, :unavailable})})
    end
  end

  defp rearm(st) do
    if st.idle, do: Process.cancel_timer(st.idle)
    %{st | idle: Process.send_after(self(), :idle, @idle_ms)}
  end

  defp ensure_port(%{port: nil} = st) do
    if available?() do
      port =
        Port.open({:spawn_executable, bin()}, [
          :binary,
          :exit_status,
          {:line, 4096},
          args: [model()]
        ])

      %{st | port: port}
    else
      st
    end
  rescue
    _ -> st
  end

  defp ensure_port(st), do: st

  defp close(%{port: nil} = st), do: st

  defp close(%{port: port} = st) do
    try do
      Port.close(port)
    catch
      _, _ -> :ok
    end

    %{st | port: nil}
  end

  defp fail_job(%{job: nil} = st, _res), do: st

  defp fail_job(%{job: job} = st, res) do
    if job.tref, do: Process.cancel_timer(job.tref)
    %{st | job: nil, done: Map.put(st.done, job.ref, res)}
  end

  # 受け取られなかった結果をためない
  defp trim(done) when map_size(done) > 8, do: %{}
  defp trim(done), do: done

  defp encode(strokes) do
    strokes
    |> Enum.map(fn pts ->
      pts
      |> Enum.map(fn {x, y} -> [Integer.to_string(x), ",", Integer.to_string(y)] end)
      |> Enum.intersperse(" ")
    end)
    |> Enum.intersperse(";")
  end
end
