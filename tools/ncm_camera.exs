#!/usr/bin/env elixir
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0

defmodule NcmCamera do
  @moduledoc "NCM 経由で連番付き JPEG、HTTP 503、復帰後の JPEG を順に返す。"

  def run(args) do
    with [host] <- args,
         {:ok, ip} <- :inet.parse_ipv4strict_address(String.to_charlist(host)) do
      tool =
        System.find_executable("magick") || System.find_executable("convert") ||
          raise "ImageMagick が必要です。"

      # 最初の画像でフォントと JPEG 出力を確認してから接続を待つ。
      first = jpeg(tool, 1)

      {:ok, server} =
        :gen_tcp.listen(8088, [
          :binary,
          ip: ip,
          active: false,
          packet: :http_bin,
          packet_size: 8192,
          reuseaddr: true,
          send_timeout: 3000
        ])

      IO.puts("http://#{host}:8088/snapshot.jpg")
      accept(server, tool, first, 1)
    else
      _ ->
        IO.puts(:stderr, "使い方: elixir tools/ncm_camera.exs <母艦の NCM IPv4 アドレス>")
        System.halt(1)
    end
  end

  defp accept(server, tool, first, n) do
    {:ok, client} = :gen_tcp.accept(server)

    next =
      try do
        with {:ok, {:http_request, :GET, {:abs_path, path}, _}} <- :gen_tcp.recv(client, 0, 3000),
             :ok <- headers(client, 64) do
          case path do
            "/snapshot.jpg" ->
              cond do
                n in 4..8 -> reply(client, "503 Service Unavailable", "")
                n == 1 -> reply(client, "200 OK", first)
                true -> reply(client, "200 OK", jpeg(tool, n))
              end

              n + 1

            _ ->
              reply(client, "404 Not Found", "")
              n
          end
        else
          _ -> n
        end
      after
        :gen_tcp.close(client)
      end

    accept(server, tool, first, next)
  end

  defp headers(_, 0), do: :error

  defp headers(client, remaining) do
    case :gen_tcp.recv(client, 0, 3000) do
      {:ok, :http_eoh} -> :ok
      {:ok, {:http_header, _, _, _, _}} -> headers(client, remaining - 1)
      _ -> :error
    end
  end

  defp reply(client, status, body) do
    :gen_tcp.send(client, [
      "HTTP/1.1 #{status}\r\nConnection: close\r\n",
      if(body == "", do: "", else: "Content-Type: image/jpeg\r\n"),
      "Content-Length: #{byte_size(body)}\r\n\r\n",
      body
    ])
  end

  defp jpeg(tool, n) do
    color = if n < 4, do: "#124563", else: "#086041"
    label = "NCM  " <> String.pad_leading(Integer.to_string(n), 3, "0")

    {data, 0} =
      System.cmd(tool, [
        "-size",
        "1600x960",
        "xc:" <> color,
        "-fill",
        "white",
        "-font",
        "DejaVu-Sans",
        "-pointsize",
        "240",
        "-gravity",
        "center",
        "-annotate",
        "+0+0",
        label,
        "jpeg:-"
      ])

    data
  end
end

NcmCamera.run(System.argv())
