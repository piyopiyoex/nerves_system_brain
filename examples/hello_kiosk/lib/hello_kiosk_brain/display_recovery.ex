defmodule HelloKioskBrain.DisplayRecovery do
  @moduledoc "表示要求と最後に成功した書き込みを分離し、失敗時は再試行する。"

  def new(:ok), do: %{applied: :active, error: nil}
  def new(_), do: %{applied: :unknown, error: :initial_write_failed}

  def reconcile(%{applied: mode, error: nil} = state, mode, _write), do: state

  def reconcile(state, mode, write) do
    case write.(mode) do
      :ok -> %{state | applied: mode, error: nil}
      error -> %{state | applied: :unknown, error: error}
    end
  end
end
