defmodule HelloKioskBrain.KioskLauncherTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.KioskLauncher

  defp launcher(fun) do
    {:ok, pid} = GenServer.start_link(KioskLauncher, launch: fun, retries: [1, 1])
    pid
  end

  test "初期化失敗は 2 回まで再試行し、古いタイマーは無視する" do
    owner = self()

    pid =
      launcher(fn ->
        send(owner, :attempt)
        {:error, :display}
      end)

    for _ <- 1..3, do: assert_receive(:attempt, 1000)
    send(pid, {:timeout, make_ref(), :start_kiosk})
    assert %{timer: nil, watching: nil, retries: []} = :sys.get_state(pid)
    refute_received :attempt
    GenServer.stop(pid)
  end

  test "初回描画前の終了だけを再試行し、古い完了通知は無視する" do
    owner = self()

    pid =
      launcher(fn ->
        child =
          spawn_link(fn ->
            receive do
              :stop -> :ok
            end
          end)

        send(owner, {:started, child})
        {:ok, child}
      end)

    assert_receive {:started, first}, 1000
    send(first, :stop)
    assert_receive {:started, second}, 1000
    GenServer.cast(pid, {:first_frame, first})
    assert %{watching: {^second, _}} = :sys.get_state(pid)
    GenServer.cast(pid, {:first_frame, second})
    assert %{watching: nil, timer: nil} = :sys.get_state(pid)
    send(second, :stop)
    GenServer.stop(pid)
  end
end
