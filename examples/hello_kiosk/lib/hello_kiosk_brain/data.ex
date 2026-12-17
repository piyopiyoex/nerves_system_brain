defmodule HelloKioskBrain.Data do
  @moduledoc false
  require Logger

  @legacy_files ~w(kiosk_settings.term memo_strokes.bin)

  def migrate(root \\ "/data") do
    dest = Path.join(root, "hello_kiosk")
    marker = Path.join(dest, ".legacy-migrated")

    with :ok <- HelloKioskBrain.DurableFile.ensure_directory(dest),
         false <- File.exists?(marker),
         :ok <- migrate_files(root, dest),
         :ok <- HelloKioskBrain.DurableFile.atomic_write(marker, "") do
      :ok
    else
      true -> :ok
      {:error, reason} -> Logger.warning("Kiosk data migration failed: #{inspect(reason)}")
    end
  end

  defp migrate_files(root, dest) do
    Enum.reduce_while(@legacy_files, :ok, fn file, :ok ->
      case import_file(Path.join(root, file), Path.join(dest, file)) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp import_file(source, destination) do
    if File.exists?(destination) do
      :ok
    else
      case File.read(source) do
        {:ok, contents} ->
          case HelloKioskBrain.DurableFile.atomic_write(destination, contents) do
            :ok -> :ok
            {:error, :eexist} -> :ok
            error -> error
          end

        {:error, :enoent} ->
          :ok

        error ->
          error
      end
    end
  end
end
