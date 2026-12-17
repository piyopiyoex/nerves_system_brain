defmodule HelloKioskBrain.DurableFile do
  @moduledoc """
  p4 に置く小さな永続レコード向けのファイル操作。

  rename の前にファイルを同期し、メタデータ変更後に親ディレクトリを同期する。
  """

  def atomic_write(path, contents) when is_binary(path) and is_binary(contents) do
    temporary = path <> ".tmp"

    with :ok <- ensure_directory(Path.dirname(path)),
         :ok <- write_sync(temporary, [:write, :raw, :binary], contents),
         :ok <- File.rename(temporary, path),
         :ok <- sync_directory(Path.dirname(path)) do
      :ok
    else
      {:error, _reason} = error ->
        File.rm(temporary)
        error
    end
  end

  def append_sync(path, contents) when is_binary(path) and is_binary(contents) do
    with :ok <- ensure_directory(Path.dirname(path)),
         :ok <- write_sync(path, [:append, :raw, :binary], contents),
         :ok <- sync_directory(Path.dirname(path)) do
      :ok
    end
  end

  def sync_parent(path) when is_binary(path), do: sync_directory(Path.dirname(path))

  def ensure_directory(path) when is_binary(path) do
    case File.stat(path) do
      {:ok, %{type: :directory}} ->
        :ok

      {:ok, _other} ->
        {:error, :enotdir}

      {:error, :enoent} ->
        parent = Path.dirname(path)

        with :ok <- ensure_directory(parent),
             :ok <- File.mkdir(path),
             :ok <- sync_directory(parent) do
          :ok
        else
          {:error, :eexist} -> if(File.dir?(path), do: :ok, else: {:error, :enotdir})
          error -> error
        end

      error ->
        error
    end
  end

  defp write_sync(path, modes, contents) do
    case File.open(path, modes, fn file ->
           with :ok <- :file.write(file, contents),
                :ok <- :file.sync(file) do
             :ok
           end
         end) do
      {:ok, :ok} -> :ok
      {:ok, {:error, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp sync_directory(path) do
    {executable, args} =
      if Application.get_env(:hello_kiosk_brain, :target) == :brain do
        {"/usr/bin/brain-fsync-dir", [path]}
      else
        {"sync", ["-f", path]}
      end

    case System.cmd(executable, args, stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {output, status} -> {:error, {:directory_sync_failed, status, String.trim(output)}}
    end
  rescue
    error -> {:error, {:directory_sync_failed, Exception.message(error)}}
  end
end
