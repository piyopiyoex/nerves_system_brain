defmodule HelloKioskBrain.AudioCacheTest do
  use ExUnit.Case
  alias HelloKioskBrain.Audio

  test "空一覧の期限切れと所有プロセスの再起動" do
    start_supervised!(Audio)
    :ets.insert(Audio, {:cards, System.monotonic_time(:millisecond), []})
    assert Audio.cards() == []
    :ets.insert(Audio, {:cards, System.monotonic_time(:millisecond) - 3000, [:expired]})

    for result <- Task.async_stream(1..4, fn _ -> Audio.cards() end) do
      assert {:ok, cards} = result
      refute cards == [:expired]
    end

    stop_supervised!(Audio)
    assert is_list(Audio.cards())
    start_supervised!(Audio)
    assert :ets.lookup(Audio, :cards) == []
  end
end
