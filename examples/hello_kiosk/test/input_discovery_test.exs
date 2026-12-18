defmodule HelloKioskBrain.InputDiscoveryTest do
  use ExUnit.Case, async: true
  alias HelloKioskBrain.Input

  test "only lid and tablet capability bits qualify" do
    for bits <- ["1", "2", "3", "a", "100 2\n"], do: assert(Input.switch_capable?(bits))
    for bits <- ["0", "4", "100 0", "", "invalid"], do: refute(Input.switch_capable?(bits))
  end

  test "asserted switch wins across sources and removal clears it" do
    sources = %{{:a, 0} => 0, {:b, 0} => 1, {:a, 1} => 1}
    assert Input.aggregate_switches(sources) == %{0 => {:lid, :closed}, 1 => {:tablet, true}}
    assert Input.aggregate_switches(Map.delete(sources, {:b, 0}))[0] == {:lid, :open}
    assert Input.aggregate_switches(%{}) == %{}
  end

  test "discovers switch devices from sysfs fixture" do
    root = Path.join(System.tmp_dir!(), "brain-input-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)

    for {event, bits} <- [{"event2", "3"}, {"event3", "4"}] do
      dir = Path.join([root, event, "device", "capabilities"])
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "sw"), bits)
    end

    assert Input.discover_switch_devices(root, "/dev/input") == ["/dev/input/event2"]
  end
end
