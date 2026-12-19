defmodule HelloKioskBrain.DisplayRecovery do
  @moduledoc "表示要求と最後に成功した書き込みを分離し、失敗時は再試行する。"

  def new(result, mode \\ :active)
  def new(:ok, mode), do: %{applied: mode, error: nil}
  def new(_, _mode), do: %{applied: :unknown, error: :initial_write_failed}

  @doc "初期同期中は状態機械の要求にかかわらず消灯する。"
  def desired_mode(_mode, true), do: :standby
  def desired_mode(mode, false), do: mode

  def reconcile(%{applied: mode, error: nil} = state, mode, _write), do: state

  def reconcile(state, mode, write) do
    case write.(mode) do
      :ok -> %{state | applied: mode, error: nil}
      error -> %{state | applied: :unknown, error: error}
    end
  end
end
