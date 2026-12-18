#!/usr/bin/env bash
# deckpilot — 服务启停管理（nohup 或 systemd --user，由 <安装目录>/install.env 决定）
set -euo pipefail

if [ -t 1 ]; then
  C_BLUE=$'\033[1;34m'; C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_RESET=$'\033[0m'
else
  C_BLUE=; C_YELLOW=; C_RED=; C_RESET=
fi
info() { printf '%s[deckpilot]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
warn() { printf '%s[deckpilot 警告]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()  { printf '%s[deckpilot 错误]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
die()  { err "$*"; exit 1; }

INSTALL_DIR="${DECKPILOT_INSTALL_DIR:-$HOME/wzxorg}"

usage() {
  cat <<'EOF'
用法：linux/deckpilot.sh [--install-dir <目录>] <命令>

命令：
  start                 启动 claude-webui 与 deckide-zh，等待就绪并打印访问地址
  stop                  停止两个服务
  restart               重启两个服务
  status                查看运行状态与访问地址
  logs [服务名]         跟踪日志（服务名：claude-webui | deckide；缺省看两个）
  uninstall [--purge-data] [--yes]
                        卸载清理：停服务、移除 systemd 单元、删除安装目录（源码 / .venv / logs 等）；
                        默认保留 ~/.claude_web_server 与 ~/.deckide 的配置和会话数据，
                        --purge-data 一并删除；非交互模式必须加 --yes 确认
  -h, --help            显示本帮助

说明：
  --install-dir 默认 ~/wzxorg（也可用环境变量 DECKPILOT_INSTALL_DIR 指定）
  运行模式（nohup 或 systemd --user）由 install.sh 写入 <安装目录>/install.env 决定
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --install-dir)
      [ $# -ge 2 ] && [ -n "$2" ] || die "选项 --install-dir 需要一个非空参数"
      INSTALL_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) die "未知选项：$1（--help 查看用法）" ;;
    *) break ;;
  esac
done

CMD="${1:-}"
if [ $# -gt 0 ]; then shift; fi

systemd_available() { command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; }

# 供 install.sh 调用：不依赖 install.env
if [ "$CMD" = "_systemd-available" ]; then
  systemd_available
  exit $?
fi

ENV_FILE="$INSTALL_DIR/install.env"
if [ ! -f "$ENV_FILE" ]; then
  die "未找到 $ENV_FILE；请先运行 linux/install.sh 安装"
fi
# shellcheck disable=SC1090
. "$ENV_FILE"

PROCESS_MODE="${PROCESS_MODE:-nohup}"
LOG_DIR="$INSTALL_DIR/logs"
PID_DIR="$INSTALL_DIR/pids"
mkdir -p "$LOG_DIR" "$PID_DIR"

CLAUDE_UNIT="deckpilot-claude-webui"
DECKIDE_UNIT="deckpilot-deckide"
UNIT_DIR="$HOME/.config/systemd/user"

# ---------- 通用工具 ----------
lan_ip() { hostname -I 2>/dev/null | awk '{print $1}'; }

build_path() {
  local dirs="" b d
  for b in "${CLAUDE_BIN:-}" "${NODE_BIN:-}"; do
    if [ -n "$b" ]; then
      d="$(dirname -- "$b")"
      case ":$dirs:" in
        *":$d:"*) ;;
        *) dirs="${dirs:+$dirs:}$d" ;;
      esac
    fi
  done
  if [ -n "$dirs" ]; then
    printf '%s:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' "$dirs"
  else
    printf '%s' '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
  fi
}

svc_healthy_claude() {
  if [ -n "${TOKEN:-}" ]; then
    curl -fsS -o /dev/null --max-time 2 -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:8880/api/health" 2>/dev/null
  else
    curl -fsS -o /dev/null --max-time 2 "http://127.0.0.1:8880/" 2>/dev/null
  fi
}

svc_healthy_deckide() {
  curl -fsS -o /dev/null --max-time 2 "http://127.0.0.1:8787/health" 2>/dev/null
}

wait_healthy() {
  local tries="${1:-60}" i c d
  c=0
  d=0
  for i in $(seq 1 "$tries"); do
    c=0
    d=0
    if svc_healthy_claude; then c=1; fi
    if svc_healthy_deckide; then d=1; fi
    if [ "$c" = 1 ] && [ "$d" = 1 ]; then
      return 0
    fi
    sleep 1
  done
  if [ "$c" != 1 ]; then warn "claude-webui（8880）未就绪（查看日志：bash $0 logs claude-webui）"; fi
  if [ "$d" != 1 ]; then warn "deckide-zh（8787）未就绪（查看日志：bash $0 logs deckide）"; fi
  return 1
}

print_urls() {
  local ip
  ip="$(lan_ip || true)"
  if [ -z "$ip" ]; then ip="<本机IP>"; fi
  printf '  deckide      : http://%s:8787/\n' "$ip"
  if [ -n "${TOKEN:-}" ]; then
    printf '  claude-webui : http://%s:8880/?token=%s\n' "$ip" "$TOKEN"
  else
    printf '  claude-webui : http://%s:8880/（token 为 auto 或未记录：请见配置或启动日志）\n' "$ip"
  fi
}

# ---------- nohup 模式 ----------
pid_of() { tr -dc '0-9' < "$1" 2>/dev/null || true; }

pid_alive() {
  local p
  [ -f "$1" ] || return 1
  p="$(pid_of "$1")"
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null
}

port_in_use() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    [ -n "$(ss -ltnH "sport = :$port" 2>/dev/null | head -n 1)" ]
  else
    ( exec 3<>"/dev/tcp/127.0.0.1/$port" ) 2>/dev/null
  fi
}

nohup_start() {
  local path
  path="$(build_path)"
  local cpid="$PID_DIR/claude-webui.pid" dpid="$PID_DIR/deckide.pid"

  if pid_alive "$cpid" || pid_alive "$dpid"; then
    info "服务已在运行（nohup 模式），跳过启动"
    return 0
  fi
  rm -f "$cpid" "$dpid"

  local busy=0
  if port_in_use 8880; then warn "端口 8880 已被其他进程占用"; busy=1; fi
  if port_in_use 8787; then warn "端口 8787 已被其他进程占用"; busy=1; fi
  if [ "$busy" = 1 ]; then return 1; fi

  info "启动 claude-webui（nohup）…"
  ( cd "$CLAUDE_WEBUI_DIR" && exec env PATH="$path" HOME="$HOME" "$VENV_DIR/bin/python" -m claude_web_server ) \
    >> "$LOG_DIR/claude-webui.log" 2>&1 < /dev/null &
  echo $! > "$cpid"

  info "启动 deckide-zh（nohup）…"
  ( cd "$DECKIDE_DIR" && exec env PATH="$path" HOME="$HOME" PORT=8787 HOST=0.0.0.0 \
      DECKIDE_DATA_DIR="$HOME/.deckide" DEFAULT_ROOT="$HOME" "$NODE_BIN" dist/index.js ) \
    >> "$LOG_DIR/deckide.log" 2>&1 < /dev/null &
  echo $! > "$dpid"
  return 0
}

stop_one_pid() {
  local name="$1" pidf="$PID_DIR/$1.pid" pid i
  if [ ! -f "$pidf" ]; then return 0; fi
  pid="$(pid_of "$pidf")"
  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$pidf"
    return 0
  fi
  kill -TERM "$pid" 2>/dev/null || true
  for i in $(seq 1 20); do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.25
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null || true
    sleep 0.2
  fi
  rm -f "$pidf"
  STOPPED_ANY=1
  info "已停止 $name（pid $pid）"
}

nohup_stop() {
  STOPPED_ANY=0
  stop_one_pid claude-webui
  stop_one_pid deckide
}

# ---------- systemd --user 模式 ----------
write_units() {
  local path
  path="$(build_path)"
  mkdir -p "$UNIT_DIR"

  cat > "$UNIT_DIR/$CLAUDE_UNIT.service" <<EOF
[Unit]
Description=wzxorg claude-webui (deckpilot)
After=network.target

[Service]
Type=simple
WorkingDirectory=$CLAUDE_WEBUI_DIR
Environment="PATH=$path"
ExecStart=$VENV_DIR/bin/python -m claude_web_server
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF

  cat > "$UNIT_DIR/$DECKIDE_UNIT.service" <<EOF
[Unit]
Description=wzxorg deckide-zh (deckpilot)
After=network.target $CLAUDE_UNIT.service

[Service]
Type=simple
WorkingDirectory=$DECKIDE_DIR
Environment="PATH=$path"
Environment=PORT=8787
Environment=HOST=0.0.0.0
Environment=DECKIDE_DATA_DIR=$HOME/.deckide
Environment=DEFAULT_ROOT=$HOME
ExecStart=$NODE_BIN dist/index.js
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
}

cmd_systemd_install() {
  systemd_available || die "systemd --user 不可用（无 user bus）"
  nohup_stop
  write_units
  systemctl --user daemon-reload
  systemctl --user enable "$CLAUDE_UNIT.service" "$DECKIDE_UNIT.service" >/dev/null 2>&1 \
    || die "systemctl --user enable 失败"
  info "已安装并启用 systemd 用户服务：$CLAUDE_UNIT.service、$DECKIDE_UNIT.service（$UNIT_DIR）"

  if command -v loginctl >/dev/null 2>&1; then
    local u linger
    u="$(id -un)"
    linger="$(loginctl show-user "$u" -p Linger --value 2>/dev/null || true)"
    if [ "$linger" != "yes" ]; then
      if timeout 5 loginctl enable-linger "$u" </dev/null >/dev/null 2>&1; then
        info "已开启 linger：未登录时也能开机自启"
      else
        warn "未开启 linger：服务会在该用户登录后自动启动；开机免登录自启需执行：sudo loginctl enable-linger $u"
      fi
    fi
  fi
}

cmd_systemd_remove() {
  if systemd_available; then
    systemctl --user disable --now "$CLAUDE_UNIT.service" "$DECKIDE_UNIT.service" >/dev/null 2>&1 || true
  fi
  rm -f "$UNIT_DIR/$CLAUDE_UNIT.service" "$UNIT_DIR/$DECKIDE_UNIT.service"
  if systemd_available; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
  info "已移除 systemd 用户服务单元"
}

# ---------- 命令实现 ----------
cmd_start() {
  if [ "$PROCESS_MODE" = "systemd" ]; then
    systemd_available || die "install.env 为 systemd 模式，但 systemctl --user 当前不可用"
    info "启动 systemd 用户服务…"
    systemctl --user start "$CLAUDE_UNIT.service" "$DECKIDE_UNIT.service" || die "systemctl --user start 失败"
  else
    nohup_start || die "启动失败"
  fi
  info "等待服务就绪…"
  if wait_healthy 60; then
    info "服务已就绪，访问地址："
    print_urls
  else
    err "服务未能全部就绪"
    exit 1
  fi
}

cmd_stop() {
  if [ "$PROCESS_MODE" = "systemd" ]; then
    systemd_available || die "install.env 为 systemd 模式，但 systemctl --user 当前不可用"
    systemctl --user stop "$CLAUDE_UNIT.service" "$DECKIDE_UNIT.service" || true
    info "已停止（systemd）"
  else
    nohup_stop
    if [ "$STOPPED_ANY" = 1 ]; then
      info "已停止（nohup）"
    else
      info "服务未在运行"
    fi
  fi
}

cmd_restart() {
  if [ "$PROCESS_MODE" = "systemd" ]; then
    systemd_available || die "install.env 为 systemd 模式，但 systemctl --user 当前不可用"
    info "重启 systemd 用户服务…"
    systemctl --user restart "$CLAUDE_UNIT.service" "$DECKIDE_UNIT.service" || die "systemctl --user restart 失败"
    info "等待服务就绪…"
    if wait_healthy 60; then
      info "服务已就绪，访问地址："
      print_urls
    else
      err "服务未能全部就绪"
      exit 1
    fi
  else
    nohup_stop
    sleep 1
    cmd_start
  fi
}

svc_state() {
  local name="$1" state
  if [ "$name" = "claude-webui" ]; then
    if [ "$PROCESS_MODE" = "systemd" ]; then
      if systemd_available && systemctl --user is-active --quiet "$CLAUDE_UNIT.service"; then
        state="运行中（systemd）"
      else
        state="未运行"
      fi
    elif pid_alive "$PID_DIR/claude-webui.pid"; then
      state="运行中（nohup，pid $(pid_of "$PID_DIR/claude-webui.pid")）"
    else
      state="未运行"
    fi
    if svc_healthy_claude; then state="$state，8880 就绪"; else state="$state，8880 无响应"; fi
  else
    if [ "$PROCESS_MODE" = "systemd" ]; then
      if systemd_available && systemctl --user is-active --quiet "$DECKIDE_UNIT.service"; then
        state="运行中（systemd）"
      else
        state="未运行"
      fi
    elif pid_alive "$PID_DIR/deckide.pid"; then
      state="运行中（nohup，pid $(pid_of "$PID_DIR/deckide.pid")）"
    else
      state="未运行"
    fi
    if svc_healthy_deckide; then state="$state，8787 就绪"; else state="$state，8787 无响应"; fi
  fi
  printf '  %-13s: %s\n' "$name" "$state"
}

cmd_status() {
  info "运行模式：$PROCESS_MODE（安装目录：$INSTALL_DIR）"
  svc_state claude-webui
  svc_state deckide
  print_urls
}

cmd_logs() {
  local svc="${1:-}"
  case "$svc" in
    ""|claude-webui|deckide) ;;
    *) die "未知服务名：$svc（可选：claude-webui | deckide）" ;;
  esac
  if [ "$PROCESS_MODE" = "systemd" ]; then
    systemd_available || die "systemctl --user 不可用"
    if [ -n "$svc" ]; then
      exec journalctl --user -u "deckpilot-$svc" -n 100 -f
    else
      exec journalctl --user -u "$CLAUDE_UNIT" -u "$DECKIDE_UNIT" -n 100 -f
    fi
  else
    if [ -n "$svc" ]; then
      [ -f "$LOG_DIR/$svc.log" ] || die "日志文件不存在：$LOG_DIR/$svc.log"
      exec tail -n 100 -f "$LOG_DIR/$svc.log"
    else
      exec tail -n 50 -f "$LOG_DIR/claude-webui.log" "$LOG_DIR/deckide.log"
    fi
  fi
}

cmd_uninstall() {
  local assume_yes=0 purge_data=0 arg
  for arg in "$@"; do
    case "$arg" in
      --yes|-y) assume_yes=1 ;;
      --purge-data) purge_data=1 ;;
      *) die "uninstall 未知参数：$arg（可用：--yes | --purge-data）" ;;
    esac
  done

  # 安全护栏：只清理 $HOME 下的安装目录，且不能是 $HOME 本身或根目录
  case "$INSTALL_DIR" in
    ""|"/"|"$HOME") die "安装目录异常（$INSTALL_DIR），拒绝清理" ;;
  esac
  case "$INSTALL_DIR" in
    "$HOME"/*) ;;
    *) die "安装目录不在 $HOME 下（$INSTALL_DIR），为安全起见拒绝自动删除" ;;
  esac

  local data_dir="$HOME/.claude_web_server"
  local deckide_data="$HOME/.deckide"

  printf '将执行清理：\n'
  printf '  1) 停止服务（运行模式：%s）并移除 systemd 用户单元（若存在）\n' "$PROCESS_MODE"
  printf '  2) 删除安装目录：%s（源码 / .venv / logs / pids / install.env）\n' "$INSTALL_DIR"
  case "${CLAUDE_WEBUI_DIR:-}" in
    ""|"$INSTALL_DIR"/*) ;;
    *) printf '     · 外部源码目录保留不动：%s\n' "$CLAUDE_WEBUI_DIR" ;;
  esac
  case "${DECKIDE_DIR:-}" in
    ""|"$INSTALL_DIR"/*) ;;
    *) printf '     · 外部源码目录保留不动：%s\n' "$DECKIDE_DIR" ;;
  esac
  if [ "$purge_data" = 1 ]; then
    printf '  3) 删除配置与会话数据：%s、%s\n' "$data_dir" "$deckide_data"
  else
    printf '  3) 保留配置与会话数据：%s、%s（加 --purge-data 可一并删除）\n' "$data_dir" "$deckide_data"
  fi

  if [ "$assume_yes" = 0 ]; then
    if [ -t 0 ]; then
      local ans=""
      read -r -p "确认卸载？[y/N] " ans || true
      case "$ans" in
        y|Y|yes|YES) ;;
        *) info "已取消"; return 0 ;;
      esac
    else
      die "非交互模式需要加 --yes 确认卸载"
    fi
  fi

  # 1) 停服务 + 清理 systemd 单元
  if [ "$PROCESS_MODE" = "systemd" ]; then
    cmd_systemd_remove
  else
    nohup_stop
    if [ -f "$UNIT_DIR/$CLAUDE_UNIT.service" ] || [ -f "$UNIT_DIR/$DECKIDE_UNIT.service" ]; then
      cmd_systemd_remove
    fi
  fi

  # 2) 删除安装目录
  rm -rf -- "$INSTALL_DIR"
  info "已删除安装目录：$INSTALL_DIR"

  # 3) 配置与会话数据
  if [ "$purge_data" = 1 ]; then
    rm -rf -- "$data_dir" "$deckide_data"
    info "已删除配置与会话数据：$data_dir、$deckide_data"
  else
    info "已保留配置与会话数据：$data_dir、$deckide_data（需要时手工删除，或卸载时加 --purge-data）"
  fi

  info "卸载完成"
}

case "$CMD" in
  start)            cmd_start ;;
  stop)             cmd_stop ;;
  restart)          cmd_restart ;;
  status)           cmd_status ;;
  logs)             cmd_logs "${1:-}" ;;
  uninstall)        cmd_uninstall "$@" ;;
  _systemd-install) cmd_systemd_install ;;
  _systemd-remove)  cmd_systemd_remove ;;
  "")               usage; exit 1 ;;
  *)                err "未知命令：$CMD"; usage >&2; exit 1 ;;
esac
