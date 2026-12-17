#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
# Package u-boot.bin as the SHARP B000FF edsh6exe.bin format.
set -euo pipefail

readonly BASE_ADDRESS=0xA0200000
readonly DEFAULT_SIZE=$((0x7A000))
readonly UINT32_MAX=4294967295

usage() {
  echo "Usage: $0 <u-boot.bin> <edsh6exe.bin> [--size <bytes>]" >&2
  exit 2
}

[[ $# == 2 || $# == 4 ]] || usage
input=$1
output=$2
size=$DEFAULT_SIZE

if [[ $# == 4 ]]; then
  [[ $3 == --size ]] || usage
  case $4 in
    0[xX][0-9a-fA-F]*) size=$((16#${4:2})) ;;
    [0-9]*) size=$((10#$4)) ;;
    *) usage ;;
  esac
fi

if (( size <= 0 || size > UINT32_MAX )); then
  echo "error: size must fit in an unsigned 32-bit integer" >&2
  exit 2
fi

if [[ ! -f $input || ! -r $input ]]; then
  echo "error: input is not a readable regular file: $input" >&2
  exit 1
fi

source_size=$(wc -c < "$input" | tr -d '[:space:]')
if (( source_size > size )); then
  echo "error: U-Boot image is ${source_size} bytes, larger than the ${size}-byte slot" >&2
  exit 1
fi

if [[ ! -d $(dirname -- "$output") ]]; then
  echo "error: output directory does not exist: $(dirname -- "$output")" >&2
  exit 1
fi

le32() {
  local value=$1
  printf '\\x%02x\\x%02x\\x%02x\\x%02x' \
    "$((value & 255))" \
    "$(((value >> 8) & 255))" \
    "$(((value >> 16) & 255))" \
    "$(((value >> 24) & 255))"
}

checksum=$(od -An -v -tu1 "$input" | awk '{
  for (i = 1; i <= NF; i++) {
    sum = (sum + $i) % 4294967296
  }
} END {
  printf "%.0f", sum
}')

tmp_output=$(mktemp "${output}.tmp.XXXXXXXX")
tmp_payload=$(mktemp "${output}.payload.XXXXXXXX")
trap 'rm -f -- "$tmp_output" "$tmp_payload"' EXIT

cp -- "$input" "$tmp_payload"
truncate -s "$size" "$tmp_payload"

{
  printf 'B000FF\n'
  printf '%b' "$(le32 "$BASE_ADDRESS")$(le32 "$size")"
  printf '%b' "$(le32 "$BASE_ADDRESS")$(le32 "$size")$(le32 "$checksum")"
  cat -- "$tmp_payload"
  printf '%b' "$(le32 0)$(le32 "$BASE_ADDRESS")$(le32 0)"
} > "$tmp_output"

mv -f -- "$tmp_output" "$output"
