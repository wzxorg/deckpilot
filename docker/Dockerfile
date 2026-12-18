# ============================================================
# deckpilot 容器镜像：OpenSSH Server + Samba + Python + Node.js + claude-webui + deckide-zh
#
# 多阶段构建（基于 Ubuntu 24.04，自带 Python 3.12）：
#   builder：装 Node 22 / build-essential / venv，克隆并构建两个软件 + 安装 claude CLI
#   final  ：只保留运行所需内容（sshd / samba / python3 / git / tini + 构建产物）
# 与 Linux 安装脚本不同，这里 Python 3.12（apt 自带）与 Node 22（官方二进制）由镜像负责。
# ============================================================

ARG UBUNTU_VERSION=24.04

# ============================ builder ============================
FROM ubuntu:${UBUNTU_VERSION} AS builder

ARG NODE_VERSION=22.24.0
ARG NODE_DIST_URL=https://nodejs.org/dist
ARG CLAUDE_WEBUI_REPO=https://github.com/wzxorg/claude-webui.git
ARG CLAUDE_WEBUI_REF=main
ARG DECKIDE_REPO=https://github.com/wzxorg/deckide-zh.git
ARG DECKIDE_REF=main
# 可选：Ubuntu apt 镜像源（如 http://mirrors.aliyun.com/ubuntu；注意基础镜像无 ca-certificates，需用 http://）；留空 = 官方源
ARG APT_MIRROR=
# 可选：npm registry 镜像（如 https://registry.npmmirror.com）；留空 = 官方源
ARG NPM_REGISTRY=
# 可选：pip 镜像源（如 https://mirrors.aliyun.com/pypi/simple/）；留空 = 官方源
ARG PIP_INDEX_URL=

ENV DEBIAN_FRONTEND=noninteractive

# 构建依赖：
#   build-essential + python3：node-pty 原生模块编译（node-gyp 需要 make/g++/python3）
#   python3-venv + python3-pip：claude-webui 的 venv
#   git / curl / ca-certificates / xz-utils：克隆源码、下载解压 Node 官方二进制
RUN if [ -n "$APT_MIRROR" ]; then \
        sed -i "s#http://archive.ubuntu.com/ubuntu#${APT_MIRROR}#g; s#http://security.ubuntu.com/ubuntu#${APT_MIRROR}#g; s#http://ports.ubuntu.com/ubuntu-ports#${APT_MIRROR}#g" /etc/apt/sources.list.d/ubuntu.sources; \
    fi \
    && apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl git python3 python3-pip python3-venv xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Node.js 22（官方二进制，解压到 /usr/local，含 npm / npx）
# 国内网络可在 .env 里把 NODE_DIST_URL 改成 https://npmmirror.com/mirrors/node
ARG TARGETARCH
RUN set -eux; \
    case "${TARGETARCH:-amd64}" in \
        arm64) node_arch=aarch64 ;; \
        *) node_arch=x64 ;; \
    esac; \
    curl -fsSL "${NODE_DIST_URL}/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.xz" -o /tmp/node.tar.xz; \
    tar -xJf /tmp/node.tar.xz -C /usr/local --strip-components=1 --no-same-owner; \
    rm /tmp/node.tar.xz; \
    node -v; npm -v

# 可选 npm registry 镜像：写进 /root/.npmrc，对后续所有 npm / npx 命令生效
RUN if [ -n "$NPM_REGISTRY" ]; then npm config set registry "$NPM_REGISTRY"; fi; npm config get registry

# claude CLI（claude-webui 创建会话时调用；装进 /usr/local 全局目录）
RUN npm install -g --no-audit --no-fund @anthropic-ai/claude-code

# ---- claude-webui ----
RUN git clone --depth 1 --branch "${CLAUDE_WEBUI_REF}" "${CLAUDE_WEBUI_REPO}" /opt/claude-webui
RUN cd /opt/claude-webui/webui \
    && npm ci --no-audit --no-fund \
    && npm run build \
    && rm -rf node_modules
# editable 安装：前端构建产物在源码树的 claude_web_server/web/static/，非 editable 打包不会带上
RUN python3 -m venv /opt/claude-webui/.venv \
    && if [ -n "$PIP_INDEX_URL" ]; then \
         /opt/claude-webui/.venv/bin/pip install --index-url "$PIP_INDEX_URL" --no-cache-dir --disable-pip-version-check -e /opt/claude-webui; \
       else \
         /opt/claude-webui/.venv/bin/pip install --no-cache-dir --disable-pip-version-check -e /opt/claude-webui; \
       fi

# ---- deckide-zh ----
RUN git clone --depth 1 --branch "${DECKIDE_REF}" "${DECKIDE_REPO}" /opt/deckide
RUN cd /opt/deckide \
    && npm ci --no-audit --no-fund \
    && npm run build \
    && npm prune --omit=dev --no-audit --no-fund
# 说明：npm prune --omit=dev 移除了前端构建才用的 devDependencies（vite/monaco/pdfjs 等），
# 运行只需 dist/ + web/dist/ + 生产依赖（hono / node-pty / simple-git / ws / zod 等）

# ============================ final ============================
FROM ubuntu:${UBUNTU_VERSION} AS final

ARG APT_MIRROR=

ENV DEBIAN_FRONTEND=noninteractive

# 运行依赖：
#   openssh-server（远程登录）、samba（远程文件访问）、
#   python3 + python3-pip + python3-venv + python-is-python3（`python`/`pip` 可用：装 Python 包/建 venv）、
#   git（deckide 的 Git 功能）、tini（PID 1 / 信号转发）、tzdata（TZ 时区）、nano + vim（容器内直接编辑配置/文件）
# 以后需要额外命令行工具时，可 `docker compose exec deckpilot bash` 后直接 apt-get install
# 说明：删除 EXTERNALLY-MANAGED 标记，使 Ubuntu 24.04 系统 Python 上 `pip install <包>` 可直接使用（不再报 PEP 668 错误）
RUN if [ -n "$APT_MIRROR" ]; then \
        sed -i "s#http://archive.ubuntu.com/ubuntu#${APT_MIRROR}#g; s#http://security.ubuntu.com/ubuntu#${APT_MIRROR}#g; s#http://ports.ubuntu.com/ubuntu-ports#${APT_MIRROR}#g" /etc/apt/sources.list.d/ubuntu.sources; \
    fi \
    && apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates git nano openssh-server python3 python3-pip python3-venv python-is-python3 samba tini tzdata vim \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /usr/lib/python3.*/EXTERNALLY-MANAGED \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /run/sshd /workspace

# Node.js 22 + npm + 全局 claude CLI
COPY --from=builder /usr/local /usr/local

# 两个软件（含构建产物与 claude-webui 的 venv）
COPY --from=builder /opt/claude-webui /opt/claude-webui
COPY --from=builder /opt/deckide /opt/deckide

# 非 root 应用用户 dev（uid 1000）：删掉 Ubuntu 基础镜像自带的 ubuntu 用户后重建
# （Claude Code 在 root 下不允许 bypassPermissions；应用 / SSH / Samba 的工作目录统一到 dev）
RUN userdel -r ubuntu 2>/dev/null || true; \
    groupdel ubuntu 2>/dev/null || true; \
    useradd -m -u 1000 -s /bin/bash dev && \
    mkdir -p /home/dev/.claude_web_server /home/dev/.deckide && \
    chown -R dev:dev /home/dev /workspace

# claude-webui 配置：构建前在 docker/claude-webui.config.toml 修改（改了必须重新 build）
COPY claude-webui.config.toml /etc/wzxorg/claude-webui.config.toml
RUN chown root:dev /etc/wzxorg/claude-webui.config.toml && chmod 640 /etc/wzxorg/claude-webui.config.toml

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 755 /usr/local/bin/entrypoint.sh

EXPOSE 22 445 8787 8880
WORKDIR /workspace

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
