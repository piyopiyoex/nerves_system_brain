#!/usr/bin/env bash
# 物理 provisioning 用 fwup の選択・信頼境界を検査する。
set -euo pipefail
script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=tools/provisioning_fwup.sh
source "$script_dir/provisioning_fwup.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

brain_fwup_version_supported 1.16.0 || { echo 'Expected supported version' >&2; exit 1; }
if brain_fwup_version_supported 1.17.2; then
    echo 'Unexpected fwup version accepted' >&2
    exit 1
fi

cat > "$work/fwup" <<'MOCK'
#!/usr/bin/env bash
printf '1.16.0\n'
MOCK
chmod 0755 "$work/fwup"
if brain_require_provisioning_fwup "$work/fwup" 2>/dev/null; then
    echo 'Unexpected non-approved path accepted' >&2
    exit 1
fi
if brain_require_provisioning_fwup "$BRAIN_PROVISIONING_FWUP.missing" 2>/dev/null; then
    echo 'Unexpected missing fwup accepted' >&2
    exit 1
fi
printf 'Provisioning fwup policy checks passed.\n'
