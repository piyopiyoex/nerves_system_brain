import Config

# ホストでは既存の udevd に任せ、NervesUEvent の警告を出さない。
config :nerves_uevent, manage_udev: false

config :nerves_runtime,
  kv_backend:
    {Nerves.Runtime.KVBackend.InMemory,
     contents: %{
       "nerves_fw_active" => "a",
       "a.nerves_fw_architecture" => "generic",
       "a.nerves_fw_description" => "N/A",
       "a.nerves_fw_platform" => "host",
       "a.nerves_fw_version" => "0.0.0"
     }}

config :hello_kiosk_brain,
  target: :host,
  video_demo: false,
  midi_demo: false,
  boot_trace: false,
  experimental_uboot_watchdog: false,
  experimental_pre_app_hang: false,
  kiosk_start_delay_ms: 0
