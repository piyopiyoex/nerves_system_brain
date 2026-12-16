import Config

Application.start(:nerves_bootstrap)

# Keep application-owned firmware files with the application, as generated
# Nerves projects do. The System overlay remains responsible for PW-SH6 setup.
config :nerves, :firmware, rootfs_overlay: "rootfs_overlay"

config :nerves, source_date_epoch: System.get_env("SOURCE_DATE_EPOCH", "0")

if Mix.target() == :host do
  import_config "host.exs"
else
  import_config "target.exs"
end
