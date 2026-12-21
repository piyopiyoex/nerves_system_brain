#!/usr/bin/env python3
"""Nerves .fw 向けの署名付き HTTPS 更新 manifest を作成する。

使用例:
  python3 scripts/publish_firmware_update.py \
    _build/brain_dev/nerves/images/hello_kiosk_brain.fw \
    /tmp/brain-fw/stable --notes "デモの更新" \
    --private-key ~/.config/hello_kiosk_brain/fw_signing_ed25519.pem

生成した manifest.json、manifest.json.sig、f/ ディレクトリを更新 URL に配置する。
firmware と署名を先にアップロードし、manifest.json は最後に置き換える。
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


DEFAULT_KEY = Path.home() / ".config/hello_kiosk_brain/fw_signing_ed25519.pem"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def fwup_metadata(fwup: str, firmware: Path, key: str) -> str:
    result = subprocess.run(
        [fwup, "-m", "--metadata-key", key, "-i", str(firmware)],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(f"fwup metadata read failed for {key}: {result.stderr.strip()}")
    return result.stdout.strip()


def next_sequence(manifest_path: Path, explicit: int | None) -> int:
    if explicit is not None:
        if explicit <= 0:
            raise ValueError("--seq must be a positive integer")
        return explicit

    if not manifest_path.exists():
        return 1

    try:
        previous = json.loads(manifest_path.read_text(encoding="utf-8"))
        return int(previous["seq"]) + 1
    except (OSError, ValueError, KeyError, TypeError, json.JSONDecodeError) as error:
        raise ValueError(f"cannot determine next sequence from {manifest_path}: {error}") from error


def stage_firmware(source: Path, output: Path, digest: str) -> str:
    relative = f"f/{digest}.fw"
    target = output / relative
    target.parent.mkdir(parents=True, exist_ok=True)

    if not target.exists() or sha256(target) != digest:
        temporary = target.with_suffix(".fw.tmp")
        shutil.copyfile(source, temporary)
        os.replace(temporary, target)

    return relative


def publish_manifest(
    firmware: Path,
    output: Path,
    private_key: Path,
    notes: str,
    channel: str,
    models: list[str],
    sequence: int | None,
    fwup: str,
) -> dict[str, object]:
    if not firmware.is_file():
        raise FileNotFoundError(f"firmware not found: {firmware}")
    if not private_key.is_file():
        raise FileNotFoundError(f"Ed25519 private key not found: {private_key}")

    metadata = {
        name: fwup_metadata(fwup, firmware, f"meta-{name}")
        for name in ("uuid", "version", "platform", "architecture", "vcs-identifier")
    }
    if metadata["platform"] != "brain" or metadata["architecture"] != "arm":
        raise ValueError(
            "unsupported firmware target: "
            f"{metadata['platform']}-{metadata['architecture']} (expected brain-arm)"
        )
    if not metadata["uuid"]:
        raise ValueError("firmware has no meta-uuid")

    output.mkdir(parents=True, exist_ok=True)
    manifest_path = output / "manifest.json"
    seq = next_sequence(manifest_path, sequence)
    digest = sha256(firmware)
    relative = stage_firmware(firmware, output, digest)

    manifest = {
        "format": 1,
        "app": "hello_kiosk_brain",
        "channel": channel,
        "seq": seq,
        "built": dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
        "notes": notes,
        "models": models,
        "firmware": {
            "path": relative,
            "size": firmware.stat().st_size,
            "sha256": digest,
            **metadata,
        },
    }

    raw = json.dumps(manifest, ensure_ascii=False, indent=2).encode("utf-8") + b"\n"
    temporary_manifest = output / "manifest.json.new"
    temporary_signature = output / "manifest.json.sig.new"
    temporary_manifest.write_bytes(raw)

    result = subprocess.run(
        [
            "openssl",
            "pkeyutl",
            "-sign",
            "-rawin",
            "-inkey",
            str(private_key),
            "-in",
            str(temporary_manifest),
            "-out",
            str(temporary_signature),
        ],
        check=False,
        capture_output=True,
    )
    if result.returncode != 0:
        raise RuntimeError("Ed25519 manifest signing failed: " + result.stderr.decode(errors="replace"))
    if temporary_signature.stat().st_size != 64:
        raise RuntimeError("manifest signature must contain 64 bytes")

    os.replace(temporary_signature, output / "manifest.json.sig")
    os.replace(temporary_manifest, manifest_path)
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("firmware", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--notes", required=True, help="短い更新内容")
    parser.add_argument("--channel", default="stable")
    parser.add_argument("--private-key", type=Path, default=DEFAULT_KEY)
    parser.add_argument("--models", default="SHARP Brain PW-SH6", help="comma-separated DTB model names")
    parser.add_argument("--seq", type=int, help="override the next sequence number")
    parser.add_argument("--fwup", default=os.environ.get("FWUP") or shutil.which("fwup"), help="fwup executable")
    args = parser.parse_args()

    if not args.fwup:
        parser.error("fwup is required (set FWUP or add it to PATH)")

    try:
        models = [model.strip() for model in args.models.split(",") if model.strip()]
        manifest = publish_manifest(
            args.firmware,
            args.output,
            args.private_key.expanduser(),
            args.notes,
            args.channel,
            models,
            args.seq,
            args.fwup,
        )
    except (FileNotFoundError, RuntimeError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    print(
        f"seq={manifest['seq']} channel={manifest['channel']} "
        f"uuid={manifest['firmware']['uuid']} size={manifest['firmware']['size']} "
        f"-> {args.output}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
