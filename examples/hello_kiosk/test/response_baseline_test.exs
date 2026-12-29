defmodule HelloKioskBrain.ResponseBaselineTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.ResponseBaseline
  @tag :tmp_dir
  test "入力方法と起動時期が一致する集計だけを比較する", %{tmp_dir: dir} do
    run = fn action, method, phase, n ->
      stats = %{{:key, :home, :touch, :active, phase} => %{n: n, p50: 90, p95: 302, slow: 2}}
      ResponseBaseline.run(action, method, to_string(action), {:measuring, stats}, dir)
    end

    assert {:error, :insufficient_samples} = run.(:save, :physical, :early, 19)
    assert :ok = run.(:save, :physical, :early, 20)
    assert {:error, :missing_or_invalid_baseline} = run.(:compare, :injected, :early, 20)
    assert {:error, :no_matching_samples} = run.(:compare, :physical, :late, 20)

    assert {:ok,
            %{
              baseline: "save",
              current: "compare",
              rows: %{"home-touch-active-early" => %{current: [21, 90, 302, 2]}}
            }} = run.(:compare, :physical, :early, 21)
  end
end
