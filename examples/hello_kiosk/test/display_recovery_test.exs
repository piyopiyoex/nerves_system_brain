defmodule HelloKioskBrain.DisplayRecoveryTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.DisplayRecovery

  test "無操作で消灯したホームへの入力復帰だけ本文を再利用する" do
    home = %{screen: :home, retained_home: true}

    for input <- [:key, :touch, :pen] do
      event = {:activity, input}
      assert DisplayRecovery.header_wake?(home, :standby, event)
      refute DisplayRecovery.header_wake?(%{home | screen: :demo_menu}, :standby, event)
      refute DisplayRecovery.header_wake?(%{home | retained_home: false}, :standby, event)
      refute DisplayRecovery.header_wake?(home, :unknown, event)
    end

    refute DisplayRecovery.header_wake?(home, :standby, {:lid, :open})
    refute DisplayRecovery.header_wake?(home, :standby, :activity)
  end

  test "startup keeps backlight off until synchronization completes" do
    state = DisplayRecovery.new(:ok, :standby)
    desired = DisplayRecovery.desired_mode(:active, true)
    assert desired == :standby

    assert DisplayRecovery.reconcile(state, desired, fn _ -> flunk("unexpected write") end) ==
             state

    assert DisplayRecovery.desired_mode(:standby, false) == :standby
    assert DisplayRecovery.desired_mode(:active, false) == :active
  end

  test "failed startup blanking is retried" do
    state = DisplayRecovery.new(:error, :standby)

    assert DisplayRecovery.reconcile(state, :standby, fn :standby -> :ok end).applied ==
             :standby
  end

  test "failed wake remains pending until successful write" do
    state = DisplayRecovery.new(:ok)
    state = DisplayRecovery.reconcile(state, :standby, fn :standby -> :ok end)
    state = DisplayRecovery.reconcile(state, :active, fn :active -> :error end)
    assert state.applied == :unknown
    assert state.error == :error
    state = DisplayRecovery.reconcile(state, :active, fn :active -> :ok end)
    assert state.applied == :active
    assert state.error == nil
  end

  test "failed initial write retries even without a mode change" do
    state = DisplayRecovery.new(:error)
    assert DisplayRecovery.reconcile(state, :active, fn :active -> :ok end).applied == :active
  end

  test "successful unchanged mode does not write again" do
    state = DisplayRecovery.new(:ok)

    assert DisplayRecovery.reconcile(state, :active, fn _ -> flunk("unexpected write") end) ==
             state
  end
end
