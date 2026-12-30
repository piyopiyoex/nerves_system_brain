defmodule HelloKioskBrain.WordStore do
  @moduledoc "番号付きノートと名前付き文書の保存。下書きは本文とは別に同期する。"
  alias HelloKioskBrain.DurableFile
  @limit 8192
  @slots 1..8

  def limit, do: @limit
  def path(dir, id), do: Path.join(dir, "#{id}.txt")

  def valid_name?(name) do
    String.valid?(name) and byte_size(name) <= 120 and String.length(name) in 1..32 and
      String.trim(name) == name and not String.starts_with?(name, ".") and
      not String.contains?(name, ["/", "\\"]) and not Regex.match?(~r/\p{Cc}/u, name)
  end

  defp id(name) when name in ~w(1 2 3 4 5 6 7 8), do: String.to_integer(name)
  defp id(name), do: name

  def list(dir) do
    files =
      case File.ls(dir) do
        {:ok, files} -> files
        _ -> []
      end

    named =
      for file <- files,
          String.valid?(file),
          file = String.replace_suffix(file, ".txt.draft", ".txt"),
          String.ends_with?(file, ".txt"),
          name = Path.rootname(file),
          valid_name?(name),
          do: id(name)

    (named ++ Enum.to_list(@slots))
    |> Enum.uniq()
    |> Enum.sort_by(fn key ->
      case File.lstat(path(dir, key), time: :posix) do
        {:ok, stat} -> {0, -stat.mtime, key}
        _ -> {1, 0, key}
      end
    end)
  end

  # 手書きの保存先は変更せず、文書に収まる末尾の行を複製する。
  def history(path) do
    with {:ok, %{type: :regular, size: size}} when size > 0 <- File.stat(path),
         {:ok, {:ok, bytes}} <-
           File.open(
             path,
             [:read, :binary, :raw],
             &:file.pread(&1, max(0, size - @limit), @limit)
           ) do
      text =
        case :binary.split(bytes, "\n") do
          _ when size <= @limit -> bytes
          [_, rest] -> rest
          _ -> ""
        end

      if String.valid?(text) and text != "" and not String.contains?(text, <<0>>), do: text
    else
      _ -> nil
    end
  end

  def read(path) do
    case File.lstat(path) do
      {:error, :enoent} ->
        nil

      {:ok, %{type: :regular, size: size}} when size <= @limit ->
        case File.open(path, [:read, :binary], &IO.binread(&1, @limit + 1)) do
          {:ok, :eof} ->
            ""

          {:ok, data} when is_binary(data) and byte_size(data) <= @limit ->
            if String.valid?(data) and not String.contains?(data, <<0>>), do: data, else: :error

          _ ->
            :error
        end

      _ ->
        :error
    end
  end

  # 新しい名前の確保には上書きしない操作を使う。既存の別文書に対して rename しない。
  def name(dir, source, name, expected) do
    dest = path(dir, name)

    with true <- valid_name?(name),
         :ok <- DurableFile.ensure_directory(dir),
         false <- File.exists?(dest <> ".draft"),
         :ok <- create_or_link(dir, source, dest, expected),
         :ok <- DurableFile.sync_parent(dest) do
      {:ok, id(name)}
    else
      false -> {:error, :invalid}
      true -> {:error, :eexist}
      error -> error
    end
  end

  defp create_or_link(_, nil, dest, _) do
    case File.open(dest, [:write, :exclusive], &:file.sync/1) do
      {:ok, result} -> result
      error -> error
    end
  end

  defp create_or_link(dir, source, dest, expected) do
    old = path(dir, source)

    cond do
      not is_binary(expected) or read(old) != expected ->
        {:error, :changed}

      old == dest ->
        :ok

      true ->
        with :ok <- File.ln(old, dest), :ok <- DurableFile.sync_parent(dest), do: File.rm(old)
    end
  end

  # 下書きに保存時点の本文の指紋を添え、外部更新後の本文には自動適用しない。
  def checkpoint(path, base, text) do
    DurableFile.atomic_write(path <> ".draft", fingerprint(base) <> text)
  end

  def draft(path, base) do
    with {:ok, %{type: :regular, size: size}} when size <= @limit + 32 <-
           File.lstat(path <> ".draft"),
         {:ok, <<hash::binary-size(32), text::binary>>} <- File.read(path <> ".draft"),
         true <- String.valid?(text) and text != base and not String.contains?(text, <<0>>) do
      if hash == fingerprint(base), do: {:ok, text}, else: {:conflict, text}
    else
      _ -> nil
    end
  end

  defp fingerprint(base), do: :crypto.hash(:sha256, :erlang.term_to_binary(base))

  def discard(path) do
    case File.rm(path <> ".draft") do
      :ok -> DurableFile.sync_parent(path)
      {:error, :enoent} -> :ok
      error -> error
    end
  end
end
