#!/usr/bin/env bash
# deckpilot — Linux 一键安装脚本
# 流程：前置依赖检查 → 收集模型接入配置 → 获取源码 → 构建 → claude CLI → 写配置 → install.env → 启动
# 不安装 Python / Node.js；缺失时只报错并指向 docs/linux-prerequisites.md
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DECKPILOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DOC_LINUX_PREREQ="$DECKPILOT_DIR/docs/linux-prerequisites.md"
DECKPILOT_SH="$SCRIPT_DIR/deckpilot.sh"

DEFAULT_INSTALL_DIR="$HOME/wzxorg"
DEFAULT_CLAUDE_WEBUI_REPO="https://github.com/wzxorg/claude-webui.git"
DEFAULT_DECKIDE_REPO="https://github.com/wzxorg/deckide-zh.git"

# 推荐的 DeepSeek 接入配置（wzxorg 确认的默认值；API Key 需用户自备）
DEEPSEEK_BASE_URL="https://api.deepseek.com/anthropic"
DEEPSEEK_MODEL="deepseek-flash[1m]"
DEEPSEEK_OPUS_MODEL="deepseek-v4-pro[1m]"
DEEPSEEK_SONNET_MODEL="deepseek-flash[1m]"
DEEPSEEK_HAIKU_MODEL="deepseek-flash[1m]"
DEEPSEEK_EFFORT="max"

if [ -t 1 ]; then
  C_BLUE=$'\033[1;34m'; C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_RESET=$'\033[0m'
else
  C_BLUE=; C_YELLOW=; C_RED=; C_RESET=
fi
info() { printf '%s[deckpilot]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
warn() { printf '%s[deckpilot 警告]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()  { printf '%s[deckpilot 错误]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()  { err "$*"; exit 1; }

usage() {
  cat <<'EOF'
deckpilot Linux 一键安装脚本

用法：
  ./linux/install.sh [选项]

选项：
  --install-dir <目录>         安装目录（默认 ~/wzxorg；放 claude-webui/、deckide-zh/、.venv/、logs/）
  --claude-webui-dir <目录>    使用本地已有的 claude-webui 检出（不克隆/不拉取）
  --deckide-dir <目录>         使用本地已有的 deckide-zh 检出（不克隆/不拉取）
  --claude-webui-repo <URL>    claude-webui 源码仓库（默认 https://github.com/wzxorg/claude-webui.git）
  --deckide-repo <URL>         deckide-zh 源码仓库（默认 https://github.com/wzxorg/deckide-zh.git）
  --python <可执行文件>        指定 Python（≥3.11）解释器（默认自动探测 python3 / python3.13 / python3.12 / python3.11）
  --api-base-url <URL>         模型 API 端点（ANTHROPIC_BASE_URL）
  --api-key <KEY>              模型 API Key（ANTHROPIC_AUTH_TOKEN）
  --model <名称>               默认模型（ANTHROPIC_MODEL）
  --opus-model <名称>          Opus 档模型映射（ANTHROPIC_DEFAULT_OPUS_MODEL）
  --sonnet-model <名称>        Sonnet 档模型映射（ANTHROPIC_DEFAULT_SONNET_MODEL）
  --haiku-model <名称>         Haiku 档模型映射（ANTHROPIC_DEFAULT_HAIKU_MODEL）
  --effort <级别>              推理强度（CLAUDE_CODE_EFFORT_LEVEL，如 max）
  --deepseek                   一键填入推荐的 DeepSeek 接入配置（端点 + 模型映射 + effort；API Key 仍需另给）
  --token <TOKEN>              claude-webui 访问令牌（字母/数字/._~-，不能为 auto）；
                               不传则交互询问；新建时回车=随机生成，覆盖时回车=沿用旧值
  --systemd                    安装并启用 systemd --user 服务（开机/登录自启）；否则用 nohup + pid 文件
  --skip-claude-cli            未检测到 claude CLI 时不自动安装（已安装则照常使用）
  --no-start                   安装完成后不启动服务
  -h, --help                   显示本帮助

说明：
  - 模型接入项（--api-base-url / --api-key / --model / --*-model / --effort）不传时：
    交互模式逐项提问（回车 = 用默认：有旧配置沿用旧值，否则用推荐 DeepSeek 值；
    + = 用推荐值；- = 留空；其它输入 = 自定义值）；非交互模式未传的字段沿用旧配置
  - 推荐 DeepSeek 值：端点 https://api.deepseek.com/anthropic；ANTHROPIC_MODEL=deepseek-flash[1m]；
    OPUS=deepseek-v4-pro[1m]；SONNET / HAIKU=deepseek-flash[1m]；CLAUDE_CODE_EFFORT_LEVEL=max
  - 本脚本不会安装 Python / Node.js；缺少依赖时只报错并指向 docs/linux-prerequisites.md
  - claude-webui 配置写入 ~/.claude_web_server/config.toml；文件已存在时先备份，再按需覆盖/保留
  - 重复运行本脚本 = 更新源码并重新构建；已有配置与 token 默认保留
EOF
}

# ---------- 参数解析 ----------
INSTALL_DIR="$DEFAULT_INSTALL_DIR"
CLAUDE_WEBUI_DIR_ARG=""
DECKIDE_DIR_ARG=""
CLAUDE_WEBUI_REPO="$DEFAULT_CLAUDE_WEBUI_REPO"
DECKIDE_REPO="$DEFAULT_DECKIDE_REPO"
PYTHON_ARG=""
API_BASE_URL=""
API_KEY=""
MODEL=""
OPUS_MODEL=""
SONNET_MODEL=""
HAIKU_MODEL=""
EFFORT=""
TOKEN_ARG=""
ARG_API_BASE_URL_SET=0
ARG_API_KEY_SET=0
ARG_MODEL_SET=0
ARG_OPUS_MODEL_SET=0
ARG_SONNET_MODEL_SET=0
ARG_HAIKU_MODEL_SET=0
ARG_EFFORT_SET=0
ARG_TOKEN_SET=0
DEEPSEEK_PRESET=0
USE_SYSTEMD=0
SKIP_CLAUDE_CLI=0
NO_START=0

need_arg() { [ $# -ge 2 ] && [ -n "$2" ] || die "选项 $1 需要一个非空参数"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --install-dir)       need_arg "$@"; INSTALL_DIR="$2"; shift 2 ;;
    --claude-webui-dir)  need_arg "$@"; CLAUDE_WEBUI_DIR_ARG="$2"; shift 2 ;;
    --deckide-dir)       need_arg "$@"; DECKIDE_DIR_ARG="$2"; shift 2 ;;
    --claude-webui-repo) need_arg "$@"; CLAUDE_WEBUI_REPO="$2"; shift 2 ;;
    --deckide-repo)      need_arg "$@"; DECKIDE_REPO="$2"; shift 2 ;;
    --python)            need_arg "$@"; PYTHON_ARG="$2"; shift 2 ;;
    --api-base-url)      need_arg "$@"; API_BASE_URL="$2"; ARG_API_BASE_URL_SET=1; shift 2 ;;
    --api-key)           need_arg "$@"; API_KEY="$2"; ARG_API_KEY_SET=1; shift 2 ;;
    --model)             need_arg "$@"; MODEL="$2"; ARG_MODEL_SET=1; shift 2 ;;
    --opus-model)        need_arg "$@"; OPUS_MODEL="$2"; ARG_OPUS_MODEL_SET=1; shift 2 ;;
    --sonnet-model)      need_arg "$@"; SONNET_MODEL="$2"; ARG_SONNET_MODEL_SET=1; shift 2 ;;
    --haiku-model)       need_arg "$@"; HAIKU_MODEL="$2"; ARG_HAIKU_MODEL_SET=1; shift 2 ;;
    --effort)            need_arg "$@"; EFFORT="$2"; ARG_EFFORT_SET=1; shift 2 ;;
    --deepseek)          DEEPSEEK_PRESET=1; shift ;;
    --token)             need_arg "$@"; TOKEN_ARG="$2"; ARG_TOKEN_SET=1; shift 2 ;;
    --systemd)           USE_SYSTEMD=1; shift ;;
    --skip-claude-cli)   SKIP_CLAUDE_CLI=1; shift ;;
    --no-start)          NO_START=1; shift ;;
    -h|--help)           usage; exit 0 ;;
    *) die "未知选项：$1（--help 查看用法）" ;;
  esac
done

# --deepseek：把未显式指定的接入字段填入推荐 DeepSeek 值（视同已传参）
if [ "$DEEPSEEK_PRESET" = 1 ]; then
  if [ "$ARG_API_BASE_URL_SET" = 0 ]; then API_BASE_URL="$DEEPSEEK_BASE_URL"; ARG_API_BASE_URL_SET=1; fi
  if [ "$ARG_MODEL_SET" = 0 ]; then MODEL="$DEEPSEEK_MODEL"; ARG_MODEL_SET=1; fi
  if [ "$ARG_OPUS_MODEL_SET" = 0 ]; then OPUS_MODEL="$DEEPSEEK_OPUS_MODEL"; ARG_OPUS_MODEL_SET=1; fi
  if [ "$ARG_SONNET_MODEL_SET" = 0 ]; then SONNET_MODEL="$DEEPSEEK_SONNET_MODEL"; ARG_SONNET_MODEL_SET=1; fi
  if [ "$ARG_HAIKU_MODEL_SET" = 0 ]; then HAIKU_MODEL="$DEEPSEEK_HAIKU_MODEL"; ARG_HAIKU_MODEL_SET=1; fi
  if [ "$ARG_EFFORT_SET" = 0 ]; then EFFORT="$DEEPSEEK_EFFORT"; ARG_EFFORT_SET=1; fi
fi

# ---------- 工具函数 ----------
abspath() { ( cd "$1" 2>/dev/null && pwd ); }

toml_escape() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }

# 访问令牌校验：非空、URL 安全字符（字母/数字/._~-）、且不能是保留值 auto
valid_token() {
  case "$1" in
    ""|auto|AUTO) return 1 ;;
  esac
  case "$1" in
    *[!A-Za-z0-9._~-]*) return 1 ;;
  esac
  return 0
}

if [ "$ARG_TOKEN_SET" = 1 ] && ! valid_token "$TOKEN_ARG"; then
  die "--token 只能包含字母、数字和 . _ ~ -，且不能为空或 auto"
fi

# ---------- 前置依赖检查（只检查，不安装） ----------
check_prereqs() {
  local problems=()

  if ! command -v git >/dev/null 2>&1; then
    problems+=("git — 未安装（Ubuntu/Debian: sudo apt-get install -y git）")
  fi
  if ! command -v curl >/dev/null 2>&1; then
    problems+=("curl — 未安装（Ubuntu/Debian: sudo apt-get install -y curl）")
  fi
  if ! command -v make >/dev/null 2>&1 || ! command -v g++ >/dev/null 2>&1; then
    problems+=("构建工具 — 缺少 make / g++（deckide-zh 依赖的 node-pty 原生模块需要本地编译；Ubuntu/Debian: sudo apt-get install -y build-essential）")
  fi

  PYTHON_BIN=""
  if [ -n "$PYTHON_ARG" ]; then
    if command -v "$PYTHON_ARG" >/dev/null 2>&1 \
      && "$PYTHON_ARG" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
      PYTHON_BIN="$(command -v "$PYTHON_ARG")"
    fi
    if [ -z "$PYTHON_BIN" ]; then
      problems+=("--python $PYTHON_ARG 不可用或版本 < 3.11")
    fi
  else
    local cand
    for cand in python3 python3.13 python3.12 python3.11; do
      if command -v "$cand" >/dev/null 2>&1 \
        && "$cand" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
        PYTHON_BIN="$(command -v "$cand")"
        break
      fi
    done
    if [ -z "$PYTHON_BIN" ]; then
      local cur="未找到 python3"
      if command -v python3 >/dev/null 2>&1; then
        cur="当前 python3 为 $(python3 -V 2>&1)"
      fi
      problems+=("Python ≥ 3.11 — $cur（Ubuntu 22.04 需按教程用 deadsnakes PPA 安装 python3.11）")
    fi
  fi
  if [ -n "$PYTHON_BIN" ]; then
    if ! "$PYTHON_BIN" -c 'import venv, ensurepip' 2>/dev/null; then
      problems+=("Python venv 模块 — $PYTHON_BIN 无法创建虚拟环境（缺少 venv/ensurepip；Ubuntu/Debian: sudo apt-get install -y python3-venv 或 python3.11-venv）")
    fi
  fi

  NODE_BIN=""
  NPM_BIN=""
  if ! command -v node >/dev/null 2>&1; then
    problems+=("Node.js ≥ 22.13 — 未安装")
  elif ! node -e 'const v=process.versions.node.split(".").map(Number); process.exit((v[0]>22||(v[0]===22&&v[1]>=13))?0:1)' 2>/dev/null; then
    problems+=("Node.js ≥ 22.13 — 当前为 $(node -v 2>/dev/null || echo 未知版本)（deckide-zh 依赖内置 node:sqlite）")
  else
    NODE_BIN="$(command -v node)"
  fi
  if ! command -v npm >/dev/null 2>&1; then
    problems+=("npm — 未安装（通常随 Node.js 一起安装）")
  else
    NPM_BIN="$(command -v npm)"
  fi

  if [ "${#problems[@]}" -gt 0 ]; then
    err "前置依赖检查未通过："
    local p
    for p in "${problems[@]}"; do
      printf '    - %s\n' "$p" >&2
    done
    printf '\n请先按教程安装：%s\n本脚本不会自动安装 Python / Node.js。\n' "$DOC_LINUX_PREREQ" >&2
    exit 1
  fi

  info "前置依赖检查通过：$("$PYTHON_BIN" -V 2>&1) / node $(node -v) / git $(git --version | awk '{print $3}')"
}

# ---------- 配置文件状态（保留 / 覆盖 / 新建） ----------
read_config_token() {
  [ -f "$CONFIG_FILE" ] || return 0
  sed -n 's/^[[:space:]]*token[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$CONFIG_FILE" | head -n 1
}

read_config_env() {  # $1 = 环境变量名
  [ -f "$CONFIG_FILE" ] || return 0
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$CONFIG_FILE" | head -n 1
}

any_config_arg_set() {
  [ "$ARG_API_BASE_URL_SET" = 1 ] || [ "$ARG_API_KEY_SET" = 1 ] || [ "$ARG_TOKEN_SET" = 1 ] \
    || [ "$ARG_MODEL_SET" = 1 ] || [ "$ARG_OPUS_MODEL_SET" = 1 ] || [ "$ARG_SONNET_MODEL_SET" = 1 ] \
    || [ "$ARG_HAIKU_MODEL_SET" = 1 ] || [ "$ARG_EFFORT_SET" = 1 ]
}

init_config_state() {
  OLD_TOKEN=""
  OLD_BASE_URL=""
  OLD_AUTH_TOKEN=""
  OLD_MODEL=""
  OLD_OPUS_MODEL=""
  OLD_SONNET_MODEL=""
  OLD_HAIKU_MODEL=""
  OLD_EFFORT=""
  if [ -f "$CONFIG_FILE" ]; then
    OLD_TOKEN="$(read_config_token || true)"
    OLD_BASE_URL="$(read_config_env ANTHROPIC_BASE_URL || true)"
    OLD_AUTH_TOKEN="$(read_config_env ANTHROPIC_AUTH_TOKEN || true)"
    OLD_MODEL="$(read_config_env ANTHROPIC_MODEL || true)"
    OLD_OPUS_MODEL="$(read_config_env ANTHROPIC_DEFAULT_OPUS_MODEL || true)"
    OLD_SONNET_MODEL="$(read_config_env ANTHROPIC_DEFAULT_SONNET_MODEL || true)"
    OLD_HAIKU_MODEL="$(read_config_env ANTHROPIC_DEFAULT_HAIKU_MODEL || true)"
    OLD_EFFORT="$(read_config_env CLAUDE_CODE_EFFORT_LEVEL || true)"
  fi

  if [ ! -f "$CONFIG_FILE" ]; then
    CONFIG_ACTION="create"
  elif any_config_arg_set; then
    CONFIG_ACTION="overwrite"
  elif [ -t 0 ]; then
    printf '\n检测到已有配置：%s\n' "$CONFIG_FILE"
    local ans=""
    read -r -p "是否重新生成该配置？（覆盖前自动备份；选 N 则保留现有配置）[y/N] " ans || true
    case "$ans" in
      y|Y|yes|YES) CONFIG_ACTION="overwrite" ;;
      *) CONFIG_ACTION="keep" ;;
    esac
  else
    CONFIG_ACTION="keep"
  fi
}

# 交互提示一个模型接入字段：结果写到 REPLY
#   回车 → 有旧值则沿用旧值，否则用推荐值；+ → 用推荐值；- → 留空；其它 → 自定义值
prompt_model_field() {
  local var="$1" label="$2" rec="$3" old="$4" hint ans
  if [ -n "$old" ]; then
    hint="回车沿用现有值：$old；+ 用推荐值：$rec；- 清空；或直接输入自定义值"
  else
    hint="回车用推荐值：$rec；- 留空；或直接输入自定义值"
  fi
  read -r -p "  $label $var（$hint）: " ans || true
  case "$ans" in
    "")  if [ -n "$old" ]; then REPLY="$old"; else REPLY="$rec"; fi ;;
    "+") REPLY="$rec" ;;
    "-") REPLY="" ;;
    *)   REPLY="$ans" ;;
  esac
}

collect_model_settings() {
  local REPLY=""

  if [ -t 0 ]; then
    if [ "$ARG_API_BASE_URL_SET" = 0 ]; then
      prompt_model_field ANTHROPIC_BASE_URL "模型 API 端点" "$DEEPSEEK_BASE_URL" "$OLD_BASE_URL"
      API_BASE_URL="$REPLY"
    fi
    if [ "$ARG_API_KEY_SET" = 0 ]; then
      local hint="输入不回显；回车留空（之后可手工编辑配置）"
      if [ -n "$OLD_AUTH_TOKEN" ]; then hint="输入不回显；回车沿用现有值；- 清空"; fi
      read -r -s -p "  模型 API Key ANTHROPIC_AUTH_TOKEN（$hint）: " API_KEY || true
      printf '\n'
      case "$API_KEY" in
        "") if [ -n "$OLD_AUTH_TOKEN" ]; then API_KEY="$OLD_AUTH_TOKEN"; fi ;;
        "-") API_KEY="" ;;
      esac
    fi
    if [ "$ARG_MODEL_SET" = 0 ]; then
      prompt_model_field ANTHROPIC_MODEL "默认模型" "$DEEPSEEK_MODEL" "$OLD_MODEL"
      MODEL="$REPLY"
    fi
    if [ "$ARG_OPUS_MODEL_SET" = 0 ]; then
      prompt_model_field ANTHROPIC_DEFAULT_OPUS_MODEL "Opus 档模型映射" "$DEEPSEEK_OPUS_MODEL" "$OLD_OPUS_MODEL"
      OPUS_MODEL="$REPLY"
    fi
    if [ "$ARG_SONNET_MODEL_SET" = 0 ]; then
      prompt_model_field ANTHROPIC_DEFAULT_SONNET_MODEL "Sonnet 档模型映射" "$DEEPSEEK_SONNET_MODEL" "$OLD_SONNET_MODEL"
      SONNET_MODEL="$REPLY"
    fi
    if [ "$ARG_HAIKU_MODEL_SET" = 0 ]; then
      prompt_model_field ANTHROPIC_DEFAULT_HAIKU_MODEL "Haiku 档模型映射" "$DEEPSEEK_HAIKU_MODEL" "$OLD_HAIKU_MODEL"
      HAIKU_MODEL="$REPLY"
    fi
    if [ "$ARG_EFFORT_SET" = 0 ]; then
      prompt_model_field CLAUDE_CODE_EFFORT_LEVEL "推理强度" "$DEEPSEEK_EFFORT" "$OLD_EFFORT"
      EFFORT="$REPLY"
    fi
  else
    # 非交互：未传参数的字段沿用旧配置（新建时旧值为空）
    if [ "$ARG_API_BASE_URL_SET" = 0 ]; then API_BASE_URL="$OLD_BASE_URL"; fi
    if [ "$ARG_API_KEY_SET" = 0 ]; then API_KEY="$OLD_AUTH_TOKEN"; fi
    if [ "$ARG_MODEL_SET" = 0 ]; then MODEL="$OLD_MODEL"; fi
    if [ "$ARG_OPUS_MODEL_SET" = 0 ]; then OPUS_MODEL="$OLD_OPUS_MODEL"; fi
    if [ "$ARG_SONNET_MODEL_SET" = 0 ]; then SONNET_MODEL="$OLD_SONNET_MODEL"; fi
    if [ "$ARG_HAIKU_MODEL_SET" = 0 ]; then HAIKU_MODEL="$OLD_HAIKU_MODEL"; fi
    if [ "$ARG_EFFORT_SET" = 0 ]; then EFFORT="$OLD_EFFORT"; fi
    if [ "$ARG_API_BASE_URL_SET" = 0 ] && [ "$ARG_API_KEY_SET" = 0 ] && [ "$ARG_MODEL_SET" = 0 ] \
      && [ "$ARG_OPUS_MODEL_SET" = 0 ] && [ "$ARG_SONNET_MODEL_SET" = 0 ] && [ "$ARG_HAIKU_MODEL_SET" = 0 ] \
      && [ "$ARG_EFFORT_SET" = 0 ]; then
      if [ "$CONFIG_ACTION" = "overwrite" ]; then
        info "未提供模型接入配置：模型接入项沿用现有配置中的值"
      else
        info "未提供模型接入配置：配置中保留占位注释，之后可直接编辑 $CONFIG_FILE（或加 --deepseek 用推荐 DeepSeek 配置，缺 API Key）"
      fi
    fi
  fi
}

collect_token_setting() {
  # 交互询问 claude-webui 访问令牌：回车 = 沿用旧值（新建时随机生成）；直接输入 = 自定义令牌
  if [ ! -t 0 ] || [ "$ARG_TOKEN_SET" = 1 ]; then
    return 0
  fi
  local hint ans
  if [ -n "$OLD_TOKEN" ] && [ "$OLD_TOKEN" != "auto" ]; then
    hint="回车沿用现有值；或直接输入自定义令牌（字母/数字/._~-）"
  else
    hint="回车随机生成；或直接输入自定义令牌（字母/数字/._~-）"
  fi
  while true; do
    read -r -s -p "  claude-webui 访问令牌 server.token（$hint）: " ans || true
    printf '\n'
    if [ -z "$ans" ]; then
      return 0
    fi
    if valid_token "$ans"; then
      TOKEN_ARG="$ans"
      ARG_TOKEN_SET=1
      return 0
    fi
    warn "令牌只能包含字母、数字和 . _ ~ -，且不能是 auto；请重新输入（或直接回车用默认）"
  done
}

# ---------- 源码获取 ----------
resolve_source() {
  # $1=名称  $2=本地目录参数(可空)  $3=仓库 URL  $4=默认目标目录  $5=校验标记文件
  local name="$1" dir_arg="$2" repo="$3" target="$4" marker="$5" abs
  if [ -n "$dir_arg" ]; then
    [ -d "$dir_arg" ] || die "$name 本地目录不存在：$dir_arg"
    abs="$(abspath "$dir_arg")" || die "无法访问目录：$dir_arg"
    [ -e "$abs/$marker" ] || die "$name 本地目录看起来不是源码检出（缺少 $marker）：$abs"
    SOURCE_DIR="$abs"
    info "$name：使用本地目录 $SOURCE_DIR"
    return 0
  fi
  if [ -d "$target" ]; then
    if [ -d "$target/.git" ]; then
      info "$name：更新已有检出（git pull --ff-only）…"
      if ! git -C "$target" pull --ff-only; then
        warn "$name：更新失败（网络不可用？），继续使用现有代码"
      fi
    else
      die "目录已存在但不是 git 仓库：$target（请移走该目录，或用对应 --*-dir 参数指定本地检出处）"
    fi
  else
    info "$name：克隆 $repo → $target"
    git clone "$repo" "$target" || die "$name 克隆失败：$repo"
  fi
  SOURCE_DIR="$target"
}

# ---------- 构建 ----------
build_all() {
  info "准备 Python 虚拟环境：$VENV_DIR"
  if [ ! -x "$VENV_DIR/bin/python" ]; then
    "$PYTHON_BIN" -m venv "$VENV_DIR" || die "创建虚拟环境失败：$VENV_DIR"
  fi

  info "安装 claude-webui（pip install -e）…"
  "$VENV_DIR/bin/python" -m pip install --disable-pip-version-check -e "$CLAUDE_WEBUI_DIR" \
    || die "claude-webui 安装失败（pip install -e）"

  info "构建 claude-webui 前端（npm ci && npm run build）…"
  ( cd "$CLAUDE_WEBUI_DIR/webui" && "$NPM_BIN" ci --no-audit --no-fund && "$NPM_BIN" run build ) \
    || die "claude-webui 前端构建失败"

  info "构建 deckide-zh（npm ci && npm run build）…"
  ( cd "$DECKIDE_DIR" && "$NPM_BIN" ci --no-audit --no-fund && "$NPM_BIN" run build ) \
    || die "deckide-zh 构建失败"

  info "构建完成"
}

# ---------- claude CLI ----------
install_claude_cli() {
  CLAUDE_BIN="$(command -v claude || true)"
  if [ -n "$CLAUDE_BIN" ]; then
    info "claude CLI：$CLAUDE_BIN"
    return 0
  fi
  if [ "$SKIP_CLAUDE_CLI" = 1 ]; then
    warn "已跳过 claude CLI 检查/安装（--skip-claude-cli）；创建会话前请自行安装：npm install -g @anthropic-ai/claude-code"
    return 0
  fi

  local do_install=1
  if [ -t 0 ]; then
    local ans=""
    read -r -p "未检测到 claude CLI，是否执行 npm install -g @anthropic-ai/claude-code 安装？[Y/n] " ans || true
    case "$ans" in
      n|N|no|NO) do_install=0 ;;
    esac
  fi
  if [ "$do_install" = 0 ]; then
    warn "已跳过 claude CLI 安装；创建会话前请自行安装：npm install -g @anthropic-ai/claude-code"
    return 0
  fi

  info "安装 claude CLI：npm install -g @anthropic-ai/claude-code …"
  if "$NPM_BIN" install -g --no-audit --no-fund @anthropic-ai/claude-code; then
    CLAUDE_BIN="$(command -v claude || true)"
    if [ -z "$CLAUDE_BIN" ]; then
      local pbin
      pbin="$("$NPM_BIN" prefix -g 2>/dev/null || true)/bin"
      if [ -x "$pbin/claude" ]; then
        CLAUDE_BIN="$pbin/claude"
        info "claude CLI 安装完成：$CLAUDE_BIN（该目录不在当前 PATH 中，启动脚本/服务会显式使用它）"
      else
        warn "npm 安装命令成功，但未找到 claude 可执行文件；请检查 npm 全局目录"
      fi
    else
      info "claude CLI 安装完成：$CLAUDE_BIN"
    fi
  else
    warn "claude CLI 安装失败。常见原因：npm 全局目录不可写（EACCES）。"
    warn "处理办法：npm config set prefix \"\$HOME/.local\"，把 \$HOME/.local/bin 加入 PATH 后重跑本脚本；或改用 nvm 管理的 Node。"
    warn "（继续完成其余安装；claude CLI 补齐前 claude-webui 无法创建会话）"
  fi
}

# ---------- 写 ~/.claude_web_server/config.toml ----------
write_config() {
  mkdir -p "$(dirname "$CONFIG_FILE")"

  if [ "$CONFIG_ACTION" = "keep" ]; then
    TOKEN="$OLD_TOKEN"
    if [ "$OLD_TOKEN" = "auto" ]; then
      TOKEN=""
      warn "保留现有配置：token = \"auto\"（每次启动随机）；带 token 的访问地址请查看启动日志"
    elif [ -z "$OLD_TOKEN" ]; then
      warn "保留现有配置，但未能从中读取 server.token；访问地址请在 $CONFIG_FILE 中查看"
    else
      info "保留现有配置：$CONFIG_FILE"
    fi
    return 0
  fi

  # token 取值优先级：--token > 旧配置里的 token（非 auto）> 随机生成
  if [ "$ARG_TOKEN_SET" = 1 ]; then
    TOKEN="$TOKEN_ARG"
  elif [ -n "$OLD_TOKEN" ] && [ "$OLD_TOKEN" != "auto" ]; then
    TOKEN="$OLD_TOKEN"
  else
    TOKEN="$("$PYTHON_BIN" -c 'import secrets; print(secrets.token_urlsafe(24))')"
  fi

  # 模型接入字段（端点 / Key / 模型名映射 / 推理强度）已在 collect_model_settings 中定稿
  if [ -f "$CONFIG_FILE" ]; then
    local bak="$CONFIG_FILE.bak-$(date +%Y%m%d-%H%M%S)"
    cp -p "$CONFIG_FILE" "$bak"
    info "已备份原配置：$bak"
  fi

  {
    printf '# 由 deckpilot linux/install.sh 生成（%s）\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf '# 手工修改后执行 linux/deckpilot.sh restart 生效\n\n'
    printf '[server]\n'
    printf 'host = "0.0.0.0"      # 监听全部网卡：局域网/VPN 内多设备访问（安全由网络环境负责）\n'
    printf 'port = 8880           # 固定：deckide-zh 内嵌 claude-webui 的地址写死 8880，请勿修改\n'
    printf 'token = "%s"\n' "$(toml_escape "$TOKEN")"
    printf '\n# 注入给 claude 子进程（模型 API 端点 / 密钥等）；日志中脱敏\n'
    printf '[claude.env]\n'
    if [ -n "$API_BASE_URL" ]; then
      printf 'ANTHROPIC_BASE_URL = "%s"\n' "$(toml_escape "$API_BASE_URL")"
    fi
    if [ -n "$API_KEY" ]; then
      printf 'ANTHROPIC_AUTH_TOKEN = "%s"\n' "$(toml_escape "$API_KEY")"
    fi
    if [ -n "$MODEL" ]; then
      printf 'ANTHROPIC_MODEL = "%s"\n' "$(toml_escape "$MODEL")"
    fi
    if [ -n "$OPUS_MODEL" ]; then
      printf 'ANTHROPIC_DEFAULT_OPUS_MODEL = "%s"\n' "$(toml_escape "$OPUS_MODEL")"
    fi
    if [ -n "$SONNET_MODEL" ]; then
      printf 'ANTHROPIC_DEFAULT_SONNET_MODEL = "%s"\n' "$(toml_escape "$SONNET_MODEL")"
    fi
    if [ -n "$HAIKU_MODEL" ]; then
      printf 'ANTHROPIC_DEFAULT_HAIKU_MODEL = "%s"\n' "$(toml_escape "$HAIKU_MODEL")"
    fi
    if [ -n "$EFFORT" ]; then
      printf 'CLAUDE_CODE_EFFORT_LEVEL = "%s"\n' "$(toml_escape "$EFFORT")"
    fi
    if [ -z "$API_BASE_URL" ] && [ -z "$API_KEY" ]; then
      printf '# 未填写模型 API 端点 / Key：可取消注释并填写\n'
      printf '# ANTHROPIC_BASE_URL = "%s"\n' "$DEEPSEEK_BASE_URL"
      printf '# ANTHROPIC_AUTH_TOKEN = "sk-..."\n'
    fi
    if [ -z "$MODEL" ] && [ -z "$OPUS_MODEL" ] && [ -z "$SONNET_MODEL" ] && [ -z "$HAIKU_MODEL" ] && [ -z "$EFFORT" ]; then
      printf '# 未填写模型名称映射：可取消注释并按需填写（下面是 deckpilot 推荐的 DeepSeek 示例）\n'
      printf '# ANTHROPIC_MODEL = "%s"\n' "$DEEPSEEK_MODEL"
      printf '# ANTHROPIC_DEFAULT_OPUS_MODEL = "%s"\n' "$DEEPSEEK_OPUS_MODEL"
      printf '# ANTHROPIC_DEFAULT_SONNET_MODEL = "%s"\n' "$DEEPSEEK_SONNET_MODEL"
      printf '# ANTHROPIC_DEFAULT_HAIKU_MODEL = "%s"\n' "$DEEPSEEK_HAIKU_MODEL"
      printf '# CLAUDE_CODE_EFFORT_LEVEL = "%s"\n' "$DEEPSEEK_EFFORT"
    fi
  } > "$CONFIG_FILE"
  chmod 600 "$CONFIG_FILE"

  if [ "$CONFIG_ACTION" = "overwrite" ]; then
    info "已覆盖配置：$CONFIG_FILE（原文件已备份）"
  else
    info "已写入配置：$CONFIG_FILE"
  fi
}

# ---------- 运行模式（nohup / systemd）与 install.env ----------
setup_mode() {
  local old_mode=""
  if [ -f "$INSTALL_DIR/install.env" ]; then
    old_mode="$(sed -n 's/^PROCESS_MODE=//p' "$INSTALL_DIR/install.env" | head -n 1 | tr -d "'\"")"
  fi

  PROCESS_MODE="nohup"
  if [ "$USE_SYSTEMD" = 1 ]; then
    if bash "$DECKPILOT_SH" _systemd-available; then
      PROCESS_MODE="systemd"
    else
      warn "systemd --user 不可用（无 user bus？），回退到 nohup 模式"
    fi
  fi

  mkdir -p "$INSTALL_DIR/logs" "$INSTALL_DIR/pids"
  {
    printf '# 由 deckpilot linux/install.sh 生成；linux/deckpilot.sh 读取\n'
    printf 'INSTALL_DIR=%q\n' "$INSTALL_DIR"
    printf 'CLAUDE_WEBUI_DIR=%q\n' "$CLAUDE_WEBUI_DIR"
    printf 'DECKIDE_DIR=%q\n' "$DECKIDE_DIR"
    printf 'VENV_DIR=%q\n' "$VENV_DIR"
    printf 'PYTHON_BIN=%q\n' "$PYTHON_BIN"
    printf 'NODE_BIN=%q\n' "$NODE_BIN"
    printf 'CLAUDE_BIN=%q\n' "${CLAUDE_BIN:-}"
    printf 'TOKEN=%q\n' "${TOKEN:-}"
    printf 'PROCESS_MODE=%q\n' "$PROCESS_MODE"
  } > "$INSTALL_DIR/install.env"

  # 运行模式切换时清理旧模式
  if [ "$old_mode" = "systemd" ] && [ "$PROCESS_MODE" != "systemd" ]; then
    bash "$DECKPILOT_SH" --install-dir "$INSTALL_DIR" _systemd-remove || true
  fi
  if [ "$PROCESS_MODE" = "systemd" ]; then
    bash "$DECKPILOT_SH" --install-dir "$INSTALL_DIR" _systemd-install || die "安装 systemd 用户服务失败"
  fi
}

# ---------- 启动与汇总 ----------
maybe_start() {
  START_RESULT="未启动"
  local do_start=1
  if [ "$NO_START" = 1 ]; then
    do_start=0
  elif [ -t 0 ]; then
    local ans=""
    read -r -p "现在启动服务？[Y/n] " ans || true
    case "$ans" in
      n|N|no|NO) do_start=0 ;;
    esac
  fi
  if [ "$do_start" = 1 ]; then
    # restart：未运行时等价于 start；已在运行（例如重跑安装更新代码）时重启以加载新构建
    if bash "$DECKPILOT_SH" --install-dir "$INSTALL_DIR" restart; then
      START_RESULT="已启动"
    else
      START_RESULT="启动未完全成功（用 deckpilot.sh status / logs 排查）"
    fi
  else
    info "已跳过启动。之后可运行：bash $DECKPILOT_SH start"
  fi
}

print_summary() {
  local mode_extra=""
  if [ "$PROCESS_MODE" = "systemd" ]; then
    mode_extra="（deckpilot-claude-webui.service + deckpilot-deckide.service）"
  fi
  printf '\n'
  info "安装完成"
  printf '  安装目录 : %s\n' "$INSTALL_DIR"
  printf '  配置文件 : %s\n' "$CONFIG_FILE"
  printf '  运行模式 : %s%s\n' "$PROCESS_MODE" "$mode_extra"
  printf '  服务状态 : %s\n' "$START_RESULT"
  printf '  管理命令 : bash %s start | stop | restart | status | logs | uninstall\n' "$DECKPILOT_SH"
}

main() {
  if [ "$(id -u)" = "0" ]; then
    warn "正在以 root 身份运行：deckpilot 按普通用户设计（用户目录配置、systemd --user），建议换普通用户运行"
  fi

  check_prereqs

  mkdir -p "$INSTALL_DIR" || die "无法创建安装目录：$INSTALL_DIR"
  INSTALL_DIR="$(cd "$INSTALL_DIR" && pwd)"
  CONFIG_FILE="$HOME/.claude_web_server/config.toml"
  VENV_DIR="$INSTALL_DIR/.venv"

  init_config_state
  if [ "$CONFIG_ACTION" != "keep" ]; then
    collect_model_settings
    collect_token_setting
  fi

  resolve_source "claude-webui" "$CLAUDE_WEBUI_DIR_ARG" "$CLAUDE_WEBUI_REPO" "$INSTALL_DIR/claude-webui" "pyproject.toml"
  CLAUDE_WEBUI_DIR="$SOURCE_DIR"
  resolve_source "deckide-zh" "$DECKIDE_DIR_ARG" "$DECKIDE_REPO" "$INSTALL_DIR/deckide-zh" "package.json"
  DECKIDE_DIR="$SOURCE_DIR"

  build_all
  install_claude_cli
  write_config
  setup_mode
  maybe_start
  print_summary
}

main "$@"
