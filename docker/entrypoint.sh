#!/usr/bin/env bash
# deckpilot 容器入口：
#   校验 .env 凭据 → 创建 SSH / Samba 用户 → 启动 sshd / smbd
#   → 以 dev 用户启动 claude-webui（8880）与 deckide-zh（8787）→ 转发信号、等待子进程
set -euo pipefail

log() { printf '[entrypoint] %s\n' "$*"; }
die() { printf '[entrypoint 错误] %s\n' "$*" >&2; exit 1; }

APP_USER="dev"
APP_HOME="/home/${APP_USER}"
WORKSPACE="/workspace"
CONFIG_FILE="/etc/wzxorg/claude-webui.config.toml"
SAFE_PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

SSH_USER="${SSH_USER:-dev}"
SSH_PASSWORD="${SSH_PASSWORD:-}"
SAMBA_USER="${SAMBA_USER:-dev}"
SAMBA_PASSWORD="${SAMBA_PASSWORD:-}"

# ---------- 1) 校验 .env 凭据 ----------
[ -n "$SSH_USER" ] || die "环境变量 SSH_USER 为空"
[ -n "$SSH_PASSWORD" ] || die "环境变量 SSH_PASSWORD 为空；请复制 .env.example 为 .env 并填写"
[ -n "$SAMBA_USER" ] || die "环境变量 SAMBA_USER 为空"
[ -n "$SAMBA_PASSWORD" ] || die "环境变量 SAMBA_PASSWORD 为空；请复制 .env.example 为 .env 并填写"
case "$SSH_PASSWORD" in
  *change-me*) die "SSH_PASSWORD 仍是占位值；请在 .env 中改成你自己的密码后重启容器" ;;
esac
case "$SAMBA_PASSWORD" in
  *change-me*) die "SAMBA_PASSWORD 仍是占位值；请在 .env 中改成你自己的密码后重启容器" ;;
esac

# 占位的 token / API Key 只告警（不阻止启动）
if [ -f "$CONFIG_FILE" ]; then
  if grep -Eq '^[[:space:]]*token[[:space:]]*=[[:space:]]*"change-me' "$CONFIG_FILE"; then
    log "警告：claude-webui 配置的 server.token 仍是占位值 change-me-token；请改成自己的访问令牌（或 auto）后重新 docker compose build"
  fi
  if grep -q '"change-me-api-key"' "$CONFIG_FILE"; then
    log "警告：claude-webui 配置的 ANTHROPIC_AUTH_TOKEN 仍是占位值 change-me-api-key；请填入你的模型 API Key 后重新 docker compose build"
  fi
else
  log "警告：未找到 $CONFIG_FILE（镜像构建时没有带上 claude-webui.config.toml？）"
fi

# ---------- 2) 用户与目录 ----------
ensure_user() {  # $1=用户名  $2=密码
  local u="$1" p="$2"
  if ! id -u "$u" >/dev/null 2>&1; then
    useradd -m -s /bin/bash "$u"
    log "已创建用户：$u"
  fi
  printf '%s:%s\n' "$u" "$p" | chpasswd
  if [ "$u" != "$APP_USER" ]; then
    usermod -aG "$APP_USER" "$u"
  fi
}

if ! id -u "$APP_USER" >/dev/null 2>&1; then
  die "镜像内缺少应用用户 ${APP_USER}（镜像构建异常）"
fi
ensure_user "$SSH_USER" "$SSH_PASSWORD"
if [ "$SAMBA_USER" = "$SSH_USER" ]; then
  # 同一个 Linux 账号：登录密码以 SSH_PASSWORD 为准，不能再 chpasswd
  # （Samba 的密码存在 smbpasswd 独立库里，下面 smbpasswd -a 会单独设置）
  :
else
  ensure_user "$SAMBA_USER" "$SAMBA_PASSWORD"
fi

mkdir -p "$WORKSPACE" "${APP_HOME}/.claude_web_server" "${APP_HOME}/.deckide"
chown "${APP_USER}:${APP_USER}" "$WORKSPACE"
chmod 2775 "$WORKSPACE"
chown -R "${APP_USER}:${APP_USER}" "${APP_HOME}/.claude_web_server" "${APP_HOME}/.deckide"

# ---------- 3) OpenSSH Server ----------
mkdir -p /etc/ssh/sshd_config.d /run/sshd
cat > /etc/ssh/sshd_config.d/10-deckpilot.conf <<'EOF'
PasswordAuthentication yes
PermitRootLogin no
EOF
ssh-keygen -A >/dev/null 2>&1
/usr/sbin/sshd -D -e &
SSHD_PID=$!
log "OpenSSH Server 已启动（端口 22；允许密码登录，禁止 root 登录）"

# ---------- 4) Samba Server ----------
mkdir -p /var/lib/samba /var/run/samba /var/log/samba /var/cache/samba
cat > /etc/samba/smb.conf <<EOF
[global]
   workgroup = WORKGROUP
   server string = deckpilot
   security = user
   map to guest = never
   load printers = no
   printing = bsd
   printcap name = /dev/null
   disable spoolss = yes
   log level = 1

[workspace]
   path = ${WORKSPACE}
   browseable = yes
   read only = no
   valid users = ${SAMBA_USER}
   force user = ${APP_USER}
   force group = ${APP_USER}
EOF
printf '%s\n%s\n' "$SAMBA_PASSWORD" "$SAMBA_PASSWORD" | smbpasswd -a -s "$SAMBA_USER" >/dev/null
/usr/sbin/smbd --foreground --no-process-group --debug-stdout -s /etc/samba/smb.conf &
SMBD_PID=$!
log "Samba Server 已启动（共享 //<host>/workspace → ${WORKSPACE}，用户 ${SAMBA_USER}）"

# ---------- 5) 应用（以 dev 用户运行）----------
as_dev() {
  runuser -u "$APP_USER" -- env HOME="$APP_HOME" PATH="$SAFE_PATH" "$@"
}

log "启动 claude-webui（0.0.0.0:8880）…"
as_dev /opt/claude-webui/.venv/bin/claude-web-server \
  --config "$CONFIG_FILE" \
  --data-dir "${APP_HOME}/.claude_web_server" \
  --host 0.0.0.0 --port 8880 &
CLAUDE_PID=$!

log "启动 deckide-zh（0.0.0.0:8787）…"
as_dev env PORT=8787 HOST=0.0.0.0 \
  DECKIDE_DATA_DIR="${APP_HOME}/.deckide" DEFAULT_ROOT="$WORKSPACE" \
  /usr/local/bin/node /opt/deckide/dist/index.js &
DECKIDE_PID=$!

# ---------- 6) 信号与等待 ----------
PIDS=("$SSHD_PID" "$SMBD_PID" "$CLAUDE_PID" "$DECKIDE_PID")

shutdown() {
  log "收到停止信号，正在退出…"
  kill -TERM "${PIDS[@]}" 2>/dev/null || true
  wait 2>/dev/null || true
  exit 0
}
trap shutdown TERM INT

# 任一子进程退出（应用崩溃 / sshd 异常等）都会结束容器；restart: unless-stopped 会自动拉起
wait -n "${PIDS[@]}" || true
log "有子进程退出，停止其余进程并退出容器…"
kill -TERM "${PIDS[@]}" 2>/dev/null || true
wait 2>/dev/null || true
exit 1
