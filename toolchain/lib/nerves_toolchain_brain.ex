defmodule NervesToolchainBrain do
  @moduledoc false

  use Nerves.Package.Platform

  @impl Nerves.Package.Platform
  def bootstrap(_package), do: :ok

  @impl Nerves.Package.Platform
  def build_path_link(package) do
    reusable_toolchain_path(package) || "Use the Buildroot/Bootlin toolchain artifact"
  end

  @impl Nerves.Artifact.BuildRunner
  def build(package, _toolchain, _options) do
    case reusable_toolchain_path(package) do
      nil ->
        {:error,
         "Build nerves_system_brain with `just local-build`, or publish a Brain toolchain artifact before compiling without o/host"}

      path ->
        {:ok, path}
    end
  end

  @impl Nerves.Artifact.BuildRunner
  def archive(package, _toolchain, options) do
    case reusable_toolchain_path(package) do
      nil ->
        {:error,
         "Build nerves_system_brain with `just local-build` before packaging the Brain toolchain artifact"}

      toolchain_path ->
        archive_reusable_toolchain(package, toolchain_path, options)
    end
  end

  @impl Nerves.Artifact.BuildRunner
  def clean(package) do
    _ = File.rm_rf(cached_artifact_path(package))
    :ok
  end

  defp archive_reusable_toolchain(package, toolchain_path, options) do
    name = Keyword.get(options, :name, "#{package.app}-#{package.version}.tar.xz")
    archive_path = options |> Keyword.get(:path, File.cwd!()) |> Path.expand() |> Path.join(name)
    source_name = Path.basename(toolchain_path)
    archive_root = Atom.to_string(package.app)

    # リンク先は書き換えず、アーカイブ内のファイル名だけを変更する。
    transform =
      "flags=rh;s,^#{source_name}/,#{archive_root}/,;" <>
        "s,^VERSION$,#{archive_root}/nerves-toolchain.tag,"

    # Buildroot のホスト用ツールにはビルド元の絶対パスが残る。
    # クロスコンパイラのラッパー、Bootlin SDK、ターゲット用 sysroot に限定する。
    binaries =
      Path.wildcard(Path.join(toolchain_path, "bin/arm-linux-*"))
      |> Enum.map(&Path.relative_to(&1, Path.dirname(toolchain_path)))

    File.mkdir_p!(Path.dirname(archive_path))

    case System.cmd(
           "tar",
           [
             "--create",
             "--xz",
             "--file",
             archive_path,
             "--transform",
             transform,
             "--directory",
             Path.dirname(toolchain_path),
             "#{source_name}/bin/toolchain-wrapper",
             "#{source_name}/opt/ext-toolchain",
             "#{source_name}/arm-buildroot-linux-gnueabi/sysroot"
           ] ++
             binaries ++
             [
               "--directory",
               Path.expand(package.path),
               "VERSION"
             ],
           stderr_to_stdout: true
         ) do
      {_output, 0} -> {:ok, archive_path}
      {output, _status} -> {:error, output}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp reusable_toolchain_path(package) do
    system_root = Path.expand("..", package.path)
    path = Path.join(system_root, "o/brain/host")

    if File.dir?(Path.join(path, "bin")) do
      path
    end
  end

  defp cached_artifact_path(package) do
    Path.join(Nerves.Paths.artifact_dir(), "#{package.app}-#{package.version}")
  end
end
