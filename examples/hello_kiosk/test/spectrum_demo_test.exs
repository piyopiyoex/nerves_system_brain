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

  test "雑音の境界と周波数の小さな揺れを抑え、ピークは保持後に下がる", %{state: state} do
    frame(0, 123)
    {_, s, 30} = SpectrumDemo.frame(state, 10)
    assert s.hz == 0
    frame(1, 200)
    {_, loud, 30} = SpectrumDemo.frame(s, 20)
    frame(2, 123, 443)
    {_, soft, 30} = SpectrumDemo.frame(loud, 30)
    assert soft.hz == 441

    last =
      Enum.reduce(3..12, soft, fn seq, prev ->
        frame(seq, 0)
        {_, next, 30} = SpectrumDemo.frame(prev, seq * 30)
        next
      end)

    assert last.hz == 0
    assert elem(last.peaks, 0) < elem(loud.peaks, 0)
  end

  defp frame(seq, level, hz \\ 440) do
    values = List.to_tuple(List.duplicate(level, 40) ++ [hz, level, level])
    :ets.insert(:hkb_spectrum, {:latest, {:frame, seq, values}})
  end
end
