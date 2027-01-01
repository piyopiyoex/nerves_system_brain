defmodule HelloKioskBrain.MixProject do
  use Mix.Project

  @app :hello_kiosk_brain
  @version "0.1.0"
  @all_targets [:brain]

  def project do
    [
      app: @app,
      version: @version,
      elixir: "~> 1.18",
      archives: [nerves_bootstrap: "~> 1.17"],
      compilers: Mix.compilers() ++ [:elixir_make],
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      releases: [{@app, release()}]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :runtime_tools, :inets, :ssl],
      mod: {HelloKioskBrain.Application, []}
    ]
  end

  def cli do
    [preferred_targets: [run: :host, test: :host]]
  end

  defp deps do
    [
      {:nerves, "~> 2.0.0-pre.14", runtime: false},
      {:elixir_make, "~> 0.9", runtime: false},
      {:lovyangfx_elixir, github: "piyopiyoex/lovyangfx_elixir", tag: "v0.2.0"},
      {:ring_logger, "~> 0.11"},
      {:toolshed, "~> 0.5"},
      {:nerves_runtime, "~> 0.13.9"},
      {:muontrap, "~> 2.1", targets: @all_targets},
      {:nerves_ssh, "~> 2.0", targets: @all_targets},
      {:nerves_pack, "~> 0.7", targets: @all_targets}
    ] ++ system(Mix.target())
  end

  defp system(:host), do: []

  defp system(:brain) do
    [
      {:nerves_system_brain, path: "../..", runtime: false, targets: :brain}
    ]
  end

  defp system(target), do: raise("unsupported MIX_TARGET: #{inspect(target)}")

  defp aliases do
    [
      setup: ["deps.get"]
    ]
  end

  # Nerves が :assemble の直後に挿入するイメージ作成処理より先に素材を配置する。
  defp init_release(release) do
    release = Nerves.init_release(release)
    index = Enum.find_index(release.steps, &(:assemble == &1))
    %{release | steps: List.insert_at(release.steps, index + 1, &reference_assets/1)}
  end

  # 移植元のローカル素材は組み立て済みの release にだけ反映する。
  # 開発用 priv はホスト試験と共有されるので上書きしない。
  defp reference_assets(release) do
    if source = System.get_env("BRAIN_DEMO_SOURCE") do
      dest = Path.join([release.path, "lib", "#{@app}-#{@version}", "priv"])

      for name <- ~w(duet.wav duet_timeline.term) do
        copy_asset(source, dest, "audio/papapa/#{name}")
      end

      File.cp!(Path.join(source, "NOTICE"), Path.join(dest, "audio/papapa/NOTICE"))

      for folder <- ~w(time alpha),
          wav <- Path.wildcard(Path.join([source, "priv", "audio", folder, "*.wav"])) do
        copy_asset(source, dest, "audio/#{folder}/#{Path.basename(wav)}")
      end

      for {flag, data} <- [
            {"BRAIN_HWRECOG", "handwriting/handwriting-ja.hwq"},
            {"BRAIN_KKCONV", "kkc/anthy.dic"}
          ],
          System.get_env(flag) not in [nil, ""] do
        copy_asset(source, dest, data)
      end
    end

    release
  end

  defp copy_asset(source, dest, relative) do
    path = Path.join(dest, relative)
    File.mkdir_p!(Path.dirname(path))
    File.cp!(Path.join([source, "priv", relative]), path)
  end

  defp release do
    if Mix.target() in @all_targets do
      [
        overwrite: true,
        cookie: "#{@app}_cookie",
        include_erts: &Nerves.erts/0,
        steps: [&init_release/1, :assemble],
        strip_beams: true
      ]
    else
      [
        include_erts: false,
        strip_beams: true,
        quiet: true
      ]
    end
  end
end
