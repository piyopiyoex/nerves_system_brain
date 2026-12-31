defmodule HelloKioskBrain.SysfsTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.{Env4, QrReader, Sysfs}

  @tag :tmp_dir
  test "USB0 が peripheral かつ USB1 が無効な場合だけ探索を止める", %{tmp_dir: root} do
    mode = Path.join(root, "usb@80080000/dr_mode")
    status = Path.join(root, "usb@80090000/status")
    File.mkdir_p!(Path.dirname(mode))
    File.mkdir_p!(Path.dirname(status))
    assert Sysfs.usb_host_possible?(root)
    File.write!(mode, "peripheral\0")
    assert Sysfs.usb_host_possible?(root)
    File.write!(status, "okay\0")
    assert Sysfs.usb_host_possible?(root)
    File.write!(status, "disabled\0")
    refute Sysfs.usb_host_possible?(root)

    for value <- ["host\0", "otg\0", ""] do
      File.write!(mode, value)
      assert Sysfs.usb_host_possible?(root)
    end
  end

  test "探索を止めても状態の取得と購読ができ、遅れて届いた通知は無視する" do
    {:ok, qr} = QrReader.init(hardware: false)
    {:noreply, qr} = QrReader.handle_cast({:subscribe, self()}, qr)
    assert_receive {:qr_status, false}
    assert {:noreply, ^qr} = QrReader.handle_info(:setup, qr)
    assert {:noreply, ^qr} = QrReader.handle_info(:discover, qr)

    assert {:reply, %{driver: :disabled, connected: false}, _} =
             QrReader.handle_call(:status, nil, qr)

    {:ok, env} = Env4.init(hardware: false)
    assert {:noreply, ^env} = Env4.handle_info(:tick, env)
    assert {:reply, nil, _} = Env4.handle_call(:get, nil, env)
  end
end
