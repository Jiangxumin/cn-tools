#!/usr/bin/env bash
#
# 11_install_acados.sh
#
# 原版手动安装步骤，来源：
#   - ansible/roles/acados/README.md
#   - ansible/roles/acados/tasks/main.yaml
#   - ansible/roles/acados/defaults/main.yaml
#
# 用法: ./11_install_acados.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

acados_version="${ACADOS_VERSION:-v0.5.3}"
tera_renderer_version="${ACADOS_TERA_RENDERER_VERSION:-v0.2.0}"

# Clone acados repository (shallow) with submodules
if [[ -d /opt/acados/.git ]]; then
    sudo git -C /opt/acados fetch --depth 1 origin "${acados_version}"
    sudo git -C /opt/acados checkout -f FETCH_HEAD
    sudo git -C /opt/acados submodule update --init --recursive --depth 1
else
    sudo git clone --depth 1 --branch "${acados_version}" --recurse-submodules --shallow-submodules https://github.com/acados/acados.git /opt/acados
fi

# Create build directory
sudo mkdir -p /opt/acados/build

# Configure acados with CMake
# Build and install acados
(
    cd /opt/acados/build
    sudo cmake -DACADOS_WITH_QPOASES=ON -DCMAKE_POSITION_INDEPENDENT_CODE=ON ..
    sudo make install -j"$(nproc)"
)

# Create acados bin directory
sudo mkdir -p /opt/acados/bin

# Download tera renderer
case "$(uname -m)" in
    x86_64|amd64)   tera_arch="amd64" ;;
    aarch64|arm64)  tera_arch="arm64" ;;
    *)
        echo "Unsupported architecture: $(uname -m)" >&2
        exit 1
        ;;
esac
sudo wget -O /opt/acados/bin/t_renderer "https://github.com/acados/tera_renderer/releases/download/${tera_renderer_version}/t_renderer-${tera_renderer_version}-linux-${tera_arch}"
sudo chmod 0755 /opt/acados/bin/t_renderer

# Create acados Python virtual environment
if [[ ! -f /opt/acados/.venv/bin/activate ]]; then
    sudo python3 -m venv /opt/acados/.venv
fi

# Upgrade pip inside the virtual environment
sudo /opt/acados/.venv/bin/pip install --upgrade pip

# Install Python packages in acados venv
sudo /opt/acados/.venv/bin/pip install casadi==3.7.2 sympy

# Install acados_template (editable) in acados venv
sudo /opt/acados/.venv/bin/pip install -e /opt/acados/interfaces/acados_template

# Add acados environment variables to ~/.bashrc
add_bashrc_line() {
    local line="$1"
    grep -qxF "${line}" "$HOME/.bashrc" 2>/dev/null || echo "${line}" >> "$HOME/.bashrc"
}

add_bashrc_line 'export CMAKE_PREFIX_PATH="/opt/acados:${CMAKE_PREFIX_PATH}"'
add_bashrc_line 'export ACADOS_SOURCE_DIR="/opt/acados"'
add_bashrc_line 'export LD_LIBRARY_PATH="/opt/acados/lib:${LD_LIBRARY_PATH}"'
