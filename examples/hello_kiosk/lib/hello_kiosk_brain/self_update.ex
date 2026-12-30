defmodule HelloKioskBrain.SelfUpdate do
  @moduledoc """
  HTTPS 経由で署名済み Nerves firmware を確認・取得し、PW-SH6 の inactive slot に適用する。

  配信一覧は Ed25519 署名を検証し、firmware はサイズ・SHA-256・fwup metadata を確認してから扱う。
  fwup の既存 `upgrade` task が実行中 slot と partition layout を再確認するため、実行中 rootfs は書き換えない。
  起動後の確定は Nerves.Runtime.StartupGuard に任せる。
  """
  use GenServer
  require Logger

  alias HelloKioskBrain.{Battery, DurableFile}

  @state_path "/root/fw_update_state.json"
  @firmware_path "/root/fw_update.fw"
  @url_file "/root/fw_url"
  @ca_override "/root/fw_ca.pem"
  @log "/root/fw_update.log"
  @devpath "/dev/mmcblk1"
  @max_firmware_bytes 134_217_728
  @confirm_ms 60_000
  @net_wait_s 45
  @default_url "https://jmenu.net/fw/nerves/stable/"
  # Ed25519 公開鍵。更新用秘密鍵はホストにだけ置き、firmware には含めない。
  @pubkeys ["415065d921f603df84ba76d11a6b1ff845c2deb48e88aa7fe3b8821c5393595c"]

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def subscribe(pid), do: GenServer.cast(__MODULE__, {:subscribe, pid})

  def status do
    GenServer.call(__MODULE__, :status, 2_000)
  catch
    _, _ ->
      %{
        phase: :error,
        msg: "ファームウェア更新を確認できません",
        manifest: nil,
        progress: nil,
        rollback_available: false,
        current: nil,
        url: nil
      }
  end

  def check, do: GenServer.cast(__MODULE__, :check)
  def download, do: GenServer.cast(__MODULE__, :download)
  def apply_now, do: GenServer.cast(__MODULE__, :apply_now)
  def rollback, do: GenServer.cast(__MODULE__, :rollback)

  @doc false
  def verify_manifest(raw, signature, public_keys, model)
      when is_binary(raw) and is_binary(signature) and is_list(public_keys) do
    with :ok <- verify_signature(raw, signature, public_keys),
         {:ok, manifest} <- decode_manifest(raw),
         :ok <- validate_manifest(manifest),
         :ok <- model_matches(manifest, model) do
      {:ok, manifest}
    end
  rescue
    _ -> {:error, "更新一覧を読めません"}
  end

  @impl true
  def init(_opts) do
    persistence = read_state()
    {persistence, boot_result} = reconcile_pending(persistence)

    # TLS / HTTP ライブラリを操作中に読み込まないよう、起動後に別プロセスで準備する。
    Process.send_after(self(), :preload, 40_000)

    if persistence.pending do
      Process.send_after(self(), :confirm_update, @confirm_ms)
    end

    {:ok,
     %{
       sub: nil,
       phase: :idle,
       msg: nil,
       manifest: nil,
       progress: nil,
       checked_at: nil,
       task: nil,
       persistence: persistence,
       result: boot_result
     }}
  end

  @impl true
  def handle_cast({:subscribe, pid}, st), do: {:noreply, %{st | sub: pid}}

  # 書き込み結果が不明なときは、再起動後に保存済みの pending を照合する。
  def handle_cast(_, %{phase: phase} = st) when phase in [:interrupted, :rebooting],
    do: {:noreply, st}

  def handle_cast(:check, %{task: nil} = st) do
    {:noreply, run(st, :checking, fn parent, ref -> do_check(st, parent, ref) end)}
  end

  def handle_cast(:download, %{task: nil, phase: :available, manifest: manifest} = st)
      when is_map(manifest) do
    {:noreply, run(st, :downloading, fn parent, ref -> do_download(manifest, parent, ref) end)}
  end

  def handle_cast(:apply_now, %{task: nil, phase: :ready, manifest: manifest} = st)
      when is_map(manifest) do
    {:noreply, run(st, :applying, fn parent, ref -> do_apply(st, manifest, parent, ref) end)}
  end

  def handle_cast(:rollback, %{task: nil, persistence: %{pending: nil}} = st) do
    if previous_valid?() do
      log("manual rollback requested")

      spawn(fn ->
        Process.sleep(500)
        Nerves.Runtime.revert()
      end)

      st = %{st | phase: :rebooting, msg: "前の firmware に戻して再起動します"}
      notify(st)
      {:noreply, st}
    else
      {:noreply, %{st | phase: :error, msg: "戻せる firmware slot がありません"}}
    end
  end

  def handle_cast(_, st), do: {:noreply, st}

  @impl true
  def handle_call(:status, _from, st) do
    # 描画のたびに fwup を起動しない。更新・切り戻しの操作時には実際の slot を再確認する。
    current = display_firmware()

    status =
      Map.take(st, [:phase, :msg, :manifest, :progress, :checked_at, :result])
      |> Map.put(:current, current)
      |> Map.put(:pending, not is_nil(st.persistence.pending))
      |> Map.put(
        :rollback_available,
        st.phase not in [:interrupted, :rebooting] and is_nil(st.persistence.pending) and
          is_nil(st.task) and previous_valid?(current.slot)
      )
      |> Map.put(:url, base_url())

    {:reply, status, st}
  end

  @impl true
  def handle_info({:progress, ref, phase, progress}, %{task: {ref, _}} = st) do
    st = %{st | phase: phase, progress: progress}
    notify(st)
    {:noreply, st}
  end

  def handle_info({:task_done, ref, result}, %{task: {ref, monitor}} = st) do
    Process.demonitor(monitor, [:flush])
    st = %{st | task: nil, progress: nil}

    st =
      case result do
        {:latest, manifest} ->
          %{
            st
            | phase: :latest,
              manifest: brief(manifest),
              msg: "最新の firmware です",
              checked_at: now()
          }

        {:available, manifest} ->
          %{st | phase: :available, manifest: manifest, msg: nil, checked_at: now()}

        {:ready, manifest} ->
          %{st | phase: :ready, manifest: manifest, msg: "署名と firmware を確認しました"}

        {:applied, manifest, persistence} ->
          schedule_reboot()

          %{
            st
            | phase: :rebooting,
              manifest: brief(manifest),
              persistence: persistence,
              msg: "更新を適用しました。再起動します"
          }

        {:error, message} ->
          log("error: #{message}")
          %{st | phase: :error, msg: message}
      end

    notify(st)
    {:noreply, st}
  end

  def handle_info({:DOWN, monitor, :process, _, _}, %{task: {_, monitor}} = st) do
    {phase, msg} =
      if st.phase == :applying do
        {:interrupted, "書き込み結果が不明です。再起動後に確認してください"}
      else
        {:error, "更新処理が中断しました。再度確認してください"}
      end

    next = %{st | task: nil, progress: nil, phase: phase, msg: msg}
    notify(next)
    {:noreply, next}
  end

  def handle_info(:confirm_update, %{persistence: %{pending: pending} = persistence} = st)
      when is_map(pending) do
    current = safe_current_firmware()

    cond do
      current.uuid == pending["uuid"] and current.validated ->
        persistence = %{
          persistence
          | confirmed_seq: max(persistence.confirmed_seq, pending["seq"]),
            pending: nil
        }

        cleanup_staged_firmware()

        persist_and_notify(%{
          st
          | persistence: persistence,
            result: {:updated, pending["seq"]},
            msg: "firmware #{pending["seq"]} を確認しました"
        })

      current.uuid == pending["uuid"] ->
        Process.send_after(self(), :confirm_update, 10_000)
        {:noreply, st}

      true ->
        {:noreply, st}
    end
  end

  def handle_info(:confirm_update, st), do: {:noreply, st}

  def handle_info(:preload, st) do
    spawn(fn ->
      Process.flag(:priority, :low)
      HelloKioskBrain.InputLag.wait_idle()

      case ensure_http() do
        :ok -> Logger.info("SelfUpdate: HTTP libraries ready")
        other -> Logger.warning("SelfUpdate: HTTP library preload failed: #{inspect(other)}")
      end
    end)

    {:noreply, st}
  end

  def handle_info(_, st), do: {:noreply, st}

  defp run(st, phase, fun) do
    ref = make_ref()
    parent = self()

    {_, monitor} =
      spawn_monitor(fn ->
        Process.flag(:priority, :low)

        result =
          try do
            fun.(parent, ref)
          rescue
            error -> {:error, "内部エラー: " <> Exception.message(error)}
          catch
            kind, value -> {:error, "内部エラー: #{inspect(kind)} #{inspect(value)}"}
          end

        send(parent, {:task_done, ref, result})
      end)

    st = %{st | task: {ref, monitor}, phase: phase, msg: nil, progress: nil}
    notify(st)
    st
  end

  defp do_check(st, parent, ref) do
    with url when is_binary(url) <- base_url() || {:error, "更新配信先を設定してください (/root/fw_url)"},
         :ok <- wait_network(parent, ref),
         :ok <- clock_ok(),
         :ok <- ensure_http(),
         {:ok, raw} <- get(url <> "manifest.json"),
         {:ok, signature} <- get(url <> "manifest.json.sig"),
         {:ok, manifest} <- verify_manifest(raw, signature, public_keys(), device_model()) do
      current = safe_current_firmware()

      cond do
        manifest["firmware"]["uuid"] == current.uuid ->
          persistence = %{
            st.persistence
            | confirmed_seq: max(st.persistence.confirmed_seq, manifest["seq"])
          }

          _ = write_state(persistence)
          {:latest, manifest}

        manifest["seq"] in st.persistence.failed_seq ->
          {:error, "版 #{manifest["seq"]} はこの機体で起動に失敗した版です"}

        manifest["seq"] <= st.persistence.confirmed_seq ->
          {:error, "更新一覧が現在より古い版 #{manifest["seq"]} を示しています"}

        true ->
          log("available seq=#{manifest["seq"]} version=#{manifest["firmware"]["version"]}")
          {:available, manifest}
      end
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _ -> {:error, "更新を確認できませんでした"}
    end
  end

  defp do_download(manifest, parent, ref) do
    fw = manifest["firmware"]
    url = base_url() <> fw["path"]
    temporary = @firmware_path <> ".part"

    # 前回の通信断で残った一時ファイルを空き容量の判定より先に除去する。
    with :ok <- power_ok(),
         :ok <- discard_partial(temporary),
         :ok <- space_ok(fw["size"]),
         :ok <- ensure_http(),
         :ok <- get_file(url, temporary, fw["size"], parent, ref),
         :ok <- verify_firmware(temporary, fw, parent, ref),
         :ok <- File.rename(temporary, @firmware_path) do
      log("downloaded seq=#{manifest["seq"]} uuid=#{fw["uuid"]} bytes=#{fw["size"]}")
      {:ready, manifest}
    else
      {:error, message} when is_binary(message) ->
        File.rm(temporary)
        {:error, message}

      {:error, reason} ->
        File.rm(temporary)
        {:error, "firmware を保存できません: #{inspect(reason)}"}
    end
  end

  @doc false
  def discard_partial(path) do
    case File.rm(path) do
      {:error, :enoent} -> :ok
      other -> other
    end
  end

  defp verify_firmware(path, expected, parent, ref) do
    send(parent, {:progress, ref, :verifying, %{percent: 0}})
    size = File.stat!(path).size

    cond do
      size != expected["size"] ->
        {:error, "firmware の大きさが一致しません"}

      size > @max_firmware_bytes ->
        {:error, "firmware が上限 #{div(@max_firmware_bytes, 1_000_000)} MB を超えています"}

      sha256_file(path) != expected["sha256"] ->
        {:error, "firmware の SHA-256 が一致しません"}

      metadata(path, "meta-platform") != expected["platform"] ->
        {:error, "firmware の対象 platform が一致しません"}

      metadata(path, "meta-architecture") != expected["architecture"] ->
        {:error, "firmware の対象 architecture が一致しません"}

      metadata(path, "meta-uuid") != expected["uuid"] ->
        {:error, "firmware の UUID が一覧と一致しません"}

      metadata(path, "meta-version") != expected["version"] ->
        {:error, "firmware の版が一覧と一致しません"}

      true ->
        send(parent, {:progress, ref, :verifying, %{percent: 100}})
        :ok
    end
  end

  defp do_apply(st, manifest, parent, ref) do
    fw = manifest["firmware"]
    pending = %{"seq" => manifest["seq"], "uuid" => fw["uuid"]}
    persistence = %{st.persistence | pending: pending}

    with :ok <- power_ok(),
         :ok <- write_state(persistence),
         :ok <- run_fwup(@firmware_path, parent, ref) do
      log("applied seq=#{manifest["seq"]} uuid=#{fw["uuid"]}")
      {:applied, manifest, persistence}
    else
      {:error, message} ->
        _ = write_state(%{persistence | pending: nil})
        {:error, message}
    end
  end

  defp run_fwup(path, parent, ref) do
    fwup = System.find_executable("fwup") || "/usr/bin/fwup"
    devpath = Nerves.Runtime.KV.get("nerves_fw_devpath") || @devpath

    port =
      Port.open({:spawn_executable, String.to_charlist(fwup)}, [
        {:args,
         ["--apply", "--no-unmount", "--no-eject", "-d", devpath, "--task", "upgrade", "-i", path]},
        :binary,
        :exit_status,
        :stderr_to_stdout,
        :use_stdio,
        {:line, 4_096}
      ])

    receive_fwup(port, parent, ref)
  rescue
    error -> {:error, "fwup を起動できません: #{Exception.message(error)}"}
  end

  defp receive_fwup(port, parent, ref) do
    receive do
      {^port, {:data, {_end, line}}} ->
        case Regex.run(~r/(?:Progress|進捗)[: ]+([0-9]{1,3})%/i, line) do
          [_, percent] ->
            send(
              parent,
              {:progress, ref, :applying, %{percent: String.to_integer(percent), message: line}}
            )

          _ ->
            :ok
        end

        receive_fwup(port, parent, ref)

      {^port, {:exit_status, 0}} ->
        :ok

      {^port, {:exit_status, status}} ->
        {:error, "fwup が status #{status} で失敗しました"}

      {^port, :closed} ->
        {:error, "fwup が途中で終了しました"}
    after
      900_000 ->
        Port.close(port)
        {:error, "fwup が時間内に完了しませんでした"}
    end
  end

  defp verify_signature(raw, signature, public_keys) when byte_size(signature) == 64 do
    valid =
      Enum.any?(public_keys, fn key ->
        case decode_public_key(key) do
          {:ok, public_key} ->
            :crypto.verify(:eddsa, :none, raw, signature, [public_key, :ed25519])

          :error ->
            false
        end
      end)

    if valid, do: :ok, else: {:error, "更新一覧の署名が一致しません"}
  end

  defp verify_signature(_, _, _), do: {:error, "更新一覧の署名形式が違います"}

  defp decode_manifest(raw) do
    case :json.decode(raw) do
      manifest when is_map(manifest) -> {:ok, manifest}
      _ -> {:error, "更新一覧の形式が違います"}
    end
  rescue
    _ -> {:error, "更新一覧を読めません"}
  end

  defp validate_manifest(%{
         "format" => 1,
         "app" => "hello_kiosk_brain",
         "seq" => seq,
         "firmware" => firmware
       })
       when is_integer(seq) and seq > 0 and is_map(firmware) do
    with true <- firmware["platform"] == "brain",
         true <- firmware["architecture"] == "arm",
         true <- is_binary(firmware["version"]) and byte_size(firmware["version"]) <= 64,
         true <- is_binary(firmware["uuid"]) and byte_size(firmware["uuid"]) <= 64,
         true <-
           is_integer(firmware["size"]) and firmware["size"] > 0 and
             firmware["size"] <= @max_firmware_bytes,
         true <-
           is_binary(firmware["sha256"]) and Regex.match?(~r/^[0-9a-f]{64}$/, firmware["sha256"]),
         true <- valid_relative_path?(firmware["path"]) do
      :ok
    else
      _ -> {:error, "更新一覧の firmware 情報が不正です"}
    end
  end

  defp validate_manifest(_), do: {:error, "更新一覧の形式または対象 firmware が違います"}

  defp model_matches(manifest, model) do
    case manifest["models"] do
      models when is_list(models) and models != [] and is_binary(model) and model != "" ->
        if model in models, do: :ok, else: {:error, "この機種 (#{model}) 向けの更新ではありません"}

      _ ->
        {:error, "更新一覧に対象機種がありません"}
    end
  end

  defp valid_relative_path?(path) when is_binary(path) do
    path != "" and not String.starts_with?(path, "/") and
      Enum.all?(String.split(path, "/"), &(&1 not in ["", ".", ".."])) and
      String.match?(path, ~r/^[A-Za-z0-9._\/-]+$/)
  end

  defp valid_relative_path?(_), do: false

  defp public_keys do
    Application.get_env(:hello_kiosk_brain, :firmware_update_public_keys, @pubkeys)
  end

  defp base_url do
    configured =
      case File.read(@url_file) do
        {:ok, value} -> String.trim(value)
        _ -> Application.get_env(:hello_kiosk_brain, :firmware_update_url, @default_url)
      end

    case configured do
      value when is_binary(value) and value != "" ->
        uri = URI.parse(value)

        if uri.scheme == "https" and is_binary(uri.host) do
          if(String.ends_with?(value, "/"), do: value, else: value <> "/")
        else
          nil
        end

      _ ->
        nil
    end
  end

  defp ensure_http do
    for app <- ["ssl", "inets"], dir <- Path.wildcard("/usr/lib/erlang/lib/#{app}-*/ebin") do
      :code.add_pathz(String.to_charlist(dir))
    end

    with {:ok, _} <- Application.ensure_all_started(:ssl),
         {:ok, _} <- Application.ensure_all_started(:inets) do
      :ok
    else
      other -> {:error, "HTTPS の準備に失敗しました: #{inspect(other)}"}
    end
  end

  defp http_opts(timeout) do
    ca =
      if File.regular?(@ca_override), do: @ca_override, else: "/etc/ssl/certs/ca-certificates.crt"

    [
      timeout: timeout,
      connect_timeout: 30_000,
      autoredirect: false,
      ssl: [
        verify: :verify_peer,
        cacertfile: String.to_charlist(ca),
        depth: 4,
        customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
      ]
    ]
  end

  defp get(url) do
    case :httpc.request(:get, {String.to_charlist(url), []}, http_opts(60_000),
           body_format: :binary
         ) do
      {:ok, {{_, 200, _}, _, body}} -> {:ok, body}
      {:ok, {{_, code, _}, _, _}} -> {:error, "サーバー応答 #{code}"}
      {:error, reason} -> {:error, http_error(reason)}
    end
  end

  defp get_file(url, path, expected_size, parent, ref) do
    case File.open(path, [:write, :binary]) do
      {:ok, file} ->
        try do
          case :httpc.request(
                 :get,
                 {String.to_charlist(url), []},
                 http_opts(900_000),
                 sync: false,
                 stream: {:self, :once}
               ) do
            {:ok, request_id} ->
              notify_download_progress(parent, ref, 0, expected_size)
              receive_file(request_id, file, expected_size, 0, nil, -1, parent, ref)

            {:error, reason} ->
              {:error, http_error(reason)}
          end
        after
          File.close(file)
        end

      {:error, reason} ->
        {:error, "firmware を保存できません: #{inspect(reason)}"}
    end
  end

  defp receive_file(
         request_id,
         file,
         expected_size,
         received,
         stream_pid,
         last_percent,
         parent,
         ref
       ) do
    receive do
      {:http, {^request_id, :stream_start, headers, pid}} ->
        case response_size_ok(headers, expected_size) do
          :ok ->
            case :httpc.stream_next(pid) do
              :ok ->
                receive_file(
                  request_id,
                  file,
                  expected_size,
                  received,
                  pid,
                  last_percent,
                  parent,
                  ref
                )

              other ->
                cancel_request(request_id)
                {:error, "firmware の受信を続けられません: #{inspect(other)}"}
            end

          {:error, message} ->
            cancel_request(request_id)
            {:error, message}
        end

      {:http, {^request_id, :stream, chunk}} when is_binary(chunk) ->
        total = received + byte_size(chunk)

        cond do
          total > expected_size ->
            cancel_request(request_id)
            {:error, "配信された firmware が一覧のサイズを超えています"}

          true ->
            case :file.write(file, chunk) do
              :ok ->
                percent = div(total * 100, expected_size)

                if percent != last_percent do
                  notify_download_progress(parent, ref, total, expected_size)
                end

                case :httpc.stream_next(stream_pid) do
                  :ok ->
                    receive_file(
                      request_id,
                      file,
                      expected_size,
                      total,
                      stream_pid,
                      percent,
                      parent,
                      ref
                    )

                  other ->
                    cancel_request(request_id)
                    {:error, "firmware の受信を続けられません: #{inspect(other)}"}
                end

              {:error, reason} ->
                cancel_request(request_id)
                {:error, "firmware を保存できません: #{inspect(reason)}"}
            end
        end

      {:http, {^request_id, :stream_end, _headers}} ->
        if received == expected_size,
          do: :ok,
          else: {:error, "ダウンロードした firmware の大きさが一覧と一致しません"}

      {:http, {^request_id, {{_, code, _}, _headers, _body}}} ->
        {:error, "サーバー応答 #{code}"}

      {:http, {^request_id, {:error, reason}}} ->
        {:error, http_error(reason)}

      {:http, {^request_id, other}} ->
        {:error, "HTTPS 応答を処理できません: #{inspect(other)}"}
    after
      900_000 ->
        cancel_request(request_id)
        {:error, "firmware のダウンロードが時間内に完了しませんでした"}
    end
  end

  defp response_size_ok(headers, expected_size) do
    case Enum.find(headers, fn {name, _value} ->
           String.downcase(to_string(name)) == "content-length"
         end) do
      nil ->
        :ok

      {_name, value} ->
        case Integer.parse(to_string(value)) do
          {size, ""} when size <= expected_size -> :ok
          {size, ""} when size > expected_size -> {:error, "配信された firmware が一覧のサイズを超えています"}
          _ -> {:error, "firmware の Content-Length が不正です"}
        end
    end
  end

  defp notify_download_progress(parent, ref, received, expected_size) do
    send(parent, {:progress, ref, :downloading, %{percent: div(received * 100, expected_size)}})
  end

  defp cancel_request(request_id), do: :httpc.cancel_request(request_id)

  defp wait_network(parent, ref, left \\ @net_wait_s) do
    cond do
      net_status() != :down ->
        :ok

      left <= 0 ->
        {:error, "ネットワークにつながっていません。Wi-Fi または Ethernet を確認してください"}

      true ->
        send(parent, {:progress, ref, :checking, %{waiting: left}})
        Process.sleep(3_000)
        wait_network(parent, ref, left - 3)
    end
  end

  def net_status do
    case :inet.getifaddrs() do
      {:ok, interfaces} ->
        addresses =
          for {name, opts} <- interfaces,
              flags = Keyword.get(opts, :flags, []),
              :up in flags and :running in flags and :loopback not in flags,
              {a, b, c, d} <- Keyword.get_values(opts, :addr),
              do: "#{name} #{a}.#{b}.#{c}.#{d}"

        if addresses == [], do: :down, else: {:up, Enum.join(addresses, " / ")}

      _ ->
        :down
    end
  end

  defp clock_ok do
    {{year, _, _}, _} = :calendar.universal_time()
    if year >= 2025, do: :ok, else: {:error, "時計が未同期です。設定画面で時刻を合わせてください"}
  end

  defp power_ok do
    case Battery.status() do
      %{on_5v: true} -> :ok
      %{percent: percent} when is_integer(percent) and percent >= 30 -> :ok
      _ -> {:error, "電池残量が不十分です。5V を接続してください"}
    end
  catch
    _, _ -> {:error, "電源状態を確認できません。5V を接続してから再試行してください"}
  end

  defp space_ok(size) do
    case System.cmd("df", ["-k", "/root"], stderr_to_stdout: true) do
      {output, 0} ->
        available =
          output
          |> String.split("\n", trim: true)
          |> List.last()
          |> String.split()
          |> Enum.at(3)
          |> to_int()

        if available * 1024 >= size + 16 * 1024 * 1024, do: :ok, else: {:error, "保存領域の空き容量が足りません"}

      _ ->
        {:error, "保存領域の空き容量を確認できません"}
    end
  end

  defp metadata(path, key) do
    case System.cmd("fwup", ["-m", "--metadata-key", key, "-i", path], stderr_to_stdout: true) do
      {value, 0} -> String.trim(value)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp sha256_file(path) do
    path
    |> File.stream!(65_536)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  rescue
    _ -> nil
  end

  defp current_firmware do
    firmware_info(Nerves.Runtime.firmware_slots().active)
  end

  defp display_firmware do
    firmware_info(Nerves.Runtime.KV.get("nerves_fw_active"))
  end

  defp firmware_info(active) when active not in ["a", "b"],
    do: %{slot: "?", version: "不明", uuid: "", validated: false}

  defp firmware_info(active) do
    prefix = "#{active}.nerves_fw_"

    %{
      slot: active,
      version: Nerves.Runtime.KV.get(prefix <> "version") || "不明",
      uuid: Nerves.Runtime.KV.get(prefix <> "uuid") || "",
      validated: Nerves.Runtime.KV.get(prefix <> "validated") == "1"
    }
  end

  defp safe_current_firmware do
    current_firmware()
  rescue
    _ -> %{slot: "?", version: "不明", uuid: "", validated: false}
  end

  defp previous_valid? do
    previous_valid?(Nerves.Runtime.firmware_slots().active)
  rescue
    _ -> false
  end

  defp previous_valid?(active) when active not in ["a", "b"], do: false

  defp previous_valid?(active) do
    inactive = if active == "a", do: "b", else: "a"

    Nerves.Runtime.KV.get("#{inactive}.nerves_fw_validated") == "1" and
      is_binary(Nerves.Runtime.KV.get("#{inactive}.nerves_fw_uuid"))
  rescue
    _ -> false
  end

  defp reconcile_pending(%{pending: nil} = persistence), do: {persistence, nil}

  defp reconcile_pending(%{pending: pending} = persistence) do
    current = safe_current_firmware()

    cond do
      current.uuid == pending["uuid"] ->
        {persistence, nil}

      failed_candidate_present?(pending["uuid"], current.slot) ->
        failed = Enum.take([pending["seq"] | persistence.failed_seq], 20)
        next = %{persistence | failed_seq: Enum.uniq(failed), pending: nil}
        cleanup_staged_firmware()
        _ = write_state(next)
        log("candidate seq=#{pending["seq"]} failed to boot; fallback slot=#{current.slot}")
        {next, {:rolled_back, pending["seq"]}}

      true ->
        next = %{persistence | pending: nil}
        cleanup_staged_firmware()
        _ = write_state(next)
        {next, nil}
    end
  end

  defp failed_candidate_present?(uuid, active) do
    inactive = if active == "a", do: "b", else: "a"

    Nerves.Runtime.KV.get("#{inactive}.nerves_fw_uuid") == uuid and
      Nerves.Runtime.KV.get("#{inactive}.nerves_fw_validated") != "1"
  rescue
    _ -> false
  end

  defp read_state do
    case File.read(@state_path) do
      {:ok, raw} ->
        case :json.decode(raw) do
          %{"confirmed_seq" => seq, "failed_seq" => failed}
          when is_integer(seq) and is_list(failed) ->
            %{
              confirmed_seq: max(seq, 0),
              failed_seq: Enum.filter(failed, &is_integer/1),
              pending: :json.decode(raw) |> Map.get("pending") |> valid_pending()
            }

          _ ->
            %{confirmed_seq: 0, failed_seq: [], pending: nil}
        end

      _ ->
        %{confirmed_seq: 0, failed_seq: [], pending: nil}
    end
  rescue
    _ -> %{confirmed_seq: 0, failed_seq: [], pending: nil}
  end

  defp valid_pending(%{"seq" => seq, "uuid" => uuid} = pending)
       when is_integer(seq) and seq > 0 and is_binary(uuid),
       do: pending

  defp valid_pending(_), do: nil

  defp write_state(persistence) do
    json = %{
      "confirmed_seq" => persistence.confirmed_seq,
      "failed_seq" => persistence.failed_seq,
      "pending" => if(is_nil(persistence.pending), do: :null, else: persistence.pending)
    }

    DurableFile.atomic_write(@state_path, :json.encode(json) |> IO.iodata_to_binary())
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp cleanup_staged_firmware do
    _ = File.rm(@firmware_path)
    _ = File.rm(@firmware_path <> ".part")
    _ = DurableFile.sync_parent(@firmware_path)
    :ok
  end

  defp persist_and_notify(st) do
    case write_state(st.persistence) do
      :ok ->
        log("confirmed seq=#{st.persistence.confirmed_seq}")
        notify(st)
        {:noreply, st}

      {:error, reason} ->
        st = %{st | phase: :error, msg: "更新状態を保存できません: #{inspect(reason)}"}
        notify(st)
        {:noreply, st}
    end
  end

  defp device_model do
    case File.read("/proc/device-tree/model") do
      {:ok, value} -> String.trim(value, <<0>>)
      _ -> ""
    end
  end

  defp brief(manifest) do
    Map.take(manifest, ["seq", "channel", "built", "notes", "models", "firmware"])
  end

  defp decode_public_key(value) when is_binary(value) do
    case Base.decode16(value, case: :mixed) do
      {:ok, <<_::256>> = key} -> {:ok, key}
      _ -> :error
    end
  end

  defp decode_public_key(_), do: :error

  defp http_error(reason) do
    text = inspect(reason)
    log("HTTP error: " <> String.slice(text, 0, 300))

    cond do
      text =~ "enetunreach" or text =~ "ehostunreach" -> "ネットワークにつながっていません"
      text =~ "nxdomain" -> "配信先の名前を引けません"
      text =~ "econnrefused" -> "配信先が応答しません"
      text =~ "timeout" or text =~ "etimedout" -> "配信先の応答が時間切れです"
      text =~ "tls_alert" or text =~ "certificate" -> "TLS 証明書を確認できません。時計も確認してください"
      true -> "HTTPS 通信に失敗しました"
    end
  end

  defp to_int(value) do
    case Integer.parse(to_string(value)) do
      {number, _} -> number
      _ -> 0
    end
  end

  defp now, do: System.os_time(:second)

  defp schedule_reboot do
    spawn(fn ->
      Process.sleep(500)
      Nerves.Runtime.reboot()
    end)
  end

  defp notify(%{sub: pid}) when is_pid(pid), do: send(pid, {:firmware_update, :changed})
  defp notify(_), do: :ok

  defp log(message) do
    line =
      "#{DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()} #{message}\n"

    _ = DurableFile.append_sync(@log, line)
    Logger.info("SelfUpdate: " <> message)
    :ok
  rescue
    _ -> :ok
  end
end
