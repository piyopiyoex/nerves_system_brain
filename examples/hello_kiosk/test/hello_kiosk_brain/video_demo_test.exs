# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0

defmodule HelloKioskBrain.VideoDemoTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.VideoDemo

  test "reads title, credits, supported dimensions, frame rate, and optional WAV" do
    base = Path.join(System.tmp_dir!(), "video-demo-#{System.unique_integer([:positive])}/sample")
    File.mkdir_p!(Path.dirname(base))
    File.write!(base <> ".txt", "Sample\nCreated by the project\nfps=15\nsize=480x320\n")
    File.write!(base <> ".wav", <<>>)
    on_exit(fn -> File.rm_rf!(Path.dirname(base)) end)

    assert VideoDemo.info(base) == %{
             title: "Sample",
             credit: ["Created by the project"],
             fps: 15,
             size: {480, 320},
             wav: base <> ".wav"
           }
  end

  test "ignores unsupported frame rates and dimensions" do
    base = Path.join(System.tmp_dir!(), "video-demo-#{System.unique_integer([:positive])}/sample")
    File.mkdir_p!(Path.dirname(base))
    File.write!(base <> ".txt", "Sample\nfps=999\nsize=800x600\n")
    on_exit(fn -> File.rm_rf!(Path.dirname(base)) end)

    assert VideoDemo.info(base) == %{
             title: "Sample",
             credit: [],
             fps: 12,
             size: {480, 320},
             wav: nil
           }
  end
end
