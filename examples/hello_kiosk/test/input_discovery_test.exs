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

  test "posture remains unknown until switch states are known" do
    assert Input.posture_from_switches(%{}, false) == :open
    assert Input.posture_from_switches(%{}, true) == :unknown
    assert Input.posture_from_switches(%{0 => {:lid, :open}}, true) == :unknown

    assert Input.posture_from_switches(%{0 => {:lid, :open}, 1 => {:tablet, false}}, true) ==
             :open

    assert Input.posture_from_switches(%{0 => {:lid, :closed}, 1 => {:tablet, true}}, true) ==
             :closed

    assert Input.posture_from_switches(%{0 => {:lid, :open}, 1 => {:tablet, true}}, true) ==
             :tablet
  end

  test "探索先がない場合も入力機器の再探索を続けられる" do
    root = Path.join(System.tmp_dir!(), "missing-input-#{System.unique_integer([:positive])}")
    assert Input.discover_switch_devices(root) == []
    assert Input.find_named_device("brain-kbd-gpio", root) == nil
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

  test "finds named devices independently of event numbering" do
    root = Path.join(System.tmp_dir!(), "brain-names-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)

    for {event, name} <- [
          {"event0", "brain-lid"},
          {"event4", "brain-kbd-gpio"},
          {"event7", "mxs-lradc-ts"}
        ] do
      dir = Path.join([root, event, "device"])
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "name"), name <> "\n")
    end

    assert Input.find_named_device("brain-kbd-gpio", root) == "/dev/input/event4"
    assert Input.find_named_device("mxs-lradc-ts", root) == "/dev/input/event7"
    assert Input.find_named_device("missing", root) == nil
  end
end
