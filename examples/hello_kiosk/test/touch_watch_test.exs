defmodule HelloKioskBrain.TouchWatchTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.TouchWatch

  test "normal touch detection states do not trigger recovery" do
    assert TouchWatch.candidate_channels(0x00000000) == :normal
    assert TouchWatch.candidate_channels(0x01400000) == :normal
    assert TouchWatch.candidate_channels(0x01800000) == :normal
    assert TouchWatch.candidate_channels(0x01C00000) == :normal
  end

  test "channel IRQ enable bits are returned only while touch detect IRQ is disabled" do
    assert TouchWatch.candidate_channels(0x00400000) == {:stuck_candidate, 0x40}
    assert TouchWatch.candidate_channels(0x00C00000) == {:stuck_candidate, 0xC0}
    assert TouchWatch.candidate_channels(0x01C00000) == :normal
    assert TouchWatch.candidate_channels(0x01000000) == :normal
  end

  test "requires two identical suspicious observations before requesting a kick" do
    counts = [{"mxs-lradc-touchscreen", 2}, {"mxs-lradc-channel6", 3}, {"mxs-lradc-channel7", 4}]
    ctrl1 = 0x00C00000

    assert {:suspected, first} = TouchWatch.observe(nil, ctrl1, counts)
    assert {:kick, 0xC0, ^first} = TouchWatch.observe(first, ctrl1, counts)
  end

  test "a changed IRQ count or register state clears the earlier suspicion" do
    counts = [{"mxs-lradc-touchscreen", 2}, {"mxs-lradc-channel6", 3}, {"mxs-lradc-channel7", 4}]
    ctrl1 = 0x00C00000
    assert {:suspected, first} = TouchWatch.observe(nil, ctrl1, counts)

    changed_counts = List.update_at(counts, 1, fn {name, count} -> {name, count + 1} end)
    assert {:suspected, second} = TouchWatch.observe(first, ctrl1, changed_counts)
    assert second != first
    assert {:normal, nil} = TouchWatch.observe(second, 0x01C00000, changed_counts)
  end

  test "parses all LRADC interrupt counters across CPU columns" do
    interrupts = """
      34: 2 3 GIC-0 41 Edge mxs-lradc-touchscreen
      35: 5 7 GIC-0 42 Edge mxs-lradc-channel6
      36: 11 13 GIC-0 43 Edge mxs-lradc-channel7
      37: 99 99 GIC-0 44 Edge unrelated
    """

    assert TouchWatch.parse_irq_counts(interrupts) ==
             {:ok,
              [
                {"mxs-lradc-touchscreen", 5},
                {"mxs-lradc-channel6", 12},
                {"mxs-lradc-channel7", 24}
              ]}
  end

  test "requires all three interrupt lines and valid CPU counters" do
    assert :error == TouchWatch.parse_irq_counts("1: 0 GIC-0 1 Edge mxs-lradc-touchscreen\n")

    malformed = """
      34: 2 GIC-0 41 Edge mxs-lradc-touchscreen
      35: bad GIC-0 42 Edge mxs-lradc-channel6
      36: 3 GIC-0 43 Edge mxs-lradc-channel7
    """

    assert :error == TouchWatch.parse_irq_counts(malformed)
  end

  test "reports a disabled status without touching hardware" do
    name = String.to_atom("touch_watch_test_#{System.unique_integer([:positive])}")
    {:ok, pid} = TouchWatch.start_link(name: name, hardware: false)
    on_exit(fn -> if Process.alive?(pid), do: GenServer.stop(pid) end)

    assert %{enabled: false, mode: :disabled, kicks: 0, checks: 0, last_error: nil} =
             TouchWatch.status(name)
  end

  defp simulated(dir, rapid) do
    dev = Path.join(dir, "dev")

    File.write!(dev, """
    #!/bin/sh
    if [ "$#" = 1 ]; then cat "$0.value"; else echo "$2" >> "$0.writes"; fi
    """)

    File.chmod!(dev, 0o700)
    File.write!(dev <> ".value", "0x00800000")
    irq = Path.join(dir, "irq")

    File.write!(
      irq,
      "1: 2 GIC mxs-lradc-touchscreen\n2: 3 GIC mxs-lradc-channel6\n3: 4 GIC mxs-lradc-channel7\n"
    )

    {:ok, s} =
      TouchWatch.init(
        hardware: false,
        rapid: rapid,
        devmem: dev,
        irq_path: irq,
        log_path: Path.join(dir, "log")
      )

    TouchWatch.check(%{s | enabled: true})
  end

  @tag :tmp_dir
  test "正常時は IRQ 一覧がなくても監視を続け、異常候補では書き込まない", %{tmp_dir: dir} do
    s = simulated(dir, false)
    File.rm!(s.irq_path)
    File.write!(s.devmem <> ".value", "0x01000000")
    assert %{mode: :normal, suspect: nil, last_irq_counts: []} = normal = TouchWatch.check(s)
    File.write!(s.devmem <> ".value", "0x00800000")
    assert %{mode: :error, kicks: 0, suspect: nil} = TouchWatch.check(normal)
    refute File.exists?(s.devmem <> ".writes")
  end

  @tag :tmp_dir
  test "15回の再測定後に検出許可が戻るまで復旧と数えない", %{tmp_dir: dir} do
    s = Enum.reduce(1..15, simulated(dir, true), fn _, s -> TouchWatch.check(s) end)
    assert s.cleared == 0
    assert File.read!(s.devmem <> ".writes") == String.duplicate("0x80\n", 15)
    File.write!(s.devmem <> ".value", "0x01000000")
    assert %{cleared: 1, kicks: 15, attempts: 0, outcome: :cleared} = TouchWatch.check(s)
    assert File.read!(s.log_path) =~ "attempts=15 outcome=cleared"
  end

  @tag :tmp_dir
  test "通常は1回、実験設定でも48回で反復を止める", %{tmp_dir: dir} do
    for {rapid, n} <- [{false, 1}, {true, 48}] do
      s = Enum.reduce(1..(n + 1), simulated(dir, rapid), fn _, s -> TouchWatch.check(s) end)
      assert %{outcome: :limit, attempts: 0, kicks: ^n, cleared: 0} = s
    end
  end

  @tag :tmp_dir
  test "IRQ進行、チャネル変更、読み書き失敗で連続測定を中断する", %{tmp_dir: dir} do
    s = simulated(dir, true) |> TouchWatch.check()
    irq = File.read!(s.irq_path)
    File.write!(s.irq_path, String.replace(irq, "3: 4", "3: 5"))
    assert %{outcome: :changed, kicks: 1} = TouchWatch.check(s)
    File.write!(s.irq_path, irq)
    File.write!(s.devmem <> ".value", "0x00400000")
    assert %{outcome: :changed, kicks: 1} = TouchWatch.check(s)
    File.write!(s.devmem <> ".value", "0x00800000")
    File.write!(s.devmem, "#!/bin/sh\n[ \"$#\" = 1 ] && echo 0x00800000\n")
    assert %{outcome: :write_error, attempts: 0} = TouchWatch.check(s)
    File.rm!(s.devmem)
    assert %{outcome: :read_error, attempts: 0} = TouchWatch.check(s)
  end
end
