defmodule HelloKioskBrain.QrReaderTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.QrReader

  test "parses multiple CR/LF terminated records across chunks" do
    assert {[], "https://example.test", false} =
             QrReader.parse_chunk("", false, "https://example.test")

    assert {["https://example.test", "second"], "", false} =
             QrReader.parse_chunk("https://example.test", false, "\r\nsecond\r\n")
  end

  test "drops empty records, trims whitespace, and bounds overlong records" do
    assert {["ok"], "partial", false} =
             QrReader.parse_chunk("", false, "  ok  \r\n\r\npartial", 16)

    assert {[], "", true} = QrReader.parse_chunk("", false, "12345", 4)
    assert {["ok"], "", false} = QrReader.parse_chunk("", true, "discarded\nok\n", 4)
  end

  test "replaces invalid UTF-8 without crashing the reader" do
    assert "A?B" == QrReader.clean_line(<<"A", 0xFF, "B">>)
    assert {["A?B"], "", false} == QrReader.parse_chunk("", false, <<"A", 0xFF, "B\n">>)
  end

  test "keeps a bounded newest-first history" do
    history = Enum.map(1..20, &{&1, Integer.to_string(&1)})
    assert [{21, "21"} | _] = QrReader.append_history(history, 21, "21")
    assert length(QrReader.append_history(history, 21, "21")) == 20
  end

  test "discovers the supported USB scanner without assuming ttyACM numbering" do
    root = Path.join(System.tmp_dir!(), "brain-qr-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)

    sys_class = Path.join(root, "sys/class/tty")
    dev_root = Path.join(root, "dev")
    usb_device = Path.join(root, "sys/devices/platform/usb1/1-2")
    usb_interface = Path.join(usb_device, "1-2:1.0")
    class_device = Path.join(sys_class, "ttyACM3/device")
    wrong_device = Path.join(root, "sys/devices/platform/usb1/1-3")
    wrong_interface = Path.join(wrong_device, "1-3:1.0")
    wrong_class_device = Path.join(sys_class, "ttyACM0/device")

    File.mkdir_p!(usb_interface)
    File.mkdir_p!(wrong_interface)
    File.mkdir_p!(Path.dirname(class_device))
    File.mkdir_p!(Path.dirname(wrong_class_device))
    File.mkdir_p!(dev_root)
    File.write!(Path.join(usb_device, "idVendor"), "6666\n")
    File.write!(Path.join(usb_device, "idProduct"), "7777\n")
    File.write!(Path.join(wrong_device, "idVendor"), "1234\n")
    File.write!(Path.join(wrong_device, "idProduct"), "5678\n")
    File.ln_s!(usb_interface, class_device)
    File.ln_s!(wrong_interface, wrong_class_device)

    assert QrReader.discover_device(sys_class, dev_root) == Path.join(dev_root, "ttyACM3")
  end
end
