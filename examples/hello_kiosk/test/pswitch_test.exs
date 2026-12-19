defmodule HelloKioskBrain.PswitchTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Pswitch

  test "a latched press is reported only after successful clearing" do
    dir = Path.join(System.tmp_dir!(), "pswitch-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    helper = Path.join(dir, "devmem")

    for status <- [0, 1] do
      File.write!(
        helper,
        "#!/bin/sh\nif [ \"$#\" -eq 1 ]; then echo 0x00100000; else exit #{status}; fi\n"
      )

      File.chmod!(helper, 0o700)
      assert Pswitch.check_and_clear(helper) == (status == 0)
      assert Pswitch.clear(helper) == if(status == 0, do: :ok, else: :error)
    end
  end

  test "malformed register output is not treated as a press" do
    dir = Path.join(System.tmp_dir!(), "pswitch-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    helper = Path.join(dir, "devmem")

    for output <- ["0x00100000 garbage", "-1", "0x100100000"] do
      File.write!(helper, "#!/bin/sh\necho '#{output}'\n")
      File.chmod!(helper, 0o700)
      refute Pswitch.check_and_clear(helper)
    end
  end
end
