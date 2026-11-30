#!/usr/bin/env bash
# Copyright (c) 2026 kk
#
# This software is released under the MIT License.
# https://opensource.org/licenses/MIT

set -o errexit
set -o nounset
set -o pipefail

# curl exec:
# curl -fsSL https://raw.githubusercontent.com/kevin197011/krun/main/lib/sh/fix_openresty_nginx2root.sh | sudo bash
#
# NGINX2Root fix for OpenResty (https://nginx2root.com):
# force-upgrade to >= 1.31.9.1 (nginx core 1.31.9), restart, block SCTP.
# Env: MITIGATE_ONLY=1  SKIP_SCTP=1

# vars
MITIGATE_ONLY="${MITIGATE_ONLY:-0}"
SKIP_SCTP="${SKIP_SCTP:-0}"
MIN_VER="1.31.9.1"

# run code
krun::fix::openresty_nginx2root::run() {
    local platform='debian'
    command -v yum >/dev/null && platform='centos'
    command -v dnf >/dev/null && platform='centos'
    command -v brew >/dev/null && platform='mac'
    eval "${FUNCNAME/::run/::${platform}}"
}

# centos / rocky / rhel / alma
krun::fix::openresty_nginx2root::centos() {
    echo "Fixing NGINX2Root on OpenResty (Rocky/RHEL/Alma)..."

    [[ "$OSTYPE" != "darwin"* ]] && [[ $EUID -ne 0 ]] && echo "✗ Please run as root" && return 1

    if [[ "$MITIGATE_ONLY" == "1" ]]; then
        krun::fix::openresty_nginx2root::mitigate_http2
        krun::fix::openresty_nginx2root::common
        return 0
    fi

    if command -v dnf >/dev/null 2>&1; then
        dnf install -y yum-utils wget
    else
        yum install -y yum-utils wget
    fi

    krun::fix::openresty_nginx2root::setup_repo_centos
    krun::fix::openresty_nginx2root::backup_conf

    echo "↑ Force upgrade openresty to >= ${MIN_VER}..."
    if command -v dnf >/dev/null 2>&1; then
        dnf clean metadata
        dnf makecache
        dnf install -y openresty
        dnf upgrade -y openresty
    else
        yum clean metadata
        yum makecache
        yum install -y openresty
        yum update -y openresty
    fi

    krun::fix::openresty_nginx2root::common
}

# debian / ubuntu
krun::fix::openresty_nginx2root::debian() {
    echo "Fixing NGINX2Root on OpenResty (Ubuntu/Debian)..."

    [[ "$OSTYPE" != "darwin"* ]] && [[ $EUID -ne 0 ]] && echo "✗ Please run as root" && return 1

    if [[ "$MITIGATE_ONLY" == "1" ]]; then
        krun::fix::openresty_nginx2root::mitigate_http2
        krun::fix::openresty_nginx2root::common
        return 0
    fi

    . /etc/os-release
    local distro="$ID"
    local codename="${VERSION_CODENAME:-}"
    command -v lsb_release >/dev/null 2>&1 && codename="$(lsb_release -cs)"
    [[ -n "$codename" ]] || {
        echo "✗ Cannot detect distro codename" >&2
        return 1
    }

    case "$distro" in
        ubuntu | debian) ;;
        *)
            echo "✗ Unsupported ID=$distro (need ubuntu/debian)" >&2
            return 1
            ;;
    esac

    export DEBIAN_FRONTEND=noninteractive
    apt-get install -y --no-install-recommends wget gnupg ca-certificates lsb-release

    if systemctl is-active --quiet nginx 2>/dev/null; then
        systemctl stop nginx || true
        systemctl disable nginx 2>/dev/null || true
        echo "⚠ stopped nginx (avoid port/package conflict)"
    fi

    krun::fix::openresty_nginx2root::setup_repo_debian "$distro" "$codename"
    krun::fix::openresty_nginx2root::backup_conf

    echo "↑ Force upgrade openresty to >= ${MIN_VER}..."
    apt-get update -qq
    apt-get install -y openresty
    apt-get install -y --only-upgrade openresty || true

    krun::fix::openresty_nginx2root::common
}

# mac
krun::fix::openresty_nginx2root::mac() {
    echo "✗ macOS not supported (use Rocky/Ubuntu)"
    return 1
}

krun::fix::openresty_nginx2root::setup_repo_centos() {
    . /etc/os-release
    local id="${ID:-centos}"
    local major="${VERSION_ID%%.*}"
    major="${major:-9}"
    local base="centos"
    local repo="openresty2.repo"

    case "$id" in
        rocky) base="rocky" ;;
        rhel | redhat) base="rhel" ;;
        *) base="centos" ;;
    esac

    [[ "$major" -lt 9 ]] && repo="openresty.repo"

    wget -q -O /etc/yum.repos.d/openresty.repo \
        "https://openresty.org/package/${base}/${repo}"
    echo "✓ openresty.org yum repo (${base}/${repo})"
}

krun::fix::openresty_nginx2root::setup_repo_debian() {
    local distro="$1"
    local codename="$2"
    local arch
    arch="$(dpkg --print-architecture)"
    local keyring="/usr/share/keyrings/openresty.gpg"
    local list="/etc/apt/sources.list.d/openresty.list"
    local url="https://openresty.org/package/${distro}"

    [[ "$arch" == "arm64" ]] && url="https://openresty.org/package/arm64/${distro}"

    wget -q -O - https://openresty.org/package/pubkey.gpg |
        gpg --dearmor -o "$keyring"

    if [[ "$distro" == "ubuntu" ]]; then
        echo "deb [arch=${arch} signed-by=${keyring}] ${url} ${codename} main" >"$list"
    else
        echo "deb [arch=${arch} signed-by=${keyring}] ${url} ${codename} openresty" >"$list"
    fi
    echo "✓ openresty.org apt repo (${distro}/${codename})"
}

krun::fix::openresty_nginx2root::conf_dirs() {
    local d
    for d in /usr/local/openresty/nginx/conf /etc/openresty /usr/local/openresty/nginx/conf/conf.d; do
        [[ -d "$d" ]] && echo "$d"
    done
}

krun::fix::openresty_nginx2root::backup_conf() {
    local stamp bak root
    stamp="$(date +%Y%m%d%H%M%S)"
    bak="/root/openresty-conf-backup-${stamp}.tgz"
    root="/usr/local/openresty/nginx/conf"
    mkdir -p /root
    if [[ -d "$root" ]]; then
        tar czf "$bak" -C / usr/local/openresty/nginx/conf
        echo "✓ Config backup: $bak"
    elif [[ -d /etc/openresty ]]; then
        tar czf "$bak" -C / etc/openresty
        echo "✓ Config backup: $bak"
    fi
}

krun::fix::openresty_nginx2root::bin() {
    if command -v openresty >/dev/null 2>&1; then
        command -v openresty
        return 0
    fi
    [[ -x /usr/local/openresty/bin/openresty ]] && {
        echo /usr/local/openresty/bin/openresty
        return 0
    }
    return 1
}

# common: SCTP + nginx -t + restart + verify
krun::fix::openresty_nginx2root::common() {
    krun::fix::openresty_nginx2root::block_sctp

    local bin
    bin="$(krun::fix::openresty_nginx2root::bin)" || {
        echo "✗ openresty binary missing" >&2
        return 1
    }

    if [[ "$MITIGATE_ONLY" != "1" ]]; then
        if ! krun::fix::openresty_nginx2root::is_fixed; then
            echo "✗ Still vulnerable: $($bin -v 2>&1) (need >= ${MIN_VER})" >&2
            return 1
        fi
    fi

    if ! "$bin" -t; then
        echo "✗ openresty -t failed — fix config, then: systemctl restart openresty" >&2
        return 1
    fi

    if command -v systemctl >/dev/null 2>&1; then
        systemctl enable openresty 2>/dev/null || true
        # reload keeps old binary — must restart
        systemctl restart openresty
        if systemctl is-active --quiet openresty; then
            echo "✓ openresty restarted"
        else
            echo "✗ openresty failed to start" >&2
            systemctl status openresty --no-pager || true
            return 1
        fi
    fi

    echo "✓ NGINX2Root OpenResty fix done: $($bin -v 2>&1)"
}

# Fixed: OpenResty >= 1.31.9.1
krun::fix::openresty_nginx2root::is_fixed() {
    local bin ver
    bin="$(krun::fix::openresty_nginx2root::bin)" || return 1
    ver="$($bin -v 2>&1 | sed -n 's/.*openresty\/\([0-9.]*\).*/\1/p')"
    [[ -n "$ver" ]] || return 1
    krun::fix::openresty_nginx2root::ver_ge "$ver" "$MIN_VER"
}

krun::fix::openresty_nginx2root::ver_ge() {
    [[ "$(printf '%s\n' "$1" "$2" | sort -V | head -1)" == "$2" ]]
}

# Temporary: turn off HTTP/2 (CVE-2026-123007 + 123633 only)
krun::fix::openresty_nginx2root::mitigate_http2() {
    local changed=0 f dir
    while IFS= read -r dir; do
        while IFS= read -r -d '' f; do
            grep -qE 'listen[[:space:]].*http2|http2[[:space:]]+on' "$f" || continue
            cp -a "$f" "${f}.bak.nginx2root"
            sed -i -E 's/(listen[[:space:]][^;]*)[[:space:]]+http2/\1/g' "$f"
            sed -i -E 's/http2[[:space:]]+on[[:space:]]*;/http2 off;/g' "$f"
            changed=1
            echo "✓ HTTP/2 disabled: $f"
        done < <(find "$dir" -type f -name '*.conf' -print0 2>/dev/null)
    done < <(krun::fix::openresty_nginx2root::conf_dirs)

    [[ "$changed" -eq 0 ]] && echo "✓ No HTTP/2 directives found"
    local bin
    bin="$(krun::fix::openresty_nginx2root::bin 2>/dev/null)" && "$bin" -t
}

krun::fix::openresty_nginx2root::block_sctp() {
    if [[ "$SKIP_SCTP" == "1" ]]; then
        echo "⚠ SKIP_SCTP=1 — skip SCTP block"
        return 0
    fi

    mkdir -p /etc/modprobe.d
    cat >/etc/modprobe.d/disable-sctp.conf <<'EOF'
# NGINX2Root: block SCTP until kernel LPE is patched
install sctp /bin/false
blacklist sctp
EOF

    if lsmod 2>/dev/null | grep -q '^sctp\b'; then
        rmmod sctp 2>/dev/null || echo "⚠ sctp loaded — reboot to unload"
    fi
    echo "✓ SCTP blocked (/etc/modprobe.d/disable-sctp.conf)"
}

# run main
krun::fix::openresty_nginx2root::run "$@"
