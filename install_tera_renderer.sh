#!/usr/bin/env bash
#
# install_tera_renderer.sh
#
# 下载并安装 acados 的 tera renderer（t_renderer）二进制。
# 默认安装到 /opt/acados/bin/t_renderer，供 acados 的模板代码生成使用。
#
# 特点：
#   - 按 uname -m 自动选择 linux-arm64 / linux-amd64 资产
#   - 依次尝试国内 GitHub 加速前缀，全部失败时可 --from-file 离线安装
#   - --proxy / --no-proxy 控制下载代理
#   - --sha256 可选校验；已安装且架构匹配时跳过（--force 强制重装）
#
# 用法: ./install_tera_renderer.sh [选项]
#
set -euo pipefail

VERSION="v0.2.0"
ARCH=""
DEST="/opt/acados/bin/t_renderer"
URL=""
BASE=""
FROM_FILE=""
SHA256=""
PROXY=""
PROXY_SET=0
NO_PROXY_MODE=0
FORCE=0
DOWNLOADER=""
WORK_DIR=""

# 与 git_insteadof_cn.bash / prepare_dev_env_cn.bash 使用同一组加速前缀。
BASES=(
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
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
    cat <<'EOF'
用法: install_tera_renderer.sh [选项]

下载并安装 acados tera renderer（t_renderer）到 /opt/acados/bin/t_renderer。

选项:
  --version VER   版本，默认 v0.2.0
  --arch ARCH     arm64|amd64，默认按 uname -m 自动判断
  --dest PATH     安装路径，默认 /opt/acados/bin/t_renderer
  --url URL       直接指定下载 URL（跳加速前缀列表）
  --base URL      使用指定加速前缀，例如 https://ghfast.top/https://github.com/
  --from-file F   用已下载的本地文件安装（离线场景，不联网）
  --sha256 HEX    可选：校验下载文件的 SHA256
  --proxy URL     指定 HTTP(S) 代理（默认继承 http_proxy/https_proxy）
  --no-proxy      不使用代理
  --force         目标已存在也重新安装
  -h, --help      显示本帮助

示例:
  ./install_tera_renderer.sh
  ./install_tera_renderer.sh --proxy http://192.168.22.86:7897
  ./install_tera_renderer.sh --no-proxy
  ./install_tera_renderer.sh --base https://ghfast.top/https://github.com/
  ./install_tera_renderer.sh --from-file ~/t_renderer-v0.2.0-linux-arm64
  ./install_tera_renderer.sh --sha256 <64位十六进制>

说明:
  - 默认安装路径与 acados role 的 Download tera renderer 任务一致；
    该任务 force: no，检测到文件存在就会跳过下载。
  - 所有加速前缀都失败时，在网络好的机器下载
    t_renderer-<version>-linux-arm64，再拷到本机用 --from-file 安装。
EOF
}

# ---- 参数解析 ----
while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            [[ $# -ge 2 ]] || die "--version 需要一个参数"
            VERSION="$2"
            shift 2
            ;;
        --arch)
            [[ $# -ge 2 ]] || die "--arch 需要一个参数"
            ARCH="$2"
            shift 2
            ;;
        --dest)
            [[ $# -ge 2 ]] || die "--dest 需要一个参数"
            DEST="$2"
            shift 2
            ;;
        --url)
            [[ $# -ge 2 ]] || die "--url 需要一个参数"
            URL="$2"
            shift 2
            ;;
        --base)
            [[ $# -ge 2 ]] || die "--base 需要一个参数"
            BASE="$2"
            shift 2
            ;;
        --from-file)
            [[ $# -ge 2 ]] || die "--from-file 需要一个参数"
            FROM_FILE="$2"
            shift 2
            ;;
        --sha256)
            [[ $# -ge 2 ]] || die "--sha256 需要一个参数"
            SHA256="$2"
            shift 2
            ;;
        --proxy)
            [[ $# -ge 2 ]] || die "--proxy 需要一个参数"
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
        --force)
            FORCE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "未知参数: $1（--help 查看用法）"
            ;;
    esac
done

[[ -n "$DEST" ]] || die "--dest 不能为空"
VERSION="${VERSION#v}"
VERSION="v$VERSION"
[[ "$VERSION" =~ ^v[0-9A-Za-z._-]+$ ]] || die "版本号不合法: $VERSION"

if [[ -z "$ARCH" ]]; then
    case "$(uname -m)" in
        aarch64|arm64) ARCH="arm64" ;;
        x86_64|amd64)  ARCH="amd64" ;;
        *) die "不支持的架构: $(uname -m)（可用 --arch arm64|amd64 指定）" ;;
    esac
fi
case "$ARCH" in
    arm64|amd64) ;;
    *) die "非法架构: $ARCH（可选 arm64|amd64）" ;;
esac

if [[ -n "$BASE" ]]; then
    BASE="${BASE%/}/"
fi

ASSET="t_renderer-${VERSION}-linux-${ARCH}"
ASSET_PATH="acados/tera_renderer/releases/download/${VERSION}/${ASSET}"
DIRECT_URL="https://github.com/${ASSET_PATH}"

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

# ---- 校验与安装 ----
verify_binary() {
    local f="$1" desc
    [[ -s "$f" ]] || return 1
    if ! have file; then
        warn "缺少 file 命令，跳过 ELF 类型校验"
        return 0
    fi
    desc="$(file -b "$f" 2>/dev/null || true)"
    if [[ "$desc" != *ELF* ]]; then
        warn "不是 ELF 文件: $desc"
        return 1
    fi
    case "$ARCH" in
        arm64)
            [[ "$desc" == *aarch64* ]] || { warn "不是 aarch64 二进制: $desc"; return 1; }
            ;;
        amd64)
            [[ "$desc" == *x86-64* ]] || { warn "不是 x86-64 二进制: $desc"; return 1; }
            ;;
    esac
    return 0
}

verify_sha256() {
    local f="$1" actual
    [[ -n "$SHA256" ]] || return 0
    have sha256sum || die "需要 sha256sum 才能校验 --sha256"
    actual="$(sha256sum "$f" | awk '{print $1}')"
    if [[ "${actual,,}" != "${SHA256,,}" ]]; then
        die "SHA256 不匹配: 实际 $actual，期望 $SHA256"
    fi
    info "SHA256 校验通过"
}

# 已安装且是当前架构的有效 ELF 时直接退出（除非 --force）。
if [[ $FORCE -eq 0 && -x "$DEST" ]]; then
    if verify_binary "$DEST" >/dev/null 2>&1; then
        info "已安装: $DEST"
        file -b "$DEST" 2>/dev/null | sed 's/^/       /' || true
        info "如需强制重装，请加 --force"
        exit 0
    fi
    warn "现有 $DEST 不是当前架构的有效 ELF，将重新安装"
fi

cleanup() {
    if [[ -n "$WORK_DIR" ]]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

if [[ -n "$FROM_FILE" ]]; then
    [[ -f "$FROM_FILE" ]] || die "文件不存在: $FROM_FILE"
    verify_binary "$FROM_FILE" || die "本地文件校验失败: $FROM_FILE"
    verify_sha256 "$FROM_FILE"
    SRC="$FROM_FILE"
    info "使用本地文件: $FROM_FILE"
else
    if have aria2c; then
        DOWNLOADER="aria2c"
    elif have curl; then
        DOWNLOADER="curl"
    elif have wget; then
        DOWNLOADER="wget"
    else
        die "需要 aria2c、curl 或 wget 之一（离线场景可用 --from-file）"
    fi
    info "下载工具: $DOWNLOADER"

    WORK_DIR="$(mktemp -d "${TMPDIR:-/var/tmp}/t_renderer.XXXXXX")" \
        || die "无法创建临时目录"
    TMP_FILE="$WORK_DIR/$ASSET"

    download_curl() {
        "${NET_ENV[@]}" curl -fL --retry 2 --connect-timeout 20 --max-time 300 \
            -o "$TMP_FILE" "$1"
    }
    download_wget() {
        "${NET_ENV[@]}" wget --tries=2 --timeout=30 -O "$TMP_FILE" "$1"
    }
    download_aria2() {
        local -a args=(
            -x 8 -s 8
            --allow-overwrite=true
            --auto-file-renaming=false
            --connect-timeout=20
            --timeout=30
            --max-tries=2
            --console-log-level=warn
            -d "$WORK_DIR"
            -o "$ASSET"
        )
        if [[ -n "$PROXY" ]]; then
            args+=(--all-proxy="$PROXY")
        fi
        "${NET_ENV[@]}" aria2c "${args[@]}" "$1"
    }
    download() {
        case "$DOWNLOADER" in
            aria2c) download_aria2 "$1" ;;
            curl)   download_curl "$1" ;;
            wget)   download_wget "$1" ;;
            *)      die "内部错误: 未知下载工具 $DOWNLOADER" ;;
        esac
    }

    CANDIDATES=()
    if [[ -n "$URL" ]]; then
        CANDIDATES+=("$URL")
    elif [[ -n "$BASE" ]]; then
        CANDIDATES+=("${BASE}${ASSET_PATH}")
    else
        for b in "${BASES[@]}"; do
            CANDIDATES+=("${b}${ASSET_PATH}")
        done
        CANDIDATES+=("$DIRECT_URL")
    fi

    found=0
    for candidate in "${CANDIDATES[@]}"; do
        info "尝试下载: $candidate"
        rm -f "$TMP_FILE"
        if download "$candidate" && verify_binary "$TMP_FILE"; then
            verify_sha256 "$TMP_FILE"
            found=1
            break
        fi
        warn "下载或校验失败，换下一个源"
    done
    if [[ $found -ne 1 ]]; then
        die "所有下载源都失败了。请在网络好的机器下载 $ASSET 后，用 --from-file 安装"
    fi
    SRC="$TMP_FILE"
fi

# ---- 安装 ----
if [[ $EUID -eq 0 ]]; then
    SUDO=()
else
    have sudo || die "需要 sudo 才能写入 $DEST"
    SUDO=(sudo)
    sudo -v || die "sudo 验证失败"
fi

info "安装到 $DEST"
"${SUDO[@]}" install -d -m 0755 "$(dirname "$DEST")"
"${SUDO[@]}" install -m 0755 "$SRC" "$DEST"
verify_binary "$DEST" || die "安装后校验失败: $DEST"

info "安装成功: $DEST"
file -b "$DEST" 2>/dev/null | sed 's/^/       /' || true
info "acados role 的 Download tera renderer 任务检测到该文件后会跳过下载。"
