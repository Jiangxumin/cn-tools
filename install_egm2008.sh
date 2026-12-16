#!/usr/bin/env bash
#
# install_egm2008.sh
#
# 提前下载并安装 GeographicLib 大地水准面数据（默认 egm2008-1），
# 让 Autoware 的 geographiclib 角色在安装时直接跳过 SourceForge 下载。
#
# 默认安装路径: /usr/share/GeographicLib/geoids/egm2008-1.pgm
#
# 用法: ./install_egm2008.sh [--proxy URL | --no-proxy] [--from-file FILE] [--force] [--model NAME]

set -euo pipefail

MODEL="egm2008-1"
PARENT_DIR="/usr/share/GeographicLib"
GEOID_DIR="${PARENT_DIR}/geoids"
WORK_ROOT="${TMPDIR:-/var/tmp}"
FORCE=0
NO_PROXY_MODE=0
PROXY_SET=0
PROXY=""
FROM_FILE=""
DOWNLOADER=""

info() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
用法: install_egm2008.sh [选项]

选项:
  --model NAME   要安装的模型，默认 egm2008-1
  --proxy URL    显式指定 HTTP 代理（默认读取 http_proxy/https_proxy 等环境变量）
  --no-proxy     不使用代理（同时清掉 aria2c 读取的代理环境变量）
  --from-file F  使用已下载的本地归档安装（支持 .tar.bz2 或 .zip，离线场景，不联网）
  --force        即使已安装也重新下载安装
  -h, --help     显示本帮助

示例:
  source ~/reset_env_http.sh
  ./install_egm2008.sh

  ./install_egm2008.sh --proxy http://192.168.22.86:7897
  ./install_egm2008.sh --no-proxy

  # 离线：在网络好的机器下载后拷过来（.tar.bz2 或 .zip 均可）
  ./install_egm2008.sh --from-file ./egm2008-1.tar.bz2
  ./install_egm2008.sh --from-file ./egm2008-1.zip

  # 直连 SourceForge 镜像测试
  ./install_egm2008.sh --no-proxy
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --model)
            [[ $# -ge 2 ]] || die "--model 需要一个参数"
            MODEL="$2"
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
        --from-file)
            [[ $# -ge 2 ]] || die "--from-file 需要一个参数"
            FROM_FILE="$2"
            shift 2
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
            die "未知参数: $1（使用 --help 查看用法）"
            ;;
    esac
done

[[ "$MODEL" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "模型名不合法: $MODEL"
DEST_FILE="${GEOID_DIR}/${MODEL}.pgm"

if [[ $PROXY_SET -eq 0 ]]; then
    PROXY="${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}"
fi
if [[ -n "$PROXY" && "$PROXY" != *"://"* ]]; then
    PROXY="http://$PROXY"
fi
if [[ $NO_PROXY_MODE -eq 1 ]]; then
    info "已指定 --no-proxy，不使用代理"
elif [[ -n "$PROXY" ]]; then
    info "使用代理: $PROXY"
else
    info "未检测到代理（可先 source ~/reset_env_http.sh，或使用 --proxy）"
fi

verify_pgm() {
    local f="$1" magic
    [[ -s "$f" ]] || return 1
    magic="$(head -c 2 -- "$f" 2>/dev/null || true)"
    [[ "$magic" == "P5" ]]
}

check_free_mb() {
    local path="$1" need_mb="$2" avail_kb=""
    avail_kb="$(df -Pk "$path" 2>/dev/null | awk 'NR==2 {print $4}')" || true
    if [[ -n "$avail_kb" ]] && (( avail_kb < need_mb * 1024 )); then
        die "$path 可用空间不足：需要约 ${need_mb} MB，当前约 $((avail_kb / 1024)) MB"
    fi
}

download_aria2() {
    local url="$1"
    local -a args=(
        -x 16 -s 16 -k 1M
        --allow-overwrite=true
        --auto-file-renaming=false
        --connect-timeout=20
        --timeout=30
        --max-tries=2
        --retry-wait=2
        --lowest-speed-limit=102400
        --console-log-level=warn
        -d "$WORK_DIR"
        -o "${MODEL}.tar.bz2"
    )
    if [[ -n "$PROXY" ]]; then
        args+=(--all-proxy="$PROXY")
    fi
    # aria2c 自己会读取 http_proxy/all_proxy 等环境变量；
    # --no-proxy 或显式 --proxy 时必须清掉，避免继续使用失效代理。
    if [[ -n "$PROXY" || $NO_PROXY_MODE -eq 1 ]]; then
        env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
            -u all_proxy -u ALL_PROXY -u no_proxy -u NO_PROXY \
            aria2c "${args[@]}" "$url"
    else
        aria2c "${args[@]}" "$url"
    fi
}

download_curl() {
    local url="$1"
    local -a args=(
        --fail
        --location
        --retry 2
        --retry-delay 2
        --connect-timeout 20
        --speed-time 30
        --speed-limit 102400
        --continue-at -
        -o "$ARCHIVE"
    )
    if [[ -n "$PROXY" ]]; then
        args+=(--proxy "$PROXY")
    elif [[ $NO_PROXY_MODE -eq 1 ]]; then
        args+=(--noproxy '*')
    fi
    curl "${args[@]}" "$url"
}

download_wget() {
    local url="$1"
    local -a envcmd=(env)
    if [[ -n "$PROXY" ]]; then
        envcmd+=("http_proxy=$PROXY" "https_proxy=$PROXY" "HTTP_PROXY=$PROXY" "HTTPS_PROXY=$PROXY")
    else
        envcmd+=(-u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY)
    fi
    "${envcmd[@]}" wget --tries=2 --timeout=30 -O "$ARCHIVE" "$url"
}

download() {
    case "$DOWNLOADER" in
        aria2c) download_aria2 "$1" ;;
        curl)   download_curl "$1" ;;
        wget)   download_wget "$1" ;;
        *)      die "内部错误: 未知下载工具 $DOWNLOADER" ;;
    esac
}

detect_archive_kind() {
    local archive="$1" sig
    sig="$(head -c 2 -- "$archive" 2>/dev/null || true)"
    case "$sig" in
        PK) printf 'zip' ;;
        BZ) printf 'tar.bz2' ;;
        *)  return 1 ;;
    esac
}

validate_archive() {
    local archive="$1" kind="$2"

    [[ -s "$archive" ]] || return 1

    # 生成文件清单，去掉可能存在的 "./" 前缀
    case "$kind" in
        tar.bz2)
            # 校验 bzip2/tar 完整性
            if ! tar -tjf "$archive" 2>/dev/null | sed 's|^\./||' > "$LISTING"; then
                return 1
            fi
            ;;
        zip)
            command -v unzip >/dev/null 2>&1 || { warn "校验 zip 需要 unzip，请先安装: sudo apt-get install -y unzip"; return 1; }
            if ! unzip -Z1 "$archive" 2>/dev/null | sed 's|^\./||' > "$LISTING"; then
                return 1
            fi
            ;;
        *)
            return 1
            ;;
    esac
    [[ -s "$LISTING" ]] || return 1

    # 拒绝绝对路径和路径穿越
    if grep -Eq '(^|/)\.\.(/|$)' "$LISTING"; then
        warn "归档包含路径穿越条目，拒绝使用"
        return 1
    fi
    if grep -Eq '^/' "$LISTING"; then
        warn "归档包含绝对路径条目，拒绝使用"
        return 1
    fi

    # 归档里必须有目标 pgm（可能在 geoids/ 下，也可能在根目录）
    if ! grep -qx "geoids/${MODEL}.pgm" "$LISTING" && \
       ! grep -qx "${MODEL}.pgm" "$LISTING"; then
        warn "归档中找不到 ${MODEL}.pgm"
        return 1
    fi
    return 0
}

extract_archive() {
    local archive="$1" kind="$2" target

    if grep -qx "geoids/${MODEL}.pgm" "$LISTING"; then
        target="$PARENT_DIR"
    else
        target="$GEOID_DIR"
    fi

    info "解压到 $target"
    "${SUDO[@]}" mkdir -p -- "$target" || return 1
    case "$kind" in
        tar.bz2)
            "${SUDO[@]}" tar --no-same-owner --no-same-permissions \
                -xjf "$archive" -C "$target" || return 1
            ;;
        zip)
            "${SUDO[@]}" unzip -o -q "$archive" -d "$target" || return 1
            ;;
        *)
            return 1
            ;;
    esac
}

# ---- 已安装检查（避免无意义的 sudo 提示） ----
if [[ $FORCE -eq 0 && -s "$DEST_FILE" ]] && verify_pgm "$DEST_FILE"; then
    info "已安装: $DEST_FILE ($(du -h "$DEST_FILE" | cut -f1))"
    info "如需强制重装，请加 --force"
    exit 0
fi
if [[ $FORCE -eq 0 && -s "$DEST_FILE" ]]; then
    warn "现有文件不是有效的二进制 PGM，将重新安装"
fi

# ---- sudo 预检 ----
if [[ $EUID -eq 0 ]]; then
    SUDO=()
    warn "以 root 运行：请确认代理变量已传入（例如 sudo -E），否则下载会走直连"
else
    command -v sudo >/dev/null 2>&1 || die "需要 sudo 才能写入 $PARENT_DIR"
    SUDO=(sudo)
    info "安装到 $PARENT_DIR 需要 sudo 权限"
    sudo -v || die "sudo 验证失败"
fi

# ---- 空间需求与目标路径 ----
case "$MODEL" in
    egm2008-1)   NEED_WORK_MB=300; NEED_DEST_MB=600 ;;
    egm2008-2_5) NEED_WORK_MB=100; NEED_DEST_MB=150 ;;
    *)           NEED_WORK_MB=100; NEED_DEST_MB=100 ;;
esac
DEST_CHECK_PATH="/usr/share"
if [[ -d "$PARENT_DIR" ]]; then
    DEST_CHECK_PATH="$PARENT_DIR"
fi

# ---- 离线：直接使用本地归档 ----
if [[ -n "$FROM_FILE" ]]; then
    [[ -f "$FROM_FILE" ]] || die "文件不存在: $FROM_FILE"
    info "使用本地归档: $FROM_FILE"
    check_free_mb "$DEST_CHECK_PATH" "$NEED_DEST_MB"
    mkdir -p "$WORK_ROOT" 2>/dev/null || true
    WORK_DIR="$(mktemp -d "${WORK_ROOT}/${MODEL}.XXXXXX")" \
        || die "无法创建临时目录: $WORK_ROOT"
    cleanup() { rm -rf -- "$WORK_DIR"; }
    trap cleanup EXIT
    ARCHIVE="$FROM_FILE"
    LISTING="$WORK_DIR/listing.txt"

    ARCHIVE_KIND="$(detect_archive_kind "$ARCHIVE")" \
        || die "不支持的归档格式（仅支持 .tar.bz2 或 .zip）: $FROM_FILE"
    info "归档格式: $ARCHIVE_KIND"
    validate_archive "$ARCHIVE" "$ARCHIVE_KIND" || die "本地归档校验失败: $FROM_FILE"
    extract_archive "$ARCHIVE" "$ARCHIVE_KIND" || die "解压失败: $FROM_FILE"
    verify_pgm "$DEST_FILE" || die "安装结果校验失败: $DEST_FILE"

    info "安装成功: $DEST_FILE"
    ls -lh "$DEST_FILE" || true
    if [[ "$MODEL" == "egm2008-1" ]]; then
        info "Autoware 的 geographiclib 角色会检测到该文件并跳过下载。"
    fi
    exit 0
fi

# ---- 选择下载工具 ----
if command -v aria2c >/dev/null 2>&1; then
    DOWNLOADER=aria2c
elif command -v curl >/dev/null 2>&1; then
    DOWNLOADER=curl
    info "提示: 安装 aria2 可多线程加速: sudo apt-get install -y aria2"
elif command -v wget >/dev/null 2>&1; then
    DOWNLOADER=wget
    info "提示: 安装 aria2 可多线程加速: sudo apt-get install -y aria2"
else
    die "需要 aria2c、curl 或 wget 之一"
fi
info "下载工具: $DOWNLOADER"

# ---- 工作目录 ----
mkdir -p "$WORK_ROOT" 2>/dev/null || true
WORK_DIR="$(mktemp -d "${WORK_ROOT}/${MODEL}.XXXXXX")" \
    || die "无法创建临时目录: $WORK_ROOT"
cleanup() { rm -rf -- "$WORK_DIR"; }
trap cleanup EXIT

ARCHIVE="$WORK_DIR/${MODEL}.tar.bz2"
LISTING="$WORK_DIR/listing.txt"

check_free_mb "$WORK_DIR" "$NEED_WORK_MB"
check_free_mb "$DEST_CHECK_PATH" "$NEED_DEST_MB"

MIRRORS=(
    "https://downloads.sourceforge.net/project/geographiclib/geoids-distrib/${MODEL}.tar.bz2?use_mirror=autoselect"
    "https://jaist.dl.sourceforge.net/project/geographiclib/geoids-distrib/${MODEL}.tar.bz2?viasf=1"
    "https://nchc.dl.sourceforge.net/project/geographiclib/geoids-distrib/${MODEL}.tar.bz2?viasf=1"
    "https://master.dl.sourceforge.net/project/geographiclib/geoids-distrib/${MODEL}.tar.bz2?viasf=1"
)

ok=0
for url in "${MIRRORS[@]}"; do
    info "尝试镜像: $url"
    rm -f "$ARCHIVE" "$ARCHIVE.aria2"

    if ! download "$url"; then
        warn "下载失败，换下一个镜像"
        continue
    fi
    if ! ARCHIVE_KIND="$(detect_archive_kind "$ARCHIVE")"; then
        warn "下载的归档格式无法识别，换下一个镜像"
        continue
    fi
    if ! validate_archive "$ARCHIVE" "$ARCHIVE_KIND"; then
        warn "归档校验失败，换下一个镜像"
        continue
    fi
    if ! extract_archive "$ARCHIVE" "$ARCHIVE_KIND"; then
        warn "解压失败，换下一个镜像"
        continue
    fi
    if ! verify_pgm "$DEST_FILE"; then
        warn "安装结果校验失败: $DEST_FILE"
        continue
    fi

    ok=1
    break
done

if [[ $ok -ne 1 ]]; then
    die "所有镜像都失败了。请检查网络/代理（可试 --proxy URL 或 --no-proxy），或下载 ${MODEL}.tar.bz2 后用 --from-file 安装"
fi

info "安装成功: $DEST_FILE"
ls -lh "$DEST_FILE" || true
if [[ "$MODEL" == "egm2008-1" ]]; then
    info "Autoware 的 geographiclib 角色会检测到该文件并跳过下载。"
fi
