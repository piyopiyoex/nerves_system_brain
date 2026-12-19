#!/usr/bin/env bash
# 一時ファイルだけで公開処理の正常系と異常系を検証する。
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
script=$(dirname "$0")/publish_image.py
printf image > "$work/source"
printf manifest > "$work/source.json"
python3 "$script" "$work/source" "$work/output"
[[ $(cat "$work/output") == image && $(cat "$work/output.json") == manifest ]]
rm "$work/output" "$work/output.json"
printf keep > "$work/output"
if python3 "$script" "$work/source" "$work/output" 2> "$work/error"; then exit 1; fi
[[ $(cat "$work/output") == keep && ! -e "$work/output.json" ]]
rm "$work/output"
printf keep > "$work/output.json"
if python3 "$script" "$work/source" "$work/output" 2> "$work/error"; then exit 1; fi
[[ ! -e "$work/output" && $(cat "$work/output.json") == keep ]]
rm "$work/output.json" "$work/source.json"
if python3 "$script" "$work/source" "$work/output" 2> "$work/error"; then exit 1; fi
[[ ! -e "$work/output" && ! -e "$work/output.json" ]]
echo 'Image publication checks passed'
