#!/usr/bin/env bash
# 物理 SD 書き込みに使う root 管理 fwup の信頼性を確認する。
BRAIN_PROVISIONING_FWUP=/usr/local/libexec/nerves-system-brain/fwup
BRAIN_PROVISIONING_FWUP_VERSION=1.16.0

brain_fwup_version_supported() {
    [[ ${1:-} == "$BRAIN_PROVISIONING_FWUP_VERSION" ]]
}

brain_require_provisioning_fwup() {
    local path=${1:-$BRAIN_PROVISIONING_FWUP}
    local owner mode version permissions dir_owner dir_mode dir_permissions

    [[ $path == "$BRAIN_PROVISIONING_FWUP" ]] || {
        echo "ERROR: unexpected provisioning fwup path: $path" >&2
        return 1
    }
    [[ -f $path && -x $path && ! -L $path ]] || {
        echo "ERROR: trusted fwup is missing or not a regular executable: $path" >&2
        return 1
    }
    dir_owner=$(stat -c '%u' -- "$(dirname -- "$path")") || return 1
    dir_mode=$(stat -c '%a' -- "$(dirname -- "$path")") || return 1
    dir_permissions=$((8#$dir_mode))
    [[ $dir_owner == 0 ]] && (( (dir_permissions & 0022) == 0 )) || {
        echo "ERROR: provisioning fwup directory must be root-owned and not group/world writable" >&2
        return 1
    }
    owner=$(stat -c '%u' -- "$path") || return 1
    [[ $owner == 0 ]] || {
        echo "ERROR: provisioning fwup must be owned by root: $path" >&2
        return 1
    }
    mode=$(stat -c '%a' -- "$path") || return 1
    permissions=$((8#$mode))
    (( (permissions & 0022) == 0 )) || {
        echo "ERROR: provisioning fwup must not be group/world writable: $path" >&2
        return 1
    }
    version=$("$path" --version 2>&1) || {
        echo "ERROR: cannot execute provisioning fwup: $path" >&2
        return 1
    }
    brain_fwup_version_supported "$version" || {
        echo "ERROR: provisioning fwup must be $BRAIN_PROVISIONING_FWUP_VERSION (found: $version)" >&2
        return 1
    }
    # shellcheck disable=SC2034
    # 呼び出し元の provision_sd.sh が provisioning report に記録する。
    BRAIN_PROVISIONING_FWUP_VERSION_ACTUAL=$version
}
