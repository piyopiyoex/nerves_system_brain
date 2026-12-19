#!/usr/bin/env bash
# 破壊操作を伴わない引数検証。
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
script=$(dirname "$0")/check_provisioning.sh
printf 'dummy' > "$work/input.fw"
for capacity in 0 123 99999999999999 invalid; do
    status=0
    "$script" "$work/input.fw" "$work/output.img" "$capacity" || status=$?
    [[ $status == 2 && ! -e "$work/output.img" ]]
done
printf 'keep' > "$work/output.img"
status=0
"$script" "$work/input.fw" "$work/output.img" || status=$?
[[ $status == 2 && $(cat "$work/output.img") == keep ]]
echo 'Argument checks passed'
