defmodule HelloKioskBrain.SpectrumDemoTest do
  use ExUnit.Case, async: false
  alias HelloKioskBrain.SpectrumDemo

  setup do
    :ets.new(:hkb_spectrum, [:named_table])
    zeros = Tuple.duplicate(0, 40)

    %{
      state: %{
        reader: nil,
        seq: -1,
        bars: zeros,
        peaks: zeros,
        hold: zeros,
        hz: 0,
        level: 0,
        n: 0,
        last: 0,
        err: nil,
        paused: false,
        mic: 1
      }
    }
  end

  test "同じフレームは一度だけ描き、無音では音名を消してピークを残す", %{state: state} do
    frame(0, 200)
    {_, loud, 30} = SpectrumDemo.frame(state, 10)
    assert loud.hz == 440
    assert loud.level == 200
    assert {[], ^loud, 30} = SpectrumDemo.frame(loud, 20)
    frame(1, 0)
    {_, quiet, 30} = SpectrumDemo.frame(loud, 30)
    assert quiet.hz == 0
    assert quiet.peaks == loud.peaks
    assert elem(quiet.bars, 0) == elem(loud.bars, 0) - 1
  end

  test "停止中はタイムアウトせず、取り込みが途切れたときだけエラーを出す", %{state: state} do
    {:ok, paused, _} = SpectrumDemo.key(state, 28, :down)
    assert {[], ^paused, 200} = SpectrumDemo.frame(paused, 3000)
    assert :pass = SpectrumDemo.key(paused, 158, :down)
    {_, failed, 200} = SpectrumDemo.frame(state, 3000)
    assert failed.err =~ "届きません"
  end

  defp frame(seq, level) do
    values = List.to_tuple(List.duplicate(level, 40) ++ [440, level, level])
    :ets.insert(:hkb_spectrum, {:latest, {:frame, seq, values}})
  end
end
