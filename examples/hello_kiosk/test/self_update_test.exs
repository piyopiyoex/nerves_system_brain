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
end
