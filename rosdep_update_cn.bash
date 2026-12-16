#!/usr/bin/env bash
#
# rosdep_update_cn.bash
#
# 使用国内镜像（TUNA / USTC）初始化并更新 rosdep，绕开 GitHub raw。
# 不修改 ~/.bashrc，只在结束时提示需要持久化的环境变量。
#
# 用法: ./rosdep_update_cn.bash [--mirror tuna|ustc] [--print] [--no-proxy]

set -euo pipefail

MIRROR_TUNA="https://mirrors.tuna.tsinghua.edu.cn/rosdistro"
MIRROR_USTC="https://mirrors.ustc.edu.cn/rosdistro"
SOURCES_DIR="/etc/ros/rosdep/sources.list.d"
SOURCES_FILE="$SOURCES_DIR/20-default.list"

MIRROR="tuna"
PRINT=0
NO_PROXY_MODE=0
BACKED_UP=0

info() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
usage_error() { printf '[ERROR] %s\n' "$*" >&2; exit 2; }

usage() {
    cat <<'EOF'
用法: rosdep_update_cn.bash [选项]

使用 TUNA / USTC 镜像初始化并更新 rosdep，不依赖 GitHub raw。

选项:
  --mirror tuna|ustc  首选镜像，默认 tuna；失败时自动尝试另一个
  --print             只打印将写入的 sources 列表，不执行 sudo/rosdep
  --no-proxy          执行 rosdep update 时清除代理环境变量
  -h, --help          显示本帮助

示例:
  ./rosdep_update_cn.bash
  ./rosdep_update_cn.bash --mirror ustc
  ./rosdep_update_cn.bash --print
EOF
}

mirror_base() {
    case "$1" in
        tuna) printf '%s\n' "$MIRROR_TUNA" ;;
        ustc) printf '%s\n' "$MIRROR_USTC" ;;
        *)    usage_error "内部错误: 未知镜像 $1" ;;
    esac
}

print_sources() {
    local base="$1"
    printf 'yaml %s/rosdep/osx-homebrew.yaml osx\n' "$base"
    printf 'yaml %s/rosdep/base.yaml\n' "$base"
    printf 'yaml %s/rosdep/python.yaml\n' "$base"
    printf 'yaml %s/rosdep/ruby.yaml\n' "$base"
    # 不写 gbpdistro fuerte 遗留项：rosdep 处理它时会硬编码访问
    # raw.githubusercontent.com 的 releases/targets.yaml，无法走镜像。
}

write_sources() {
    local base="$1" backup
    "${SUDO[@]}" mkdir -p "$SOURCES_DIR"
    if [[ -f "$SOURCES_FILE" && $BACKED_UP -eq 0 ]]; then
        backup="$SOURCES_FILE.bak.$(date +%Y%m%d%H%M%S)"
        "${SUDO[@]}" cp -a "$SOURCES_FILE" "$backup"
        info "已备份原 sources 列表: $backup"
        BACKED_UP=1
    fi
    print_sources "$base" | "${SUDO[@]}" tee "$SOURCES_FILE" >/dev/null
}

update_rosdep() {
    local base="$1"
    if [[ $NO_PROXY_MODE -eq 1 ]]; then
        env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
            -u all_proxy -u ALL_PROXY \
            ROSDISTRO_INDEX_URL="$base/index-v4.yaml" rosdep update
    else
        env ROSDISTRO_INDEX_URL="$base/index-v4.yaml" rosdep update
    fi
}

# ---- 参数解析 ----
while [[ $# -gt 0 ]]; do
    case "$1" in
        --mirror)
            [[ $# -ge 2 ]] || usage_error "--mirror 需要一个参数"
            case "$2" in
                tuna|ustc) MIRROR="$2" ;;
                *) usage_error "非法镜像: $2（可选 tuna|ustc）" ;;
            esac
            shift 2
            ;;
        --print)    PRINT=1; shift ;;
        --no-proxy) NO_PROXY_MODE=1; shift ;;
        -h|--help)  usage; exit 0 ;;
        *)          usage_error "未知参数: $1（使用 --help 查看用法）" ;;
    esac
done

if [[ $PRINT -eq 1 ]]; then
    print_sources "$(mirror_base "$MIRROR")"
    exit 0
fi

# ---- 前置检查 ----
command -v rosdep >/dev/null 2>&1 \
    || die "未找到 rosdep，请先安装（例如 sudo apt install python3-rosdep）"

if [[ $EUID -eq 0 ]]; then
    SUDO=()
else
    command -v sudo >/dev/null 2>&1 || die "需要 sudo 才能写入 $SOURCES_DIR"
    SUDO=(sudo)
    if ! sudo -n true 2>/dev/null; then
        sudo -v || die "sudo 验证失败"
    fi
fi

# ---- 依次尝试镜像 ----
if [[ "$MIRROR" == "tuna" ]]; then
    FIRST="$MIRROR_TUNA"; SECOND="$MIRROR_USTC"
else
    FIRST="$MIRROR_USTC"; SECOND="$MIRROR_TUNA"
fi

OK=0
SUCCESS_BASE=""
for base in "$FIRST" "$SECOND"; do
    info "尝试镜像: $base"
    if ! write_sources "$base"; then
        warn "写入 sources 列表失败，换下一个镜像"
        continue
    fi
    if update_rosdep "$base"; then
        OK=1
        SUCCESS_BASE="$base"
        break
    fi
    warn "rosdep update 失败，换下一个镜像"
done

if [[ $OK -ne 1 ]]; then
    die "所有镜像都失败了。请检查网络/代理（可试 --no-proxy）后重试"
fi

info "rosdep 更新成功（镜像: $SUCCESS_BASE）"
info "sources 列表: $SOURCES_FILE"
info "如需以后手动执行 rosdep update 也走镜像，可把下面一行加入 ~/.bashrc："
printf "export ROSDISTRO_INDEX_URL='%s/index-v4.yaml'\n" "$SUCCESS_BASE"
