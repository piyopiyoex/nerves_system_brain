defmodule HelloKioskBrain.InputMetricsTest do
  use ExUnit.Case
  alias HelloKioskBrain.InputLag

  test "全入力を対象に遷移別の分位点を集計し、直近256件を残す" do
    assert InputLag.summary([]).p95 == nil
    assert InputLag.summary(Enum.to_list(281..300)) == %{n: 20, p50: 290, p95: 299, slow: 1}
    pid = start_supervised!(InputLag)

    for i <- 0..256 do
      GenServer.cast(pid, {:note, :key, nil, 0, rem(i, 100), nil, nil, {:home, :touch, :active}})
    end

    :sys.get_state(pid)
    assert %{{:key, :home, :touch, :active, :early} => %{n: 256}} = InputLag.transitions()
  end
end
