defmodule HelloKioskBrain.Preload do
  @moduledoc """
  操作が落ち着いたときにアプリのモジュールと前回使用した部品を順番に読み込む。
  保存した名前は現在のリリースに含まれるモジュールだけに解決する。
  """
  use GenServer

  @list "/root/preload_mods.txt"
  @first_ms 1_000
  @gap_ms 20
  @hold_ms 1_500
  @retry_ms 300
  @save_first_ms 180_000
  @save_ms 600_000
  @max 800

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "状態(確認用)。loaded = 先読みした数、skipped = 既に入っていた・読めなかった数、left = 残り、done_s = 終わったときの起動からの秒"
  def status, do: GenServer.call(__MODULE__, :status)

  @doc "一覧の文字列をモジュール名のリストにする(テスト用に公開)。変な行は捨てる"
  def parse(text) do
    names = text |> String.split("\n", trim: true) |> Enum.take(@max) |> MapSet.new()

    for {app, _, _} <- Application.loaded_applications(),
        m <- Application.spec(app, :modules) || [],
        MapSet.member?(names, Atom.to_string(m)),
        do: m
  end

  @impl true
  def init(_) do
    Process.flag(:priority, :low)
    Process.send_after(self(), :step, @first_ms)
    Process.send_after(self(), :save, @save_first_ms)
    {:ok, %{queue: nil, loaded: 0, skipped: 0, done_s: nil, saved: 0}}
  end

  @impl true
  def handle_call(:status, _from, st) do
    {:reply,
     %{
       loaded: st.loaded,
       skipped: st.skipped,
       left: length(st.queue || []),
       done_s: st.done_s,
       saved: st.saved
     }, st}
  end

  @impl true
  # 一覧を作るのは最初の 1 歩で(init を軽くする)
  def handle_info(:step, %{queue: nil} = st) do
    Process.send_after(self(), :step, @gap_ms)
    {:noreply, %{st | queue: Enum.uniq(own_modules() ++ listed())}}
  end

  def handle_info(:step, %{queue: []} = st) do
    {:noreply, if(st.done_s, do: st, else: %{st | done_s: HelloKioskBrain.InputLag.uptime_s()})}
  end

  def handle_info(:step, %{queue: [m | rest]} = st) do
    cond do
      busy?() ->
        Process.send_after(self(), :step, @retry_ms)
        {:noreply, st}

      :erlang.module_loaded(m) ->
        send(self(), :step)
        {:noreply, %{st | queue: rest, skipped: st.skipped + 1}}

      true ->
        Process.send_after(self(), :step, @gap_ms)

        case :code.ensure_loaded(m) do
          {:module, _} -> {:noreply, %{st | queue: rest, loaded: st.loaded + 1}}
          _ -> {:noreply, %{st | queue: rest, skipped: st.skipped + 1}}
        end
    end
  end

  def handle_info(:save, st) do
    Process.send_after(self(), :save, @save_ms)
    names = for {m, _} <- :code.all_loaded(), do: Atom.to_string(m)
    n = length(names)

    if n > st.saved and n <= @max do
      tmp = @list <> ".tmp"

      with :ok <- File.write(tmp, Enum.join(Enum.sort(names), "\n") <> "\n"),
           :ok <- File.rename(tmp, @list) do
        {:noreply, %{st | saved: n}}
      else
        _ -> {:noreply, st}
      end
    else
      {:noreply, st}
    end
  end

  def handle_info(_, st), do: {:noreply, st}

  # 最後の操作から @hold_ms たっていなければ進めない
  defp busy? do
    System.monotonic_time(:millisecond) - HelloKioskBrain.InputLag.last_input_ms() < @hold_ms
  end

  defp own_modules, do: Application.spec(:hello_kiosk_brain, :modules) || []

  defp listed do
    case File.read(@list) do
      {:ok, s} -> s |> parse() |> Enum.take(@max)
      _ -> []
    end
  end
end
