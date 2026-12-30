defmodule HelloKioskBrain.SelfUpdateTest do
  use ExUnit.Case, async: true

  alias HelloKioskBrain.SelfUpdate

  setup do
    {public_key, private_key} = :crypto.generate_key(:eddsa, :ed25519)

    manifest = %{
      "format" => 1,
      "app" => "hello_kiosk_brain",
      "channel" => "test",
      "seq" => 7,
      "built" => "2026-12-22T00:00:00Z",
      "notes" => "検証用 firmware",
      "models" => ["SHARP Brain PW-SH6"],
      "firmware" => %{
        "path" => "f/9f" <> String.duplicate("a", 62) <> ".fw",
        "size" => 42_000_000,
        "sha256" => String.duplicate("a", 64),
        "uuid" => "c418be92-21c1-4d71-86d6-b8bc20cf71ce",
        "version" => "0.1.0",
        "platform" => "brain",
        "architecture" => "arm"
      }
    }

    raw = :json.encode(manifest) |> IO.iodata_to_binary()
    signature = :crypto.sign(:eddsa, :none, raw, [private_key, :ed25519])
    public_key_hex = Base.encode16(public_key, case: :lower)

    %{
      raw: raw,
      signature: signature,
      public_keys: [public_key_hex],
      manifest: manifest,
      private_key: private_key
    }
  end

  test "accepts a signed PW-SH6 firmware manifest", context do
    assert {:ok, manifest} =
             SelfUpdate.verify_manifest(
               context.raw,
               context.signature,
               context.public_keys,
               "SHARP Brain PW-SH6"
             )

    assert manifest["seq"] == 7
  end

  test "rejects a manifest signed by another key", context do
    {other_public, _other_private} = :crypto.generate_key(:eddsa, :ed25519)

    assert {:error, "更新一覧の署名が一致しません"} =
             SelfUpdate.verify_manifest(
               context.raw,
               context.signature,
               [Base.encode16(other_public, case: :lower)],
               "SHARP Brain PW-SH6"
             )
  end

  test "rejects a firmware for another model", context do
    assert {:error, "この機種 (SHARP Brain PW-SH5) 向けの更新ではありません"} =
             SelfUpdate.verify_manifest(
               context.raw,
               context.signature,
               context.public_keys,
               "SHARP Brain PW-SH5"
             )
  end

  test "rejects a manifest without an explicit machine allowlist", context do
    manifest = Map.delete(context.manifest, "models")
    raw = :json.encode(manifest) |> IO.iodata_to_binary()
    signature = sign(raw, context)

    assert {:error, "更新一覧に対象機種がありません"} =
             SelfUpdate.verify_manifest(raw, signature, context.public_keys, "SHARP Brain PW-SH6")
  end

  test "rejects an unsafe firmware path", context do
    manifest = put_in(context.manifest, ["firmware", "path"], "../slot.fw")
    raw = :json.encode(manifest) |> IO.iodata_to_binary()
    signature = sign(raw, context)

    assert {:error, "更新一覧の firmware 情報が不正です"} =
             SelfUpdate.verify_manifest(raw, signature, context.public_keys, "SHARP Brain PW-SH6")
  end

  defp sign(raw, context) do
    :crypto.sign(:eddsa, :none, raw, [context.private_key, :ed25519])
  end

  test "更新ワーカーの異常終了で進捗を解除し、過去の通知を無視する" do
    for phase <- [:checking, :downloading, :verifying, :applying] do
      ref = make_ref()
      {worker, monitor} = spawn_monitor(fn -> exit(:killed) end)
      assert_receive {:DOWN, ^monitor, :process, ^worker, :killed} = down
      st = %{phase: phase, task: {ref, monitor}, progress: %{percent: 10}, msg: nil, sub: self()}

      assert {:noreply, ^st} =
               SelfUpdate.handle_info({:DOWN, make_ref(), :process, worker, :killed}, st)

      assert {:noreply, next} = SelfUpdate.handle_info(down, st)
      assert_receive {:firmware_update, :changed}
      assert next.task == nil and next.progress == nil

      assert {:noreply, ^next} =
               SelfUpdate.handle_info({:progress, ref, phase, %{percent: 80}}, next)

      if phase == :applying do
        assert next.phase == :interrupted

        for action <- [:check, :apply_now, :rollback],
            do: assert({:noreply, ^next} = SelfUpdate.handle_cast(action, next))
      else
        assert next.phase == :error
      end
    end
  end

  @tag :tmp_dir
  test "空き容量の確認前に未完了ファイルだけを除去する", %{tmp_dir: dir} do
    fw = Path.join(dir, "update.fw")
    File.write!(fw, "verified")
    File.write!(fw <> ".part", "partial")
    assert :ok = SelfUpdate.discard_partial(fw <> ".part")
    refute File.exists?(fw <> ".part")
    assert :ok = SelfUpdate.discard_partial(fw <> ".part")
    assert File.read!(fw) == "verified"
    assert {:error, _} = SelfUpdate.discard_partial(dir)
  end
end
