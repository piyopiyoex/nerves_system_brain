defmodule HelloKioskBrain.MemoDemoTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.MemoDemo

  test "cancel discards unfinished stroke without changing saved content" do
    state = %{
      strokes: [{0x1A1A1A, [{10, 10}]}],
      bytes: 42,
      save_error: nil,
      color: 0x1A1A1A,
      cur: nil,
      pending: []
    }

    drawing = state |> MemoDemo.pen(:down, 20, 20) |> MemoDemo.pen(:move, 30, 30)
    assert drawing.cur != nil
    cancelled = MemoDemo.cancel_pen(drawing)
    assert cancelled.cur == nil
    assert cancelled.strokes == state.strokes
    assert cancelled.bytes == state.bytes
    assert cancelled.pending == [MemoDemo.full(cancelled)]
    assert MemoDemo.pen(cancelled, :up, 30, 30) == cancelled
  end
end
