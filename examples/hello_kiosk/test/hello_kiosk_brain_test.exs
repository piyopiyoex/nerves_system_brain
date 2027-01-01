defmodule HelloKioskBrainTest do
  use ExUnit.Case

  doctest HelloKioskBrain

  test "本体マイクの異常な PCM を途中からでも検出し、無音や通常の波形は許可する" do
    alias HelloKioskBrain.Recorder
    quiet = :binary.copy(<<0::32, -37::signed-little-16, 0::16>>, 256)
    noise = :binary.copy(<<-32768::signed-little-16, 8190::little-16, 0::32>>, 128)
    refute Recorder.abnormal_pcm?(quiet)
    assert Recorder.abnormal_pcm?(quiet <> noise)
  end

  test "greets the world" do
    assert HelloKioskBrain.hello() == :world
  end

  test "Kiosk key sound is a packaged 48 kHz stereo WAV" do
    wav_path = Path.expand("../priv/audio/key.wav", __DIR__)
    wav = File.read!(wav_path)

    assert <<
             "RIFF",
             riff_size::little-32,
             "WAVEfmt ",
             16::little-32,
             1::little-16,
             2::little-16,
             48_000::little-32,
             192_000::little-32,
             4::little-16,
             16::little-16,
             "data",
             data_size::little-32,
             pcm::binary
           >> = wav

    assert riff_size == byte_size(wav) - 8
    assert data_size == byte_size(pcm)
    assert rem(data_size, 4) == 0
  end

  test "battery percentage uses separate measured-voltage estimate curves" do
    alias HelloKioskBrain.Battery

    assert Battery.percent_for(3_700) == 10
    assert Battery.percent_for(3_725, :rest) == 15
    assert Battery.percent_for(3_595, :loaded) == 20
    assert Battery.percent_for(3_612, :loaded) == 25
    assert Battery.percent_for(4_200, :rest) == 100
    assert Battery.percent_for(3_000, :loaded) == 0
  end

  test "BootLoop requires an explicit, bounded test config" do
    assert :ok = HelloKioskBrain.BootLoop.validate_config("p10-base-30", 30, 5)
    assert :ok = HelloKioskBrain.BootLoop.validate_config("p10-safe_100", 100, 60)
    assert {:error, :run_id} = HelloKioskBrain.BootLoop.validate_config("../bad", 30, 5)
    assert {:error, :count} = HelloKioskBrain.BootLoop.validate_config("p10", 101, 5)
    assert {:error, :delay} = HelloKioskBrain.BootLoop.validate_config("p10", 30, 4)
  end

  test "p4 is formatted only after explicit blank-media provisioning" do
    alias HelloKioskBrain.StorageInit

    assert %{id: StorageInit} = StorageInit.child_spec([])
    assert StorageInit.format_decision("fresh", :unmounted) == :format
    assert StorageInit.format_decision("ready", :unmounted) == :mount
    assert StorageInit.format_decision(nil, :unmounted) == :mount
    assert StorageInit.format_decision("ready", :mounted) == :keep
    assert StorageInit.format_decision("fresh", {:error, :mounted_read_only}) == :fail_closed
    assert StorageInit.format_decision("unexpected", :unmounted) == :fail_closed
  end

  test "power-cut harness requires bounded explicit settings and checks its record" do
    alias HelloKioskBrain.StoragePowerCutTest

    assert :ok = StoragePowerCutTest.validate_config("storage-30", 30, 500)
    assert {:error, :run_id} = StoragePowerCutTest.validate_config("../bad", 30, 500)
    assert {:error, :power_cuts} = StoragePowerCutTest.validate_config("storage", 31, 500)
    assert {:error, :interval} = StoragePowerCutTest.validate_config("storage", 30, 100)

    record = %{
      status: "running",
      run_id: "storage-30",
      power_cut_limit: 30,
      power_cuts: 2,
      sequence: 91,
      interval_ms: 500,
      boot_id: "test-boot"
    }

    encoded = StoragePowerCutTest.encode_record(record)
    assert {:ok, %{power_cuts: 2, sequence: 91}} = StoragePowerCutTest.decode_record(encoded)
    assert {:error, :corrupt_record} = StoragePowerCutTest.decode_record(encoded <> "corrupt")
  end

  @tag :tmp_dir
  test "durable file replaces and appends complete records", %{tmp_dir: root} do
    path = Path.join(root, "state.term")

    assert :ok = HelloKioskBrain.DurableFile.atomic_write(path, "old\n")
    assert File.read!(path) == "old\n"

    assert :ok = HelloKioskBrain.DurableFile.atomic_write(path, "new\n")
    assert File.read!(path) == "new\n"

    assert :ok = HelloKioskBrain.DurableFile.append_sync(path, "next\n")
    assert File.read!(path) == "new\nnext\n"
    refute File.exists?(path <> ".tmp")
  end

  @tag :tmp_dir
  test "power history and sanitized events persist through DurableFile", %{tmp_dir: root} do
    alias HelloKioskBrain.PowerLog

    {:ok, _pid} =
      PowerLog.start_link(
        history_path: Path.join(root, "power_history.csv"),
        events_path: Path.join(root, "power_events.csv"),
        battery_log: Path.join(root, "battery.log"),
        min_epoch: 0
      )

    PowerLog.sample(%{mv: 4_139, pct: 93, on_5v: true})
    PowerLog.sample(%{mv: 4_100, pct: 91, on_5v: nil})
    PowerLog.event("5V", "USB, connected\nverified")

    assert %{hist: [{_time1, 4_139, 93, "5V"}, {_time2, 4_100, nil, "不明"}], events: events} =
             PowerLog.snapshot(10_000)

    assert {_, "5V", "USB  connected verified"} = hd(events)
    assert File.read!(Path.join(root, "power_history.csv")) =~ "4139"
    assert File.read!(Path.join(root, "power_events.csv")) =~ "USB  connected verified"
  end

  @tag :tmp_dir
  test "PowerLog reads the latest previous exit from BootTrace", %{tmp_dir: root} do
    alias HelloKioskBrain.PowerLog

    boot_trace_path = Path.join(root, "boot.log")

    File.write!(
      boot_trace_path,
      "10 application start boot_id=old powerup=0x1 previous_exit=poweroff\n" <>
        "20 poweroff sts=0x0\n" <>
        "30 application start boot_id=current powerup=0x2 slot=b uuid=id validation=unvalidated previous_exit=ungraceful (reboot) " <>
        "uboot_watchdog_disable=:ok power_reset_register=0x0\n" <>
        "40 kiosk launcher start requested\n"
    )

    {:ok, _pid} =
      PowerLog.start_link(
        history_path: Path.join(root, "history.csv"),
        events_path: Path.join(root, "events.csv"),
        battery_log: Path.join(root, "battery.log"),
        boot_trace_path: boot_trace_path,
        min_epoch: 0
      )

    assert %{events: [{_time, "起動", "前回: ungraceful (reboot)"} | _]} =
             PowerLog.snapshot(10_000)
  end

  test "host config never enables boot watchdog fault injection" do
    host_config = Config.Reader.read!(Path.expand("../config/host.exs", __DIR__))
    app_config = host_config[:hello_kiosk_brain]

    target_config =
      Config.Reader.read!(Path.expand("../config/target.exs", __DIR__),
        env: :prod,
        target: :brain
      )
      |> Keyword.fetch!(:hello_kiosk_brain)

    assert app_config[:experimental_uboot_watchdog] == false
    assert app_config[:experimental_pre_app_hang] == false
    assert target_config[:experimental_uboot_watchdog] == false
    assert target_config[:experimental_pre_app_hang] == false
  end

  test "SSH password fallback keeps the PW-SH6 lightweight credentials" do
    assert HelloKioskBrain.SshAuth.check_password("user", "brain")
    assert HelloKioskBrain.SshAuth.check_password(~c"user", ~c"brain")
    refute HelloKioskBrain.SshAuth.check_password("user", "wrong")
    refute HelloKioskBrain.SshAuth.check_password("other", "brain")
  end

  test "SSH IEx dot file enables Nerves and kiosk helpers" do
    dot_iex = Path.expand("../rootfs_overlay/etc/iex.exs", __DIR__)
    {:ok, quoted} = Code.string_to_quoted(File.read!(dot_iex))

    {_quoted, helpers} =
      Macro.prewalk(quoted, %{motd: false, toolshed: false, kiosk: false}, fn
        {{:., _, [{:__aliases__, _, [:NervesMOTD]}, :print]}, _, []} = node, acc ->
          {node, %{acc | motd: true}}

        {:use, _, [{:__aliases__, _, [:Toolshed]}]} = node, acc ->
          {node, %{acc | toolshed: true}}

        {:import, _,
         [
           {:__aliases__, _, [:HelloKioskBrain, :IExHelpers]},
           [only: [status: 0, restart_kiosk: 0, boot_history: 0]]
         ]} =
            node,
        acc ->
          {node, %{acc | kiosk: true}}

        node, acc ->
          {node, acc}
      end)

    assert helpers == %{motd: true, toolshed: true, kiosk: true}
  end

  test "Kiosk firmware に再起動と終了レポートの設定を組み込む" do
    system_path = Path.expand("../../../rootfs_overlay/etc/erlinit.config", __DIR__)
    system_config = File.read!(system_path)
    target_path = Path.expand("../config/target.exs", __DIR__)
    target_config = Config.Reader.read!(target_path, env: :prod, target: :brain)
    assert target_config[:nerves][:firmware][:rootfs_type] == :ext4
    assert target_config[:nerves][:firmware][:fwup_conf] == nil
    kiosk_erlinit = target_config[:nerves][:erlinit]

    assert system_config =~ "--run-on-exit /bin/sh"
    assert system_config =~ "--pre-run-exec /usr/bin/prepare_brain_hardware"
    assert kiosk_erlinit[:run_on_exit] == nil
    assert kiosk_erlinit[:reboot_on_exit]
    assert kiosk_erlinit[:graceful_shutdown_timeout] == 15_000
    assert kiosk_erlinit[:shutdown_report] == "/root/shutdown_report.txt"
    assert target_config[:nerves_runtime][:init_module] == HelloKioskBrain.StorageInit
  end

  test "Draw preserves the KIOSK API while producing LovyanGFX commands" do
    assert HelloKioskBrain.Draw.clear(0x00182F) == {:fill_screen, {:rgb888, 0x00182F}}

    assert HelloKioskBrain.Draw.rect(1, 2, 3, 4, "50dc78") ==
             {:fill_rect, 1, 2, 3, 4, {:rgb888, 0x50DC78}}

    assert HelloKioskBrain.Draw.text(10, 20, :mc, :jp24, 0xFFFFFF, "日本語") == [
             {:set_text_datum, :middle_center},
             {:set_text_color, {:rgb888, 0xFFFFFF}},
             {:draw_string, "日本語", 10, 20, :japan_gothic_24}
           ]
  end

  test "Wi-Fi settings validate SSID and WPA2 passphrase without touching host networking" do
    alias HelloKioskBrain.WifiConfig

    assert :ok == WifiConfig.validate("home-network", "secret123")
    assert {:error, :ssid} == WifiConfig.validate("", "secret123")
    assert {:error, :pw} == WifiConfig.validate("home", "short")
    assert {:error, :chars} == WifiConfig.validate("home\n", "secret123")
    assert WifiConfig.max_networks() == 6
  end

  test "all Draw commands are accepted by LovyanGFX" do
    commands = [
      HelloKioskBrain.Draw.clear(0),
      HelloKioskBrain.Draw.rect(1, 2, 3, 4, 0x112233),
      HelloKioskBrain.Draw.frame(1, 2, 3, 4, 0x112233),
      HelloKioskBrain.Draw.rrect(1, 2, 3, 4, 1, 0x112233),
      HelloKioskBrain.Draw.rframe(1, 2, 3, 4, 1, 0x112233),
      HelloKioskBrain.Draw.line(1, 2, 3, 4, 0x112233),
      HelloKioskBrain.Draw.circle(1, 2, 3, 0x112233),
      HelloKioskBrain.Draw.fcircle(1, 2, 3, 0x112233),
      HelloKioskBrain.Draw.tri(1, 2, 3, 4, 5, 6, 0x112233),
      HelloKioskBrain.Draw.text(1, 2, "tl", "jp8", 0x112233, "Brain")
    ]

    assert {:ok, normalized} = commands |> List.flatten() |> LovyanGFX.Command.normalize()
    assert length(normalized) == 12
  end

  test "host starts without hardware workers and rejects hardware clock writes" do
    assert Supervisor.which_children(HelloKioskBrain.Supervisor) == []
    assert {:error, :unsupported_target} = HelloKioskBrain.BrainClock.set_time(1_800_000_000)
    assert {:error, :kiosk_unavailable} = HelloKioskBrain.IExHelpers.restart_kiosk()
    refute HelloKioskBrain.Backlight.available?()
    assert :error == HelloKioskBrain.Backlight.set_level(3)
  end

  test "clock accepts only the range supported by the existing boot helper" do
    alias HelloKioskBrain.BrainClock
    refute BrainClock.valid_epoch?(1_704_067_199)
    assert BrainClock.valid_epoch?(1_704_067_200)
    assert BrainClock.valid_epoch?(2_147_483_646)
    refute BrainClock.valid_epoch?(2_147_483_647)
  end

  @tag :tmp_dir
  test "migrates legacy files once and keeps data from the community firmware", %{tmp_dir: root} do
    app_dir = Path.join(root, "hello_kiosk")
    memo = Path.join(app_dir, "memo_strokes.bin")
    settings = Path.join(app_dir, "kiosk_settings.term")

    File.mkdir_p!(app_dir)
    File.write!(Path.join(root, "memo_strokes.bin"), "legacy memo")
    File.write!(Path.join(root, "kiosk_settings.term"), "%{vol: 2}")
    File.write!(settings, "%{vol: 7}")

    assert :ok = HelloKioskBrain.Data.migrate(root)
    assert File.read!(memo) == "legacy memo"
    assert File.read!(settings) == "%{vol: 7}"
    assert File.read!(Path.join(root, "memo_strokes.bin")) == "legacy memo"

    File.rm!(memo)
    assert :ok = HelloKioskBrain.Data.migrate(root)
    refute File.exists?(memo)
  end

  test "restores known settings from a legacy file containing unknown keys" do
    assert HelloKioskBrain.Mixer.parse_settings(
             "%{vol: 7, bl: 3, route: :headphone, chg: 1, net_mode: 2, unknown_legacy_flag: 5}"
           ) == %{vol: 7, bl: 3, route: :headphone, chg: 1, net_mode: 2}

    assert HelloKioskBrain.Mixer.parse_settings("%{vol: System.system_time()}") == %{}

    assert HelloKioskBrain.Mixer.parse_settings(
             "%{camera_url: \"http://camera.local/snapshot.jpg\", unknown_setting: \"ignored\"}"
           ) == %{camera_url: "http://camera.local/snapshot.jpg"}

    oversized_url = String.duplicate("a", 513)
    assert HelloKioskBrain.Mixer.parse_settings("%{camera_url: #{inspect(oversized_url)}}") == %{}
  end

  test "flight, world and planetarium frames normalize without hardware" do
    alias HelloKioskBrain.{FlightDemo, WorldDemo, StarDemo}
    now = -100_000

    for commands <- [
          FlightDemo.full(FlightDemo.step(FlightDemo.new(now), now + 100)),
          WorldDemo.full(WorldDemo.init(now)),
          StarDemo.full(StarDemo.init(now))
        ] do
      assert {:ok, normalized} = commands |> List.flatten() |> LovyanGFX.Command.normalize()
      assert normalized != []
    end
  end
end
