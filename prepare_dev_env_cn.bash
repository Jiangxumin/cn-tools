#!/usr/bin/env bash
#
# prepare_dev_env_cn.bash
#
# 在运行 ansible-playbook autoware.dev_env.install_dev_env 之前，
# 做国内网络环境的初始化与排雷：
#
#   1. 为 root（Ansible become 任务）和全局 pip 配置国内镜像，
#      修复 acados 等角色因 root 的 pip 读不到用户级镜像而报
#      "Could not find a version that satisfies the requirement scipy
#       (from versions: none)" 的问题。
#   2. 校验/安装 pipx 版 ansible 10.x，并刷新 autoware.dev_env collection。
#   3. 检查本机已知的安装阻断项并按需修复（--fix）：
#        - Jetson 上必须跳过 nvidia tag（SBSA CUDA 源与 JetPack 驱动冲突）
#        - 已装 ROS 时建议跳过 ros2 tag（GitHub API 限流 / Signed-By 冲突）
#        - ~/.gnupg 属主不是当前用户（agnocast 的 GPG 校验失败）
#        - ros2.list 与 ros2.sources 同时存在（apt Signed-By 冲突）
#   4. 检查 GitHub / Launchpad / packages.ros.org 等关键源的连通性；
#      GitHub 直连不可用时可用 --github-mirror auto 探测国内镜像。
#   5. 输出下一步推荐的 ansible-playbook 命令（含自动拼好的 skip-tags）。
#
# 约定与 cn_tools/README.md 一致：默认继承代理环境变量，--no-proxy 关闭；
# 需要 sudo 的操作会先执行 sudo -v。
#
# 用法: ./prepare_dev_env_cn.bash [选项]（--help 查看全部）
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

MIRROR_PREF="tuna"
MIRROR_SET=0
MIRROR_URL=""
PROXY=""
PROXY_SET=0
NO_PROXY_MODE=0
FIX=0
DRY_RUN=0
SKIP_INSTALL=0
APT_CHECK=0
WARNINGS=0
ERRORS=0
SKIPS=()
UBUNTU_VERSION=""
UBUNTU_CODENAME=""
ROS_DISTRO=""
ROS_PRESENT=0
IS_JETSON=0
GITHUB_MIRROR_MODE="off"
GITHUB_MIRROR_BASE=""
GITHUB_MIRROR_APPLIED=0
GITHUB_MIRROR_ACTIVE=""
UNDO_GITHUB_MIRROR=0
GITHUB_STATE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cn_tools"
GITHUB_STATE_FILE="$GITHUB_STATE_DIR/github_mirror"
ACADOS_VERSION_REF="refs/heads/v0.5.3"
ACADOS_TERA_VERSION="v0.2.0"
GITHUB_MIRROR_CANDIDATES=(
    "https://gitclone.com/github.com/"
    "https://ghfast.top/https://github.com/"
    "https://gh-proxy.com/https://github.com/"
    "https://ghproxy.net/https://github.com/"
    "https://mirror.ghproxy.com/https://github.com/"
    "https://github.moeyy.xyz/https://github.com/"
    "https://gh.llkk.cc/https://github.com/"
    "https://kkgithub.com/"
    "https://bgithub.xyz/"
)

info() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; WARNINGS=$((WARNINGS + 1)); }
err()  { printf '[FAIL] %s\n' "$*" >&2; ERRORS=$((ERRORS + 1)); }
ok()   { printf '[ OK ] %s\n' "$*"; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
usage_error() { printf '[ERROR] %s\n' "$*" >&2; exit 2; }
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
    cat <<'EOF'
用法: prepare_dev_env_cn.bash [选项]

在运行 autoware.dev_env.install_dev_env 之前做国内网络初始化与排雷。

选项:
  --mirror tuna|ustc|aliyun  指定 pip 镜像；默认按 tuna -> ustc -> aliyun 自动选择
  --proxy URL                为连通性检查指定 HTTP(S) 代理
                             （默认继承 http_proxy/https_proxy 环境变量）
  --no-proxy                 连通性检查不使用代理
  --fix                      自动修复检测到的问题：
                               - ~/.gnupg 属主不是当前用户
                               - ros2.list 与 ros2.sources 的 Signed-By 冲突
  --dry-run                  只检查并打印将要做的事，不写配置、不安装
  --skip-install             跳过 ansible 安装与 collection 刷新
  --apt-check                额外运行 sudo apt-get update 检查 apt 源
  --github-mirror auto|BASE  GitHub 直连不可用时自动探测国内镜像，或使用指定前缀
                             （如 https://ghfast.top/https://github.com/）；
                             会写入系统 git 的 insteadOf 并预下载 tera renderer
  --undo-github-mirror       删除本脚本写入的系统 git 镜像改写
  --repo PATH                指定 Autoware 仓库根目录（默认脚本上两级）
  -h, --help                 显示本帮助

示例:
  ./cn_tools/prepare_dev_env_cn.bash
  ./cn_tools/prepare_dev_env_cn.bash --fix
  ./cn_tools/prepare_dev_env_cn.bash --proxy http://192.168.22.86:7897
  ./cn_tools/prepare_dev_env_cn.bash --github-mirror auto
  ./cn_tools/prepare_dev_env_cn.bash --undo-github-mirror
  ./cn_tools/prepare_dev_env_cn.bash --dry-run --apt-check

说明:
  - pip 镜像会写入 /etc/pip.conf 和 /root/.config/pip/pip.conf。
    Ansible 的 become 任务以 root（HOME=/root）运行 pip，
    不会读取普通用户的 ~/.pip/pip.conf。
  - 国内 pip 镜像是直连检查的；root 的 become 任务默认也不继承代理。
  - --github-mirror 会修改 /etc/gitconfig（url.<镜像>.insteadOf），
    安装完成后可用 --undo-github-mirror 撤销。
EOF
}

# ---- 参数解析 ----
while [[ $# -gt 0 ]]; do
    case "$1" in
        --mirror)
            [[ $# -ge 2 ]] || usage_error "--mirror 需要一个参数"
            case "$2" in
                tuna|ustc|aliyun) MIRROR_PREF="$2"; MIRROR_SET=1 ;;
                *) usage_error "非法镜像: $2（可选 tuna|ustc|aliyun）" ;;
            esac
            shift 2
            ;;
        --proxy)
            [[ $# -ge 2 ]] || usage_error "--proxy 需要一个参数"
            PROXY="$2"
            PROXY_SET=1
            NO_PROXY_MODE=0
            shift 2
            ;;
        --no-proxy)
            PROXY=""
            PROXY_SET=1
            NO_PROXY_MODE=1
            shift
            ;;
        --fix)
            FIX=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --skip-install)
            SKIP_INSTALL=1
            shift
            ;;
        --apt-check)
            APT_CHECK=1
            shift
            ;;
        --github-mirror)
            [[ $# -ge 2 ]] || usage_error "--github-mirror 需要一个参数（auto 或镜像前缀）"
            if [[ "$2" == "auto" ]]; then
                GITHUB_MIRROR_MODE="auto"
            else
                case "$2" in
                    http://*|https://*) ;;
                    *) usage_error "--github-mirror 需要一个 http(s) 前缀，例如 https://ghfast.top/https://github.com/" ;;
                esac
                GITHUB_MIRROR_MODE="base"
                GITHUB_MIRROR_BASE="$2"
                [[ "$GITHUB_MIRROR_BASE" == */ ]] || GITHUB_MIRROR_BASE="${GITHUB_MIRROR_BASE}/"
            fi
            shift 2
            ;;
        --undo-github-mirror)
            UNDO_GITHUB_MIRROR=1
            shift
            ;;
        --repo)
            [[ $# -ge 2 ]] || usage_error "--repo 需要一个参数"
            REPO_ROOT="$(cd "$2" 2>/dev/null && pwd)" || usage_error "仓库路径不存在: $2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage_error "未知参数: $1（使用 --help 查看用法）"
            ;;
    esac
done

# ---- 前置校验 ----
if [[ $EUID -eq 0 ]]; then
    SUDO=()
else
    command -v sudo >/dev/null 2>&1 || die "需要 sudo 才能写入 /etc/pip.conf 和 /root/.config/pip"
    SUDO=(sudo)
    if [[ $DRY_RUN -eq 0 || $FIX -eq 1 || $APT_CHECK -eq 1 || $UNDO_GITHUB_MIRROR -eq 1 ]]; then
        sudo -v || die "sudo 验证失败"
    fi
fi

# ---- 代理与网络环境 ----
if [[ $PROXY_SET -eq 0 ]]; then
    PROXY="${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}"
    if [[ -n "$PROXY" ]]; then
        info "检测到代理环境变量: $PROXY"
    fi
fi
if [[ $NO_PROXY_MODE -eq 1 ]]; then
    PROXY=""
elif [[ -n "$PROXY" && "$PROXY" != *"://"* ]]; then
    PROXY="http://$PROXY"
fi

NET_ENV=(env)
if [[ $NO_PROXY_MODE -eq 1 ]]; then
    NET_ENV+=(-u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
              -u all_proxy -u ALL_PROXY -u no_proxy -u NO_PROXY)
elif [[ -n "$PROXY" ]]; then
    NET_ENV+=("http_proxy=$PROXY" "https_proxy=$PROXY" "HTTP_PROXY=$PROXY" "HTTPS_PROXY=$PROXY" \
              "all_proxy=" "ALL_PROXY=")
fi

# 国内 pip 镜像必须直连检查：root 的 become 任务拿不到代理变量。
DIRECT_ENV=(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
            -u all_proxy -u ALL_PROXY -u no_proxy -u NO_PROXY)

net_url_ok() {
    local url="$1"
    if have curl; then
        "${NET_ENV[@]}" curl -fsSL --connect-timeout 5 --max-time 15 -o /dev/null "$url" >/dev/null 2>&1
    elif have wget; then
        "${NET_ENV[@]}" wget -q --spider --timeout=15 --tries=1 "$url" >/dev/null 2>&1
    else
        return 0
    fi
}

direct_url_ok() {
    local url="$1"
    if have curl; then
        "${DIRECT_ENV[@]}" curl -fsSL --connect-timeout 5 --max-time 15 -o /dev/null "$url" >/dev/null 2>&1
    elif have wget; then
        "${DIRECT_ENV[@]}" wget -q --spider --timeout=15 --tries=1 "$url" >/dev/null 2>&1
    else
        return 0
    fi
}

add_skip() {
    local t
    for t in "${SKIPS[@]}"; do
        if [[ "$t" == "$1" ]]; then
            return 0
        fi
    done
    SKIPS+=("$1")
}

# ---- 基础检查 ----
detect_os() {
    [[ -r /etc/os-release ]] || die "无法读取 /etc/os-release"
    # shellcheck disable=SC1091
    . /etc/os-release
    UBUNTU_VERSION="${VERSION_ID:-}"
    UBUNTU_CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
    case "$UBUNTU_VERSION" in
        22.04) ROS_DISTRO="humble" ;;
        24.04) ROS_DISTRO="jazzy" ;;
        *)
            err "只支持 Ubuntu 22.04 / 24.04，当前: ${UBUNTU_VERSION:-未知}"
            return 0
            ;;
    esac
    ok "Ubuntu $UBUNTU_VERSION ($UBUNTU_CODENAME) -> ROS 2 $ROS_DISTRO"
}

detect_platform() {
    local arch kernel
    arch="$(uname -m)"
    kernel="$(uname -r)"
    ok "架构: $arch，内核: $kernel"

    if [[ "$kernel" == *tegra* || -e /etc/nv_tegra_release || -e /etc/nv-tegra-release ]]; then
        IS_JETSON=1
        info "检测到 Jetson / L4T：推荐跳过 nvidia tag"
        info "  JetPack 已提供 CUDA/TensorRT；cuda 角色会走 SBSA 源并尝试安装 nvidia-open，与 JetPack 驱动冲突"
        info "  注意：nvidia tag 同时覆盖 spconv；需要时可单独执行 --tags spconv -e spconv_is_jetson=true 补装"
        add_skip nvidia
        if ! have nvidia-smi && ! compgen -G "/usr/local/cuda*" >/dev/null 2>&1; then
            warn "未检测到 nvidia-smi 或 /usr/local/cuda*，请确认 JetPack 的 CUDA 已安装"
        fi
    else
        ok "非 Jetson，nvidia tag 保留（由 playbook 正常安装 CUDA/TensorRT）"
    fi
}

detect_ros() {
    [[ -n "$ROS_DISTRO" ]] || return 0
    if [[ -f "/opt/ros/$ROS_DISTRO/setup.bash" ]]; then
        ROS_PRESENT=1
        ok "已安装 ROS 2 $ROS_DISTRO (/opt/ros/$ROS_DISTRO)"
        add_skip ros2
        info "推荐跳过 ros2 tag：该角色每次都会访问 api.github.com，并安装 ros2-apt-source（可能与现有 ros2.list 产生 Signed-By 冲突）"
    else
        ROS_PRESENT=0
        warn "未检测到 /opt/ros/$ROS_DISTRO：ros2 角色会运行，需要访问 api.github.com"
    fi
}

# ---- pip 镜像 ----
mirror_url_for() {
    case "$1" in
        tuna)   printf 'https://pypi.tuna.tsinghua.edu.cn/simple' ;;
        ustc)   printf 'https://pypi.mirrors.ustc.edu.cn/simple' ;;
        aliyun) printf 'https://mirrors.aliyun.com/pypi/simple' ;;
        *)      return 1 ;;
    esac
}

select_mirror() {
    local m base
    if [[ $MIRROR_SET -eq 1 ]]; then
        MIRROR_URL="$(mirror_url_for "$MIRROR_PREF")" || usage_error "未知镜像: $MIRROR_PREF"
        if direct_url_ok "$MIRROR_URL/scipy/"; then
            ok "pip 镜像可达: $MIRROR_PREF ($MIRROR_URL)"
        else
            warn "指定的 pip 镜像当前直连不可达: $MIRROR_PREF ($MIRROR_URL)；仍会写入配置"
        fi
        return 0
    fi

    for m in tuna ustc aliyun; do
        base="$(mirror_url_for "$m")"
        if direct_url_ok "$base/scipy/"; then
            MIRROR_PREF="$m"
            MIRROR_URL="$base"
            ok "自动选择 pip 镜像: $m ($base)"
            return 0
        fi
        warn "pip 镜像不可达，尝试下一个: $m ($base)"
    done

    die "TUNA / USTC / 阿里云 pip 镜像都直连不可达，无法初始化 pip。请检查网络后重试。"
}

backup_path() {
    local f="$1" bak
    [[ -e "$f" ]] || return 0
    bak="${f}.bak.$(date +%Y%m%d%H%M%S)"
    "${SUDO[@]}" cp -a "$f" "$bak"
    info "已备份: $f -> $bak"
}

write_pip_conf() {
    local f="$1"
    if [[ -f "$f" ]] && grep -qxF "index-url = $MIRROR_URL" "$f" 2>/dev/null; then
        ok "pip 配置已是目标镜像: $f"
        return 0
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将写入 $f: index-url = $MIRROR_URL"
        return 0
    fi
    backup_path "$f"
    "${SUDO[@]}" install -d -m 0755 "$(dirname "$f")"
    printf '[global]\nindex-url = %s\n' "$MIRROR_URL" | "${SUDO[@]}" tee "$f" >/dev/null
    "${SUDO[@]}" chmod 0644 "$f"
    ok "已写入 pip 配置: $f"
}

# ---- GitHub 镜像（可选，处理 GitHub 直连不稳定） ----
github_state_read() {
    [[ -f "$GITHUB_STATE_FILE" ]] || return 0
    head -n 1 "$GITHUB_STATE_FILE" 2>/dev/null || true
}

github_state_write() {
    mkdir -p "$GITHUB_STATE_DIR"
    printf '%s\n' "$1" > "$GITHUB_STATE_FILE"
}

github_direct_ok() {
    local out
    # 必须直连验证：Ansible 的 become 任务拿不到代理变量，
    # 不能因为“普通 shell 里代理可用”就跳过镜像。
    out="$( "${DIRECT_ENV[@]}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote \
        https://github.com/acados/acados.git "$ACADOS_VERSION_REF" 2>/dev/null )" || return 1
    [[ -n "$out" ]] || return 1
    out="$( "${DIRECT_ENV[@]}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote \
        https://github.com/acados/blasfeo.git 2>/dev/null )" || return 1
    [[ -n "$out" ]]
}

github_mirror_ok() {
    local base="$1" out
    out="$( "${DIRECT_ENV[@]}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote \
        "${base}acados/acados.git" "$ACADOS_VERSION_REF" 2>/dev/null )" || return 1
    [[ -n "$out" ]] || return 1
    out="$( "${DIRECT_ENV[@]}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote \
        "${base}acados/blasfeo.git" 2>/dev/null )" || return 1
    [[ -n "$out" ]]
}

github_asset_arch() {
    case "$(uname -m)" in
        aarch64|arm64) printf 'arm64' ;;
        x86_64|amd64)  printf 'amd64' ;;
        *)             return 1 ;;
    esac
}

github_install_tera() {
    local arch b url tmp desc found
    arch="$(github_asset_arch)" || {
        warn "不支持的架构 $(uname -m)，跳过 tera renderer 预下载"
        return 0
    }
    if [[ -e /opt/acados/bin/t_renderer ]]; then
        desc="$(file -b /opt/acados/bin/t_renderer 2>/dev/null || true)"
        if [[ "$desc" == *ELF* ]] \
            && { [[ "$arch" == "arm64" && "$desc" == *aarch64* ]] || [[ "$arch" == "amd64" && "$desc" == *x86-64* ]]; }; then
            ok "已存在 /opt/acados/bin/t_renderer（$desc），跳过预下载"
            return 0
        fi
        warn "现有 /opt/acados/bin/t_renderer 不是当前架构的 ELF，准备替换"
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 如 /opt/acados/bin/t_renderer 不存在，将尝试预下载 t_renderer-${ACADOS_TERA_VERSION}-linux-${arch}"
        return 0
    fi
    for b in "$GITHUB_MIRROR_ACTIVE" "${GITHUB_MIRROR_CANDIDATES[@]}"; do
        [[ -n "$b" ]] || continue
        url="${b}acados/tera_renderer/releases/download/${ACADOS_TERA_VERSION}/t_renderer-${ACADOS_TERA_VERSION}-linux-${arch}"
        tmp="$(mktemp)"
        found=0
        if "${DIRECT_ENV[@]}" curl -fL --retry 2 --connect-timeout 10 --max-time 300 -o "$tmp" "$url" >/dev/null 2>&1; then
            desc="$(file -b "$tmp" 2>/dev/null || true)"
            if [[ "$desc" == *ELF* ]]; then
                if [[ "$arch" == "arm64" && "$desc" == *aarch64* ]]; then
                    found=1
                elif [[ "$arch" == "amd64" && "$desc" == *x86-64* ]]; then
                    found=1
                fi
            fi
        fi
        if [[ $found -eq 1 ]]; then
            "${SUDO[@]}" install -d -m 0755 /opt/acados/bin
            "${SUDO[@]}" install -m 0755 "$tmp" /opt/acados/bin/t_renderer
            rm -f "$tmp"
            ok "已预下载 /opt/acados/bin/t_renderer（镜像: $b）"
            return 0
        fi
        rm -f "$tmp"
    done
    warn "所有镜像都未能提供可用的 tera renderer"
    return 1
}

undo_github_mirror() {
    local base
    base="$(github_state_read)"
    if [[ -z "$base" ]]; then
        warn "没有找到本脚本记录的 GitHub 镜像（$GITHUB_STATE_FILE）"
        info "当前系统 git 的 url.*.insteadOf 配置："
        "${SUDO[@]}" git config --system --get-regexp '^url\.' 2>/dev/null | sed 's/^/  /' || true
        return 0
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将删除系统 git 改写: url.${base}.insteadOf"
        return 0
    fi
    if "${SUDO[@]}" git config --system --unset-all "url.${base}.insteadOf" 2>/dev/null; then
        ok "已删除系统 git 改写: https://github.com/ -> $base"
    else
        warn "系统配置中没有找到 $base，可能已被手动删除"
    fi
    rm -f "$GITHUB_STATE_FILE"
    GITHUB_MIRROR_APPLIED=0
    GITHUB_MIRROR_ACTIVE=""
    info "GitHub 已恢复为直连（或你原先的配置）"
}

setup_github_mirror() {
    [[ "$GITHUB_MIRROR_MODE" != "off" ]] || return 0
    if ! have git || ! have curl; then
        warn "缺少 git 或 curl，无法配置 GitHub 镜像"
        return 0
    fi

    local base old_base b out
    old_base="$(github_state_read)"

    if [[ "$GITHUB_MIRROR_MODE" == "base" ]]; then
        base="$GITHUB_MIRROR_BASE"
        if github_mirror_ok "$base"; then
            ok "指定 GitHub 镜像可用: $base"
        else
            warn "指定 GitHub 镜像当前不可用: $base（仍会写入配置）"
        fi
    else
        if github_direct_ok; then
            ok "GitHub 直连可用，跳过镜像配置"
            if [[ -n "$old_base" ]]; then
                info "检测到本脚本之前写入的镜像，移除后恢复直连"
                undo_github_mirror
            fi
            return 0
        fi
        info "GitHub 直连不可用，探测国内镜像 ..."
        base=""
        for b in "${GITHUB_MIRROR_CANDIDATES[@]}"; do
            if github_mirror_ok "$b"; then
                base="$b"
                break
            fi
            info "不可用: $b"
        done
        if [[ -z "$base" ]]; then
            err "没有可用的 GitHub 镜像；acados 的 clone / tera 下载会失败"
            return 0
        fi
        ok "选择 GitHub 镜像: $base"
    fi

    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将执行: git config --system url.${base}.insteadOf https://github.com/"
        return 0
    fi

    if [[ -n "$old_base" && "$old_base" != "$base" ]]; then
        "${SUDO[@]}" git config --system --unset-all "url.${old_base}.insteadOf" 2>/dev/null || true
    fi
    "${SUDO[@]}" git config --system "url.${base}.insteadOf" "https://github.com/"
    github_state_write "$base"
    GITHUB_MIRROR_APPLIED=1
    GITHUB_MIRROR_ACTIVE="$base"
    ok "系统 git 已改写: https://github.com/ -> $base"

    out="$( "${DIRECT_ENV[@]}" GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote \
        https://github.com/acados/acados.git "$ACADOS_VERSION_REF" 2>/dev/null || true )"
    if [[ -n "$out" ]]; then
        ok "改写验证通过（git ls-remote acados）"
    else
        warn "改写后 git ls-remote 仍失败，请检查镜像或运行 --undo-github-mirror"
    fi

    if ! github_install_tera; then
        warn "tera renderer 预下载失败；playbook 的 Download tera renderer 任务可能失败"
    fi
}

# ---- ansible / collection ----
ensure_ansible() {
    if have ansible-playbook; then
        local path ver
        path="$(command -v ansible-playbook)"
        ver="$(ansible --version 2>/dev/null | head -n1 || true)"
        ok "已找到 ansible-playbook: $path"
        if [[ -n "$ver" ]]; then
            info "版本: $ver"
        fi
        if [[ "$path" == /usr/bin/* ]]; then
            warn "这是 apt 安装的 ansible，版本可能过旧；建议按 ansible/README.md 改用 pipx 的 ansible 10.x"
        fi
        return 0
    fi

    if [[ $SKIP_INSTALL -eq 1 ]]; then
        info "未找到 ansible-playbook；已指定 --skip-install，跳过安装"
        return 0
    fi

    info "未找到 ansible-playbook，准备安装 pipx 版 ansible 10.x"
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将执行: PIP_INDEX_URL=$MIRROR_URL pipx install --include-deps --force 'ansible==10.*'"
        return 0
    fi

    if ! have pipx && ! { have python3 && python3 -m pipx --version >/dev/null 2>&1; }; then
        info "安装 pipx ..."
        "${SUDO[@]}" apt-get update
        "${SUDO[@]}" apt-get install -y pipx
    fi

    if have pipx; then
        PIP_INDEX_URL="$MIRROR_URL" pipx install --include-deps --force "ansible==10.*"
    else
        PIP_INDEX_URL="$MIRROR_URL" python3 -m pipx install --include-deps --force "ansible==10.*"
    fi

    export PATH="$HOME/.local/bin:$PATH"
    hash -r 2>/dev/null || true
    have ansible-playbook || die "ansible 安装后仍找不到 ansible-playbook；请重新登录或把 $HOME/.local/bin 加入 PATH"
    ok "ansible 安装完成"
}

ensure_collection() {
    if [[ $SKIP_INSTALL -eq 1 ]]; then
        info "已指定 --skip-install，跳过 collection 刷新"
        return 0
    fi
    if ! have ansible-galaxy; then
        warn "未找到 ansible-galaxy，跳过 collection 刷新；请先安装 ansible"
        return 0
    fi
    info "刷新 autoware.dev_env collection ..."
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将在 $REPO_ROOT 执行: ansible-galaxy collection install -f -r ansible-galaxy-requirements.yaml"
        return 0
    fi
    ( cd "$REPO_ROOT" && ansible-galaxy collection install -f -r ansible-galaxy-requirements.yaml )
    ok "collection 已刷新"
}

# ---- 已知阻断项 ----
check_gpg() {
    local dir="$HOME/.gnupg" uid owner
    if [[ ! -d "$dir" ]]; then
        ok "~/.gnupg 不存在（首次运行 gpg 时会创建）"
        return 0
    fi
    uid="$(id -u)"
    owner="$(stat -c %u "$dir" 2>/dev/null || printf '%s' "$uid")"
    if [[ "$owner" != "$uid" ]]; then
        warn "~/.gnupg 属主是 uid=$owner，不是当前用户 uid=$uid"
        warn "agnocast 角色的 gpg --show-keys 会报 unsafe ownership / Permission denied"
        if [[ $FIX -eq 1 ]]; then
            if [[ $DRY_RUN -eq 1 ]]; then
                info "[dry-run] 将执行: chown -R $(id -un):$(id -gn) $dir && chmod 700 $dir"
            else
                "${SUDO[@]}" chown -R "$(id -u):$(id -g)" "$dir"
                "${SUDO[@]}" chmod 700 "$dir"
                "${SUDO[@]}" rm -f "$dir/.#lk"* "$dir/"*.lock
                ok "已修复 ~/.gnupg 属主并清理陈旧锁文件"
            fi
        else
            info "修复：sudo chown -R $(id -un):$(id -gn) ~/.gnupg && chmod 700 ~/.gnupg（或加 --fix）"
        fi
    elif [[ ! -w "$dir" ]]; then
        warn "~/.gnupg 对当前用户不可写：gpg 无法创建锁文件"
    else
        ok "~/.gnupg 属主/权限正常"
    fi
}

check_apt_ros_conflict() {
    local list="/etc/apt/sources.list.d/ros2.list"
    local src="/etc/apt/sources.list.d/ros2.sources"
    if [[ -f "$list" && -f "$src" ]] \
        && grep -q "packages.ros.org" "$list" 2>/dev/null \
        && grep -q "packages.ros.org" "$src" 2>/dev/null; then
        warn "ros2.list 与 ros2.sources 同时指向 packages.ros.org，Signed-By 不同会让所有 apt 操作失败"
        if [[ $FIX -eq 1 ]]; then
            if [[ $DRY_RUN -eq 1 ]]; then
                info "[dry-run] 将停用手工 ros2.list，保留包管理的 ros2.sources"
            else
                local backup="$list.disabled.$(date +%Y%m%d%H%M%S)"
                "${SUDO[@]}" mv "$list" "$backup"
                ok "已停用 $list -> $backup（ros2.sources 保留）"
            fi
        else
            info "修复：sudo mv $list ${list}.disabled.\$(date +%s)（或加 --fix）"
        fi
    else
        ok "未检测到 ros2.list / ros2.sources 冲突"
    fi
}

check_apt() {
    [[ $APT_CHECK -eq 1 ]] || return 0
    local out rc=0
    info "运行 apt-get update 检查源配置（最多 300 秒）..."
    out="$("${SUDO[@]}" timeout 300 apt-get update 2>&1)" || rc=$?
    if grep -qi "could not be read" <<<"$out"; then
        err "apt 源存在 Signed-By/格式冲突，apt 操作会全部失败"
        grep -i "could not be read" <<<"$out" | sed 's/^/        /' >&2 || true
    elif [[ $rc -ne 0 ]]; then
        warn "apt-get update 退出码 $rc（超时或源暂时不可达）"
        grep -iE "^(E:|Err:)" <<<"$out" | head -n 10 | sed 's/^/        /' >&2 || true
    else
        ok "apt-get update 成功"
    fi
}

# ---- 连通性检查 ----
check_network() {
    if [[ $NO_PROXY_MODE -eq 1 ]]; then
        info "连通性检查：直连（--no-proxy）"
    elif [[ -n "$PROXY" ]]; then
        info "连通性检查：代理 $PROXY"
    else
        info "连通性检查：继承当前环境变量（可能包含 all_proxy）"
    fi

    # GitHub：acados 角色会 clone https://github.com/acados/acados.git
    if ! have git; then
        warn "未找到 git，acados 角色会失败"
    elif "${NET_ENV[@]}" GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote --heads https://github.com/acados/acados.git >/dev/null 2>&1; then
        if [[ $GITHUB_MIRROR_APPLIED -eq 1 && -n "$GITHUB_MIRROR_ACTIVE" ]]; then
            ok "GitHub 经镜像可达: $GITHUB_MIRROR_ACTIVE"
        else
            ok "GitHub (acados.git) 可达"
        fi
    else
        warn "GitHub (acados.git) 不可达：acados 角色会 git clone 失败；可尝试 --github-mirror auto"
    fi

    # ROS apt 源：ros2_dev_tools 等角色会 apt 安装
    if [[ -n "$UBUNTU_CODENAME" ]]; then
        if net_url_ok "http://packages.ros.org/ros2/ubuntu/dists/$UBUNTU_CODENAME/Release"; then
            ok "packages.ros.org 可达"
        else
            warn "packages.ros.org 不可达：ros2_dev_tools 等 apt 步骤可能失败"
        fi
    fi

    # ros2 角色：只有未安装 ROS 时才需要
    if [[ $ROS_PRESENT -eq 0 && -n "$ROS_DISTRO" ]]; then
        if net_url_ok "https://api.github.com/repos/ros-infrastructure/ros-apt-source/releases/latest"; then
            ok "api.github.com 可达（ros2 角色需要）"
        else
            err "api.github.com 不可达：ros2 角色无法获取 ros-apt-source；请修复网络/代理，或手动安装 ROS 2 后跳过 ros2 tag"
        fi
    fi

    # agnocast：keyserver + Launchpad PPA
    local keyserver_url="https://keyserver.ubuntu.com/pks/lookup?op=get&search=0xCFDB1950382092423DF37D3E075CD8B5C91E5ACA"
    local ppa_url="https://ppa.launchpad.net/t4-system-software/agnocast/ubuntu/dists/${UBUNTU_CODENAME:-jammy}/Release"
    if net_url_ok "$keyserver_url" && net_url_ok "$ppa_url"; then
        ok "agnocast 的 keyserver / Launchpad PPA 可达"
    else
        warn "agnocast 的 keyserver 或 Launchpad PPA 不可达"
        add_skip agnocast
        info "推荐跳过 agnocast tag（可选中间件）；网络恢复后可单独执行 --tags agnocast 补装"
    fi
}

check_disk() {
    local avail_kb
    avail_kb="$(df -Pk "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')" || true
    [[ -n "$avail_kb" ]] || return 0
    if (( avail_kb < 5 * 1024 * 1024 )); then
        warn "家目录可用空间不足 5 GB（约 $((avail_kb / 1024 / 1024)) GB）；artifacts 模型约 10–20 GB"
    else
        ok "家目录可用空间约 $((avail_kb / 1024 / 1024)) GB"
    fi
}

# ---- 主流程 ----
if [[ $UNDO_GITHUB_MIRROR -eq 1 ]]; then
    undo_github_mirror
    exit 0
fi

[[ -f "$REPO_ROOT/ansible-galaxy-requirements.yaml" ]] \
    || die "在 $REPO_ROOT 找不到 ansible-galaxy-requirements.yaml（用 --repo 指定仓库根目录）"
[[ -f "$REPO_ROOT/ansible/playbooks/install_dev_env.yaml" ]] \
    || die "在 $REPO_ROOT 找不到 ansible/playbooks/install_dev_env.yaml"

GITHUB_MIRROR_ACTIVE="$(github_state_read)"
if [[ -n "$GITHUB_MIRROR_ACTIVE" ]]; then
    GITHUB_MIRROR_APPLIED=1
fi

detect_os
detect_platform
select_mirror

info "为 root / 全局 pip 写入国内镜像（Ansible become 任务以 root 运行 pip）..."
write_pip_conf "/etc/pip.conf"
write_pip_conf "/root/.config/pip/pip.conf"

if [[ -x /opt/acados/.venv/bin/pip && $DRY_RUN -eq 0 ]]; then
    root_index="$("${SUDO[@]}" env HOME=/root /opt/acados/.venv/bin/pip config get global.index-url 2>/dev/null || true)"
    if [[ -n "$root_index" ]]; then
        ok "root 的 pip 当前 index-url: $root_index"
    fi
fi

ensure_ansible
ensure_collection
setup_github_mirror
detect_ros
check_gpg
check_apt_ros_conflict
check_apt
check_network
check_disk

if [[ -n "$PROXY" ]]; then
    warn "连通性检查使用了代理 $PROXY，但 Ansible 的 become 任务默认不继承代理变量；若根权限下载仍需代理，请为 root 配置 git/apt 代理或确认 sudo -E 可用"
fi

skip_str="无"
if [[ ${#SKIPS[@]} -gt 0 ]]; then
    skip_str="$(IFS=,; printf '%s' "${SKIPS[*]}")"
fi

arch_note=""
if [[ $IS_JETSON -eq 1 ]]; then
    arch_note=" (Jetson/L4T)"
fi
ros_note="未检测到"
if [[ $ROS_PRESENT -eq 1 ]]; then
    ros_note="/opt/ros/$ROS_DISTRO"
fi

printf '\n'
info "================ 预检摘要 ================"
printf '  Ubuntu          : %s (%s)\n' "${UBUNTU_VERSION:-未知}" "${UBUNTU_CODENAME:-未知}"
printf '  架构            : %s%s\n' "$(uname -m)" "$arch_note"
printf '  ROS 2           : %s\n' "$ros_note"
printf '  pip 镜像        : %s (%s)\n' "$MIRROR_PREF" "$MIRROR_URL"
if [[ $DRY_RUN -eq 1 ]]; then
    printf '  root pip 配置   : (dry-run，未写入)\n'
else
    printf '  root pip 配置   : /etc/pip.conf, /root/.config/pip/pip.conf\n'
fi
if [[ $GITHUB_MIRROR_APPLIED -eq 1 && -n "$GITHUB_MIRROR_ACTIVE" ]]; then
    printf '  GitHub 镜像     : %s（已应用）\n' "$GITHUB_MIRROR_ACTIVE"
else
    printf '  GitHub 镜像     : 未启用\n'
fi
printf '  建议 skip-tags  : %s\n' "$skip_str"
printf '  警告 / 错误     : %d / %d\n' "$WARNINGS" "$ERRORS"

cat <<EOF

下一步（在 $REPO_ROOT 下执行）：

  cd "$REPO_ROOT"
EOF
if [[ ${#SKIPS[@]} -gt 0 ]]; then
    cat <<EOF
  ansible-playbook autoware.dev_env.install_dev_env \\
    --skip-tags $skip_str --ask-become-pass
EOF
else
    cat <<EOF
  ansible-playbook autoware.dev_env.install_dev_env --ask-become-pass
EOF
fi
cat <<EOF

artifacts（ML 模型，约 10–20 GB）建议网络好时单独执行：

  ansible-playbook autoware.dev_env.install_dev_env --tags artifacts --ask-become-pass

注意：本脚本只做安装前初始化与检查，不会运行 playbook。
EOF

if [[ $GITHUB_MIRROR_APPLIED -eq 1 ]]; then
    cat <<EOF

安装完成后如需恢复 GitHub 直连：
  "$SCRIPT_DIR/prepare_dev_env_cn.bash" --undo-github-mirror
EOF
fi

if [[ $ERRORS -gt 0 ]]; then
    printf '\n' >&2
    die "有 $ERRORS 个阻断项，请按上面的 [FAIL] 处理后再运行 playbook"
fi

info "预检完成，没有发现阻断项。"
