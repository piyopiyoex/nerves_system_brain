defmodule HelloKioskBrain.BrainClockTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.BrainClock
  @now 1_800_000_000

  test "PC と手動の補正は FileTime だけに UTC を渡す" do
    for rtc <- [nil, NervesTime.FileTime, {NervesTime.FileTime, []}] do
      assert BrainClock.correction(1_704_067_200, rtc) == {:file_time, ~N[2024-01-01 00:00:00]}
    end

    for rtc <- [OtherRTC, {OtherRTC, []}] do
      assert BrainClock.correction(@now, rtc) == :linux_only
    end
  end

  test "未設定だけを初期化対象とし、同じ終了値でも読取失敗時は書き込まない" do
    assert {:error, :clock_unset} = unset = BrainClock.decode_rtc({"brain-rtc: clock unset\n", 1})
    assert BrainClock.rtc_needs_update?(@now, unset)

    for {msg, reason} <- [
          {"brain-rtc: lock: busy", :lock_failed},
          {"brain-rtc: seconds register unavailable", :register_unavailable},
          {"brain-rtc: PW-SH6 with the kernel RTC disabled is required", :unsupported_target},
          {"brain-rtc: clock unset unexpectedly", {:exit_status, 1}}
        ] do
      assert {:error, ^reason} = error = BrainClock.decode_rtc({msg, 1})
      refute BrainClock.rtc_needs_update?(@now, error)
    end
  end

  test "範囲内の秒だけを採用し差が2秒以内なら更新しない" do
    assert BrainClock.decode_rtc({"1800000000\n", 0}) == {:ok, @now}

    for text <- ["", "0", "2147483647", "1800000000x"] do
      assert BrainClock.decode_rtc({text, 0}) == {:error, :invalid_rtc_output}
    end

    for diff <- -3..3 do
      assert BrainClock.rtc_needs_update?(@now, {:ok, @now + diff}) == abs(diff) > 2
    end
  end

  test "RTC helper と NTP のないホストでも診断できる" do
    assert %{rtc: {:error, :unavailable}, ntp: :unknown, rtc_writes: false} =
             BrainClock.diagnostics()
  end

  test "PC 時刻での補正は NTP 未同期かつ RTC 書き込み無効の場合だけ行う" do
    assert BrainClock.host_action(:synced, false, @now, @now + 60) == :ntp_synced
    assert BrainClock.host_action(:unknown, false, @now, @now + 60) == :ntp_unknown
    assert BrainClock.host_action(:unsynced, true, @now, @now + 60) == :rtc_writes_enabled

    for diff <- -3..3 do
      expected = if abs(diff) <= 2, do: :already_close, else: :adjust
      assert BrainClock.host_action(:unsynced, false, @now, @now + diff) == expected
    end
  end
end
