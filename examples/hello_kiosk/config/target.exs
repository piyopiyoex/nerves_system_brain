import Config

config :nerves_motd,
  logo: [
    IO.ANSI.color(74),
    File.read!(Path.expand("logo.txt", __DIR__)),
    IO.ANSI.reset()
  ]

# Nerves の fwup 呼び出し前に機種別 boot files を確定する。
# fwup には NERVES_FW_* が渡るが BRAIN_* は渡らないため、helper が
# 機種別の静的 fwup.conf を生成する。テストが target config を読むだけの
# 場合は Nerves 環境がないため、helper は実行しない。
if nerves_system = System.get_env("NERVES_SYSTEM") do
  fwup_prepare = Path.join(nerves_system, "scripts/prepare_fwup_config.sh")

  fwup_conf =
    case System.cmd(fwup_prepare, [],
           env: [{"MIX_BUILD_PATH", Mix.Project.build_path()}],
           stderr_to_stdout: true
         ) do
      {path, 0} ->
        String.trim(path)

      {output, status} ->
        raise "failed to prepare model-specific fwup.conf (#{status}):\n#{output}"
    end

  # PW-SH 系の A/B rootfs image には ext4 を使う。
  config :nerves, :firmware, rootfs_type: :ext4, fwup_conf: fwup_conf
else
  config :nerves, :firmware, rootfs_type: :ext4
end

# Follow the normal Nerves application composition: infrastructure starts
# before the kiosk so SSH/network access survives application failures.
config :logger, backends: [RingLogger]

# Validate a tentative A/B update only after every release application starts.
# If startup stalls, Erlang heart reboots after the guard timeout and U-Boot
# selects the fallback slot that it armed before the tentative boot.
config :nerves_runtime, startup_guard_enabled: true
config :nerves_runtime, init_module: HelloKioskBrain.StorageInit

# VM の予期しない終了から復旧し、終了理由を SD のデータ領域に残す。
config :nerves, :erlinit,
  run_on_exit: nil,
  reboot_on_exit: true,
  graceful_shutdown_timeout: 15_000,
  shutdown_report: "/root/shutdown_report.txt"

config :nerves, application_sort: [init: [:nerves_runtime, :nerves_pack]]

# Use the developer's public keys when available. Keep the lightweight password
# callback as a PW-SH6-specific fallback until NervesSSH startup cost is measured
# on the ARMv5 device.
keys =
  System.user_home!()
  |> Path.join(".ssh/id_{rsa,ecdsa,ed25519}.pub")
  |> Path.wildcard()

config :nerves_ssh,
  authorized_keys: Enum.map(keys, &File.read!/1),
  iex_opts: [dot_iex: "/etc/iex.exs"],
  daemon_option_overrides: [
    pwdfun: {HelloKioskBrain.SshAuth, :check_password, 2}
  ]

# Device Tree decides whether USB0 is host or peripheral. The System only creates
# the NCM gadget in peripheral mode; VintageNet owns addressing and DHCP.
# Missing interfaces are fine: VintageNet activates them when the kernel exposes
# them (usb0 for NCM, eth0 for a USB Ethernet adapter, wlan0 for USB WiFi).
config :vintage_net,
  regulatory_domain: "JP",
  config: [
    {"usb0", %{type: VintageNetDirect}},
    {"eth0",
     %{
       type: VintageNetEthernet,
       ipv4: %{method: :dhcp}
     }},
    {"wlan0", %{type: VintageNetWiFi}}
  ]

config :mdns_lite,
  hosts: [:hostname, "nerves"],
  ttl: 120,
  services: [
    %{protocol: "ssh", transport: "tcp", port: 22},
    %{protocol: "sftp-ssh", transport: "tcp", port: 22},
    %{protocol: "epmd", transport: "tcp", port: 4369}
  ]

config :hello_kiosk_brain,
  target: :brain,
  boot_trace: true,
  experimental_uboot_watchdog: System.get_env("BRAIN_KIOSK_UBOOT_WDOG") == "1",
  experimental_pre_app_hang: System.get_env("BRAIN_KIOSK_TEST_PRE_APP_HANG") == "1",
  backlight_enabled: System.get_env("BRAIN_KIOSK_PWM") == "1",
  video_demo: System.get_env("BRAIN_DEMO_VIDEO") == "1",
  midi_demo: System.get_env("BRAIN_DEMO_MIDI") == "1",
  # PMU charge register writes remain disabled unless a developer explicitly
  # opts into this experimental hardware control.
  charger_control_enabled: System.get_env("BRAIN_KIOSK_CHARGER_CONTROL") == "1",
  rtc_writes_enabled: System.get_env("BRAIN_KIOSK_RTC") == "1",
  kiosk_start_delay_ms: 3_000,
  camera_monitor: [
    snapshot_url: nil,
    interval_ms: 500,
    retry_ms: 1_000,
    request_timeout_ms: 4_000,
    stop_timeout_ms: 1_000,
    max_jpeg_bytes: 2 * 1024 * 1024,
    scale: 4
  ]
