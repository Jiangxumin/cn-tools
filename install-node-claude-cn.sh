#!/usr/bin/env bash
#
# install-node-claude.sh
#
# 一键安装脚本（仅 Linux，支持 x86_64 / arm64）：
#   1. 清除代理环境变量（直连国内镜像）
#   2. 从国内镜像下载“最新 Node.js LTS”，安装到 $HOME/opt/node-<ver>-linux-<arch>
#      并创建 $HOME/opt/node -> node-<ver>-linux-<arch> 软链接
#   3. 使用国内 npm 源，全局安装 claude-code
#
# 用法: ./install-node-claude.sh [选项]
#   -h, --help               显示帮助
#   -V, --node-version VER   指定 Node 版本（如 26.15.0 或 v26.15.0），默认取镜像上最新 LTS
#       --opt-dir DIR        安装根目录（默认 $HOME/opt）
#       --mirror URL         Node 镜像地址（默认 https://cdn.npmmirror.com/binaries/node）
#       --registry URL       npm 源（默认 https://registry.npmmirror.com）
#       --keep-proxy         不清除代理环境变量
#       --no-path            不修改 shell 配置文件（默认会幂等写入 PATH）
#       --skip-checksum      跳过 sha256 校验
#
# 亦可通过环境变量设置: NODE_VERSION / OPT_DIR / NODE_MIRROR / NPM_REGISTRY
#
set -euo pipefail

# ----------------------------------------------------------------------------
# 默认配置（环境变量可覆盖，命令行参数优先级最高）
# ----------------------------------------------------------------------------
NODE_MIRROR="${NODE_MIRROR:-https://cdn.npmmirror.com/binaries/node}"
NPM_REGISTRY="${NPM_REGISTRY:-https://registry.npmmirror.com}"
OPT_DIR="${OPT_DIR:-$HOME/opt}"
CLAUDE_PKG="${CLAUDE_PKG:-@anthropic-ai/claude-code}"
NODE_VERSION="${NODE_VERSION:-}"

KEEP_PROXY=0
ADD_PATH=1
VERIFY_CHECKSUM=1

# ----------------------------------------------------------------------------
# 日志 / 错误处理
# ----------------------------------------------------------------------------
if [ -t 1 ]; then
  C_RESET=$'\033[0m'; C_INFO=$'\033[36m'; C_OK=$'\033[32m'
  C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_BOLD=$'\033[1m'
else
  C_RESET=''; C_INFO=''; C_OK=''; C_WARN=''; C_ERR=''; C_BOLD=''
fi

info() { printf '%s[信息]%s %s\n' "$C_INFO" "$C_RESET" "$*"; }
ok()   { printf '%s[完成]%s %s\n' "$C_OK"   "$C_RESET" "$*"; }
warn() { printf '%s[警告]%s %s\n' "$C_WARN" "$C_RESET" "$*" >&2; }
err()  { printf '%s[错误]%s %s\n' "$C_ERR"  "$C_RESET" "$*" >&2; }
die()  { err "$*"; exit 1; }
step() { printf '\n%s==> %s%s\n' "$C_BOLD" "$*" "$C_RESET"; }

TMP_DIR=""
cleanup() { [ -n "$TMP_DIR" ] && rm -rf "$TMP_DIR"; }
trap cleanup EXIT

usage() {
  # 打印文件开头的注释块（直到第一行非注释）
  awk 'NR==1 {next} /^#/ {sub(/^# ?/, ""); print; next} {exit}' "$0"
  exit 0
}

# ----------------------------------------------------------------------------
# 参数解析
# ----------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)        usage ;;
    -V|--node-version) [ $# -ge 2 ] || die "$1 需要参数"; NODE_VERSION="$2"; shift 2 ;;
    --opt-dir)        [ $# -ge 2 ] || die "$1 需要参数"; OPT_DIR="$2"; shift 2 ;;
    --mirror)         [ $# -ge 2 ] || die "$1 需要参数"; NODE_MIRROR="$2"; shift 2 ;;
    --registry)       [ $# -ge 2 ] || die "$1 需要参数"; NPM_REGISTRY="$2"; shift 2 ;;
    --keep-proxy)     KEEP_PROXY=1; shift ;;
    --no-path)        ADD_PATH=0; shift ;;
    --skip-checksum)  VERIFY_CHECKSUM=0; shift ;;
    *) die "未知参数: $1（使用 --help 查看帮助）" ;;
  esac
done

NODE_MIRROR="${NODE_MIRROR%/}"
NPM_REGISTRY="${NPM_REGISTRY%/}"
OPT_DIR="${OPT_DIR%/}"

# ----------------------------------------------------------------------------
# 步骤 0：环境检查
# ----------------------------------------------------------------------------
step "步骤 0/4：检查运行环境"

case "$(uname -s)" in
  Linux) ;;
  *) die "本脚本仅支持 Linux，当前系统: $(uname -s)" ;;
esac

case "$(uname -m)" in
  x86_64|amd64)          NODE_ARCH="x64"   ;;
  aarch64|arm64|arm64v8) NODE_ARCH="arm64" ;;
  *) die "不支持的 CPU 架构: $(uname -m)（仅支持 x86_64 / arm64）" ;;
esac
NODE_PLATFORM="linux-${NODE_ARCH}"

need_cmd() { command -v "$1" >/dev/null 2>&1 || die "缺少必要命令: $1"; }
need_cmd curl
need_cmd tar
need_cmd uname
if ! command -v sha256sum >/dev/null 2>&1 \
   && ! command -v shasum >/dev/null 2>&1 \
   && ! command -v openssl >/dev/null 2>&1; then
  VERIFY_CHECKSUM=0
  warn "未找到 sha256sum/shasum/openssl，将跳过校验"
fi

# 优先用 xz（体积更小），没有则退回 gz
if command -v xz >/dev/null 2>&1; then
  ARCHIVE_EXT="tar.xz"; TAR_FLAG="-J"
else
  ARCHIVE_EXT="tar.gz"; TAR_FLAG="-z"
  warn "未找到 xz，改用 .tar.gz 压缩包"
fi

info "系统架构 : Linux ${NODE_ARCH}"
info "安装目录 : ${OPT_DIR}"
info "Node 镜像: ${NODE_MIRROR}"
info "npm 源   : ${NPM_REGISTRY}"

# ----------------------------------------------------------------------------
# 步骤 1：清除代理环境变量
# ----------------------------------------------------------------------------
step "步骤 1/4：清除代理环境变量"

if [ "$KEEP_PROXY" -eq 1 ]; then
  warn "已指定 --keep-proxy，保留现有代理设置（可能与国内直连冲突）"
else
  # 先展示，再清除，便于用户知道脚本改动了什么
  found=0
  for v in http_proxy https_proxy all_proxy ftp_proxy \
           HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY; do
    if [ -n "${!v:-}" ]; then
      info "清除 $v=${!v}"
      found=1
    fi
    unset "$v"
  done
  [ "$found" -eq 1 ] || info "未检测到代理环境变量，无需清除"
fi

# curl 统一走 --noproxy '*'，防止 ~/.curlrc 再次注入代理；
# npm 侧则显式清空 proxy 配置并指定 registry。
CURL_OPTS=(--noproxy '*' --fail --location --silent --show-error
           --connect-timeout 20 --retry 3 --retry-delay 2)
if [ -t 2 ]; then CURL_OPTS+=(--progress-bar); fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/install-node-claude.XXXXXX")"

# ----------------------------------------------------------------------------
# 步骤 2：确定版本并下载 Node.js LTS
# ----------------------------------------------------------------------------
step "步骤 2/4：确定 Node.js LTS 版本"

if [ -n "$NODE_VERSION" ]; then
  NODE_VER="${NODE_VERSION#v}"
  info "使用指定版本: v${NODE_VER}"
else
  INDEX_FILE="$TMP_DIR/index.json"
  curl "${CURL_OPTS[@]}" --output "$INDEX_FILE" "${NODE_MIRROR}/index.json" \
    || die "下载版本索引失败: ${NODE_MIRROR}/index.json"

  # index.json 每行一个版本对象；"lts":"<代号>" 表示 LTS，"lts":false 表示非 LTS。
  # 只取形如 vX.Y.Z 的正式版，按语义版本排序取最大值。
  NODE_VER="$(
    grep -F '"lts":"' "$INDEX_FILE" \
      | grep -o '"version":"v[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*"' \
      | sed 's/.*:"v//; s/"$//' \
      | sort -V \
      | tail -n 1
  )"
  [ -n "$NODE_VER" ] || die "无法从镜像索引中解析出最新 LTS 版本"
  info "镜像上最新 LTS: v${NODE_VER}"
fi

ARCHIVE_NAME="node-v${NODE_VER}-${NODE_PLATFORM}.${ARCHIVE_EXT}"
ARCHIVE_URL="${NODE_MIRROR}/v${NODE_VER}/${ARCHIVE_NAME}"
DEST_DIR="${OPT_DIR}/node-v${NODE_VER}-${NODE_PLATFORM}"

step "步骤 3/4：下载并安装 Node.js 到 ${OPT_DIR}"

mkdir -p "$OPT_DIR"

if [ -x "${DEST_DIR}/bin/node" ]; then
  ok "已存在 ${DEST_DIR}，跳过下载"
else
  ARCHIVE_FILE="${TMP_DIR}/${ARCHIVE_NAME}"
  info "下载: ${ARCHIVE_URL}"
  curl "${CURL_OPTS[@]}" --output "$ARCHIVE_FILE" "$ARCHIVE_URL" \
    || die "下载失败: ${ARCHIVE_URL}"

  # ---- sha256 校验 ----
  if [ "$VERIFY_CHECKSUM" -eq 1 ]; then
    info "校验 sha256 ..."
    if curl "${CURL_OPTS[@]}" --output "${TMP_DIR}/SHASUMS256.txt" \
         "${NODE_MIRROR}/v${NODE_VER}/SHASUMS256.txt" 2>/dev/null; then
      expected="$(awk -v f="$ARCHIVE_NAME" '$2==f {print $1; exit}' "${TMP_DIR}/SHASUMS256.txt")"
      if [ -n "$expected" ]; then
        if command -v sha256sum >/dev/null 2>&1; then
          actual="$(sha256sum "$ARCHIVE_FILE" | awk '{print $1}')"
        elif command -v shasum >/dev/null 2>&1; then
          actual="$(shasum -a 256 "$ARCHIVE_FILE" | awk '{print $1}')"
        else
          actual="$(openssl dgst -sha256 "$ARCHIVE_FILE" | awk '{print $NF}')"
        fi
        if [ "$expected" = "$actual" ]; then
          ok "sha256 校验通过"
        else
          die "sha256 校验失败（期望 ${expected}，实际 ${actual}），请重试或检查镜像"
        fi
      else
        warn "SHASUMS256.txt 中未找到 ${ARCHIVE_NAME}，跳过校验"
      fi
    else
      warn "无法下载 SHASUMS256.txt，跳过校验"
    fi
  fi

  # ---- 在临时目录解压后原子移动，避免半成品目录 ----
  STAGING="$(mktemp -d "${OPT_DIR}/.staging.XXXXXX")"
  info "解压 ..."
  tar "${TAR_FLAG}" -xf "$ARCHIVE_FILE" -C "$STAGING" \
    || { rm -rf "$STAGING"; die "解压失败"; }

  EXTRACTED="${STAGING}/node-v${NODE_VER}-${NODE_PLATFORM}"
  [ -x "${EXTRACTED}/bin/node" ] \
    || { rm -rf "$STAGING"; die "解压结果异常，未找到 ${EXTRACTED}/bin/node"; }

  if [ -e "$DEST_DIR" ]; then
    BACKUP="${DEST_DIR}.bak.$(date +%Y%m%d%H%M%S)"
    warn "${DEST_DIR} 已存在但不完整，备份到 ${BACKUP}"
    mv "$DEST_DIR" "$BACKUP"
  fi

  mv "$EXTRACTED" "$DEST_DIR"
  rm -rf "$STAGING"
  ok "已安装到 ${DEST_DIR}"
fi

# ---- 建立相对软链接 $OPT_DIR/node -> node-v<ver>-linux-<arch> ----
LINK="${OPT_DIR}/node"
LINK_TARGET="node-v${NODE_VER}-${NODE_PLATFORM}"

if [ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$LINK_TARGET" ]; then
  ok "软链接已正确: ${LINK} -> ${LINK_TARGET}"
elif [ -L "$LINK" ]; then
  OLD_TARGET="$(readlink "$LINK")"
  ln -sfn "$LINK_TARGET" "$LINK"
  ok "更新软链接: ${LINK}: ${OLD_TARGET} -> ${LINK_TARGET}"
elif [ -e "$LINK" ]; then
  BACKUP="${LINK}.bak.$(date +%Y%m%d%H%M%S)"
  warn "${LINK} 是非软链接的已存在路径，备份到 ${BACKUP}"
  mv "$LINK" "$BACKUP"
  ln -s "$LINK_TARGET" "$LINK"
  ok "创建软链接: ${LINK} -> ${LINK_TARGET}"
else
  ln -s "$LINK_TARGET" "$LINK"
  ok "创建软链接: ${LINK} -> ${LINK_TARGET}"
fi

NODE_BIN_DIR="${OPT_DIR}/node/bin"
NODE_BIN="${NODE_BIN_DIR}/node"
NPM_BIN="${NODE_BIN_DIR}/npm"
# 用 node 显式执行 npm-cli.js，避免 npm 的 "#!/usr/bin/env node"
# 找到 PATH 上旧版本 node（新版 npm 对 node 版本有要求）。
NPM_CLI="${DEST_DIR}/lib/node_modules/npm/bin/npm-cli.js"

info "已安装 Node: $("$NODE_BIN" --version)  npm: $("$NODE_BIN" "$NPM_CLI" --version)"

# ----------------------------------------------------------------------------
# 步骤 4：使用国内源全局安装 claude-code
# ----------------------------------------------------------------------------
step "步骤 4/4：从 ${NPM_REGISTRY} 安装 ${CLAUDE_PKG}"

# 关键：bin/npm 的 shebang 是 "#!/usr/bin/env node"，会按 PATH 查找 node。
# 若系统里已有旧版 Node 在 PATH 上，直接用新目录的 npm 会跑在旧 node 下，
# 全局包会被装进旧版本的 prefix。因此必须把新 node 的 bin 放到 PATH 最前面，
# 并用 npm_config_prefix 显式锁定安装位置。
NPM_ENV=(
  "PATH=${NODE_BIN_DIR}:${PATH}"
  "npm_config_prefix=${DEST_DIR}"
  "npm_config_registry=${NPM_REGISTRY}"
  "npm_config_proxy="
  "npm_config_https_proxy="
)
npm_run() { env "${NPM_ENV[@]}" "$NPM_BIN" "$@"; }

info "npm 全局目录: $(npm_run root -g)"
info "安装 ${CLAUDE_PKG}@latest ..."
npm_run install -g --no-audit --no-fund "${CLAUDE_PKG}@latest" \
  || die "claude-code 安装失败，请检查网络或 npm 源"

CLAUDE_BIN="${NODE_BIN_DIR}/claude"

# 部分 npm 版本会拦截依赖的 postinstall（claude-code 靠它下载原生二进制），
# 若可执行文件缺失则显式补齐。
if [ ! -x "$CLAUDE_BIN" ]; then
  warn "未生成 ${CLAUDE_BIN}，尝试执行 postinstall ..."
  PKG_DIR="${DEST_DIR}/lib/node_modules/${CLAUDE_PKG}"
  if [ -f "${PKG_DIR}/install.cjs" ]; then
    ( cd "$PKG_DIR" && env "${NPM_ENV[@]}" "$NODE_BIN" install.cjs ) \
      || warn "postinstall 执行失败"
  fi
  npm_run rebuild -g "$CLAUDE_PKG" >/dev/null 2>&1 || true
fi
[ -x "$CLAUDE_BIN" ] || die "安装未生成可执行文件: ${CLAUDE_BIN}"

# ----------------------------------------------------------------------------
# PATH 写入（幂等，标记块）
# ----------------------------------------------------------------------------
if [ "$ADD_PATH" -eq 1 ]; then
  PATH_LINE="export PATH=\"${NODE_BIN_DIR}:\$PATH\""
  MARK_BEGIN="# >>> node-claude installer >>>"
  MARK_END="# <<< node-claude installer <<<"

  case ":${PATH}:" in
    *":${NODE_BIN_DIR}:"*) ALREADY_IN_PATH=1 ;;
    *) ALREADY_IN_PATH=0 ;;
  esac

  if [ "$ALREADY_IN_PATH" -eq 1 ]; then
    ok "PATH 中已包含 ${NODE_BIN_DIR}"
  else
    rc_files=()
    for rc in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
      [ -f "$rc" ] && rc_files+=("$rc")
    done
    # 一个都没有时，创建 ~/.profile
    if [ ${#rc_files[@]} -eq 0 ]; then
      : > "$HOME/.profile"
      rc_files=("$HOME/.profile")
    fi

    for rc in "${rc_files[@]}"; do
      if grep -qF "$MARK_BEGIN" "$rc" 2>/dev/null; then
        info "PATH 配置已存在于 ${rc}，跳过"
      else
        {
          printf '\n%s\n' "$MARK_BEGIN"
          printf '%s\n' "$PATH_LINE"
          printf '%s\n' "$MARK_END"
        } >> "$rc"
        ok "已向 ${rc} 写入 PATH"
      fi
    done
  fi
fi

# ----------------------------------------------------------------------------
# 最终验证（确认文件真实落地，而不只是命令退出码为 0）
# ----------------------------------------------------------------------------
step "验证安装结果"

NODE_VER_OUT="$("$NODE_BIN" --version)"
NPM_VER_OUT="$("$NODE_BIN" "$NPM_CLI" --version)"
CLAUDE_VER_OUT="$("$CLAUDE_BIN" --version 2>&1 | head -n 1 || true)"

PKG_JSON="${DEST_DIR}/lib/node_modules/@anthropic-ai/claude-code/package.json"
[ -f "$PKG_JSON" ] || die "claude-code 未安装到预期位置: ${PKG_JSON}"

printf '\n'
printf '  Node.js : %s\n' "$NODE_VER_OUT"
printf '  npm     : %s\n' "$NPM_VER_OUT"
printf '  Node 路径: %s\n' "$(readlink -f "$NODE_BIN")"
printf '  npm 全局 : %s\n' "$(env "${NPM_ENV[@]}" "$NODE_BIN" "$NPM_CLI" root -g)"
printf '  claude  : %s\n' "$CLAUDE_BIN"
printf '  version : %s\n' "${CLAUDE_VER_OUT:-未知}"
printf '  软链接  : %s -> %s\n' "$LINK" "$(readlink "$LINK")"
printf '\n'

ok "安装完成"

if [ "$ADD_PATH" -eq 1 ]; then
  case ":${PATH}:" in
    *":${NODE_BIN_DIR}:"*) ;;
    *) printf '请执行: %s\n' "source ~/.bashrc   # 或重新打开终端，使 PATH 生效" ;;
  esac
fi
printf '验证: %s\n' "${CLAUDE_BIN} --version"
