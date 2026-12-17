#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
"""u-boot.bin を SHARP B000FF 形式の edsh6exe.bin に梱包する。"""

from __future__ import annotations

import argparse
import struct
from pathlib import Path


BASE_ADDRESS = 0xA0200000
DEFAULT_SIZE = 0x7A000


def parse_size(value: str) -> int:
    try:
        size = int(value, 0)
    except ValueError as error:
        raise argparse.ArgumentTypeError("size must be an integer (decimal or 0x-prefixed)") from error

    if size <= 0:
        raise argparse.ArgumentTypeError("size must be positive")
    return size


def package(source: Path, destination: Path, size: int = DEFAULT_SIZE) -> None:
    payload = source.read_bytes()
    if len(payload) > size:
        raise ValueError(f"U-Boot image is {len(payload)} bytes, larger than the {size}-byte slot")

    payload = payload.ljust(size, b"\0")
    header = b"B000FF\n" + struct.pack("<II", BASE_ADDRESS, size)
    image_info = struct.pack("<III", BASE_ADDRESS, size, sum(payload) & 0xFFFFFFFF)
    trailer = struct.pack("<III", 0, BASE_ADDRESS, 0)
    destination.write_bytes(header + image_info + payload + trailer)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="input U-Boot u-boot.bin")
    parser.add_argument("output", type=Path, help="output SHARP edsh6exe.bin")
    parser.add_argument("--size", type=parse_size, default=DEFAULT_SIZE)
    args = parser.parse_args()

    try:
        package(args.input, args.output, args.size)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
