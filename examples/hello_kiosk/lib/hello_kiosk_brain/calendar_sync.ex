defmodule HelloKioskBrain.CalendarSync do
  @moduledoc "端末で設定した HTTPS の予定表だけを取り込む。"
  alias HelloKioskBrain.{LocalAgenda, DurableFile}
  @dir "/data/hello_kiosk"
  @limit 131_072

  def load(dir \\ @dir) do
    case config(dir) do
      :local ->
        {LocalAgenda.load(Path.join(dir, "calendar.ics")), "日本時間"}

      {:ok, _, id} ->
        case File.open(cache(dir), [:read, :binary], &IO.binread(&1, @limit + 41)) do
          {:ok, <<^id::binary-size(32), timestamp::64, data::binary>>}
          when byte_size(data) <= @limit ->
            case DateTime.from_unix(timestamp) do
              {:ok, dt} ->
                {LocalAgenda.parse(data), "最終同期 " <> Calendar.strftime(dt, "%Y-%m-%d %H:%M UTC")}

              _ ->
                {{[], 1}, "同期記録エラー"}
            end

          _ ->
            {{[], 0}, "未同期"}
        end

      _ ->
        {{[], 1}, "同期設定エラー"}
    end
  end

  def sync(dir \\ @dir, fetch \\ &download/1) do
    with {:ok, url, id} <- config(dir),
         {:ok, data} when is_binary(data) and byte_size(data) <= @limit <- fetch.(url),
         {events, errors} when events != [] or errors == 0 <- LocalAgenda.parse(data),
         {:ok, _, ^id} <- config(dir),
         :ok <-
           DurableFile.atomic_write(
             cache(dir),
             <<id::binary, System.os_time(:second)::64, data::binary>>
           ) do
      :ok
    else
      :local -> :local
      _ -> :failed
    end
  catch
    _, _ -> :failed
  end

  defp cache(dir), do: Path.join(dir, "calendar.cache")

  defp config(dir) do
    case File.open(Path.join(dir, "calendar.url"), [:read, :binary], &IO.binread(&1, 4097)) do
      {:error, :enoent} ->
        :local

      {:ok, b} when is_binary(b) and byte_size(b) <= 4096 ->
        url = String.trim(b)

        with true <- String.valid?(url) and not Regex.match?(~r/[[:space:][:cntrl:]]/, url),
             {:ok, %URI{scheme: "https", host: h, userinfo: nil, fragment: nil}}
             when h not in [nil, ""] <- URI.new(url) do
          {:ok, url, :crypto.hash(:sha256, url)}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp download(url) do
    ssl = [
      verify: :verify_peer,
      cacertfile: ~c"/etc/ssl/certs/ca-certificates.crt",
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    opts = [ssl: ssl, timeout: 10000, connect_timeout: 5000, autoredirect: false]

    with {:ok, id} <-
           :httpc.request(:get, {String.to_charlist(url), []}, opts,
             sync: false,
             stream: {:self, :once}
           ) do
      try do
        receive do
          {:http, {^id, :stream_start, _, pid}} ->
            collect(id, pid, <<>>, System.monotonic_time(:millisecond) + 10000)

          {:http, {^id, _}} ->
            :error
        after
          10000 -> :error
        end
      after
        :httpc.cancel_request(id)
      end
    end
  end

  defp collect(id, pid, data, deadline) do
    :ok = :httpc.stream_next(pid)

    receive do
      {:http, {^id, :stream, chunk}} when byte_size(data) + byte_size(chunk) <= @limit ->
        collect(id, pid, data <> chunk, deadline)

      {:http, {^id, :stream_end, _}} ->
        {:ok, data}

      {:http, {^id, _, _}} ->
        :error

      {:http, {^id, _}} ->
        :error
    after
      max(0, deadline - System.monotonic_time(:millisecond)) -> :error
    end
  end
end
