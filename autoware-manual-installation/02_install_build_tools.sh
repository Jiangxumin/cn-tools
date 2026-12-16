#!/usr/bin/env bash
#
# 02_install_build_tools.sh
#
# 原版手动安装步骤，来源：ansible/roles/build_tools/README.md#manual-installation
# 包含 README 中的 Configuration (Recommended) 配置。
#
# 用法: ./02_install_build_tools.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

# Manual Installation
sudo apt-get update
sudo apt-get install -y ccache

# Configuration (Recommended)
mkdir -p "$HOME/.cache/ccache"

add_bashrc_line() {
    local line="$1"
    grep -qxF "${line}" "$HOME/.bashrc" 2>/dev/null || echo "${line}" >> "$HOME/.bashrc"
}

add_bashrc_line 'export CMAKE_C_COMPILER_LAUNCHER=ccache'
add_bashrc_line 'export CMAKE_CXX_COMPILER_LAUNCHER=ccache'
add_bashrc_line 'export CCACHE_DIR="$HOME/.cache/ccache/"'
add_bashrc_line 'export CCACHE_LOGFILE=/tmp/ccache.log'

# Configure ccache maximum size
CCACHE_CONF="$HOME/.cache/ccache/ccache.conf"
if ! grep -q '^max_size[[:space:]]*=' "${CCACHE_CONF}" 2>/dev/null; then
    echo 'max_size = 15G' >> "${CCACHE_CONF}"
fi
