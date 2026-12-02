defmodule HelloKioskBrain.Data do
  @moduledoc false
  require Logger

  @legacy_files ~w(kiosk_settings.term memo_strokes.bin)

  def migrate(root \\ "/data") do
    dest = Path.join(root, "hello_kiosk")
    marker = Path.join(dest, ".legacy-migrated")

    with :ok <- File.mkdir_p(dest),
         false <- File.exists?(marker),
         :ok <- migrate_files(root, dest),
         :ok <- File.write(marker, "") do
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
      temp = destination <> ".migration"
      File.rm(temp)

      try do
        case File.copy(source, temp) do
          {:ok, _bytes} ->
            # Link within the same filesystem so readers see the complete copy.
            case File.ln(temp, destination) do
              {:error, :eexist} -> :ok
              result -> result
            end

          {:error, :enoent} ->
            :ok

          error ->
            error
        end
      after
        File.rm(temp)
      end
    end
  end
end
