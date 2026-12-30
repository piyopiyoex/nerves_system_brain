defmodule NervesSystemBrain.MixProject do
  use Mix.Project

  @github_repository "piyopiyoex/nerves_system_brain"
  @app :nerves_system_brain
  @source_url "https://github.com/#{@github_repository}"
  @version Path.join(__DIR__, "VERSION")
           |> File.read!()
           |> String.trim()

  def project do
    [
      app: @app,
      version: @version,
      elixir: "~> 1.18",
      archives: [nerves_bootstrap: "~> 1.17"],
      compilers: Mix.compilers() ++ [:nerves_package],
      build_embedded: Mix.env() == :prod,
      start_permanent: Mix.env() == :prod,
      description: "Experimental Nerves system for SHARP Brain PW-SH6",
      package: package(),
      nerves_package: nerves_package(),
      deps: deps(),
      aliases: [
        {:loadconfig, [&bootstrap/1]}
      ]
    ]
  end

  def application do
    []
  end

  defp deps do
    [
      {:nerves, "~> 2.0.0-pre.14", runtime: false},
      {:nerves_system_br, "1.34.3", runtime: false},
      {:nerves_toolchain_brain, path: "toolchain", runtime: false},
      {:nerves_system_linter, "~> 0.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp bootstrap(args) do
    set_target()
    Application.ensure_all_started(:nerves_bootstrap)
    Mix.Task.run("loadconfig", args)
  end

  defp set_target do
    if function_exported?(Mix, :target, 1) do
      apply(Mix, :target, [:brain])
    else
      System.put_env("MIX_TARGET", "brain")
    end
  end

  defp nerves_package do
    [
      type: :system,
      artifact_sites: [
        {:github_releases, @github_repository}
      ],
      platform: NervesSystemBrain.Platform,
      platform_config: [
        defconfig: "nerves_defconfig"
      ],
      env: [
        {"TARGET_ARCH", "arm"},
        {"TARGET_CPU", "arm926ej_s"},
        {"TARGET_OS", "linux"},
        {"TARGET_ABI", "gnueabi"},
        {"TARGET_GCC_FLAGS", "-marm -mcpu=arm926ej-s -mfloat-abi=soft"}
      ],
      # 利用ガイドの更新だけで配布済みの System を無効にしない。
      checksum: package_files() -- ["docs", "README.md"]
    ]
  end

  defp package do
    [
      files: package_files(),
      licenses: [
        "Apache-2.0",
        "CC-BY-4.0",
        "CC0-1.0",
        "GPL-2.0-only",
        "GPL-2.0-or-later",
        "LicenseRef-Atheros-Firmware",
        "LicenseRef-Atheros-Open-HTC-Firmware",
        "LicenseRef-Realtek-WiFi-Firmware"
      ],
      links: %{"GitHub" => @source_url}
    ]
  end

  defp package_files do
    [
      ".tool-versions",
      "LICENSES/*",
      "NOTICE",
      "docs",
      # 取得した固定版の 3 ファイルは tools/fetch_boot_assets.sh の SHA256 で管理する。
      # 取得前の利用者と取得後のビルド環境で同じ artifact 名にする。
      "boot/README.md",
      "boot/imx28-pwsh6-peripheral.dt*",
      "boot/uEnv*.txt",
      "boot/patches",
      "boot/uboot-patches",
      "fwup_include",
      "lib",
      "rootfs_overlay",
      "tools",
      "src/brain_rtc.c",
      "src/brain_fsync_dir.c",
      "toolchain/lib",
      "toolchain/UPSTREAM",
      "toolchain/VERSION",
      "toolchain/defconfig",
      "toolchain/mix.exs",
      "busybox.fragment",
      "Config.in",
      "fwup.conf",
      "fwup-ops.conf",
      "mix.exs",
      "nerves_defconfig",
      "post-build.sh",
      "README.md",
      "REUSE.toml",
      "VERSION"
    ]
  end
end
