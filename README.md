# deckpilot

`wzxorg` 组织的快速部署仓库：把 [claude-webui](https://github.com/wzxorg/claude-webui)（Claude Code 智能体 Web UI）和 [deckide-zh](https://github.com/wzxorg/deckide-zh)（轻量级 Web IDE）编排成一个可远程访问的开发办公环境。提供 **Docker Compose**、**Linux 一键脚本**、**Windows 一键脚本** 三种部署方式。

## 核心目标

> **提供轻量化的、将智能体和前端界面相分离的、能够提供基本 Web IDE 功能的容器化解决方案。**

- **轻量化**：后端只有两个原生进程（Python 单进程 daemon + Node 单进程 IDE），前端是浏览器里的 Svelte 5 / React 页面（前端总共占用内存 300MB 以内）；不需要 Redis、独立数据库服务等重型组件。
- **智能体与前端界面相分离**：图形渲染留在访问端的浏览器里，智能体执行、会话管理、终端与构建都在部署主机上完成——手机、平板、低配笔记本打开浏览器就能用，算力集中在局域网内的主机上。
- **基本的 Web IDE 功能**：多终端（可持久运行的 claude / codex 会话）、Monaco 编辑器、文件浏览、Git 集成、Markdown / PDF / 图片 / CSV 预览，并在同一界面内嵌 claude-webui 进行智能体对话与审批。
- **容器化解决方案**：一个镜像内含 OpenSSH Server、Samba Server、Python、Node.js、claude-webui、deckide-zh，用 Docker Compose 一条命令拉起；没有 Docker 的环境可用一键脚本按同样布局直接部署。

典型场景：局域网 / VPN 内集中计算、远程操作。主机（服务器、家用工作站）跑智能体与任务，多台终端设备只做浏览器访问。

```
 浏览器（电脑 / 手机 / 平板：只负责界面渲染）
   │  http://<主机>:8787  deckide-zh（Web IDE：终端 / 文件 / Git / 预览）
   │    └─ 内嵌  http://<主机>:8880  claude-webui（智能体对话 UI）
   ▼
 部署主机（局域网内的服务器 / 开发机：智能体与任务计算都在这里）
   ├─ claude-webui daemon（Python，8880）── 调用本机 claude CLI
   ├─ deckide-zh（Node，8787）
   ├─ OpenSSH Server（22，远程登录） + Samba Server（445，共享 /workspace）
   └─ 运行形态：Docker 容器（推荐）或本机进程（Linux / Windows 一键脚本）
```

> 端口说明：deckide-zh 内嵌 claude-webui 的地址是写死的 `http://<浏览器地址栏主机名>:8880`，所以 claude-webui 固定使用 **8880**，目前不支持改端口；deckide-zh 使用 **8787**。

## 相关仓库

| 仓库 | 说明 |
|---|---|
| [`wzxorg/claude-webui`](https://github.com/wzxorg/claude-webui) | Claude Code 的 Web UI：Python daemon（会话编排 / 协议适配 / WebSocket 事件面）+ Svelte 5 前端；进程内端口 8880 |
| [`wzxorg/deckide-zh`](https://github.com/wzxorg/deckide-zh) | 面向 AI 代理的轻量 Web IDE（中文增强版，基于 [tako0614/ide](https://github.com/tako0614/ide)）；端口 8787，内嵌 claude-webui |
| `wzxorg/deckpilot` | 本仓库：部署脚本与容器编排 |

## 仓库结构

```
deckpilot/
├── docker/                             # Docker Compose 部署（推荐）
│   ├── Dockerfile                      # Ubuntu 24.04 多阶段构建
│   ├── docker-compose.yml              # 基础编排（不发布端口）
│   ├── docker-compose.ports.yml        # 单机单人：发布端口
│   ├── docker-compose.lan.yml          # 多容器 / 局域网：接入外部网络
│   ├── .env.example                    # 凭据、工作目录、端口、构建参数
│   ├── claude-webui.config.toml        # claude-webui 配置模板（构建前修改）
│   └── entrypoint.sh                   # 容器入口：用户 / sshd / smbd / 应用
├── linux/
│   ├── install.sh                      # Linux 一键安装脚本
│   └── deckpilot.sh                    # 服务管理（start/stop/restart/status/logs/uninstall）
├── windows/
│   ├── install.ps1                     # Windows 一键安装脚本
│   └── deckpilot.ps1                   # Windows 服务管理（start/stop/restart/status/logs/uninstall）
├── docs/
│   ├── linux-prerequisites.md          # Linux 前置依赖安装教程（Python / Node / 编译工具等）
│   └── windows-prerequisites.md        # Windows 前置依赖安装教程（Python / Node / Git / claude CLI）
└── README.md
```

## 选择部署方式

| 方式 | 适合 | 入口 | 需要 |
|---|---|---|---|
| **Docker Compose（推荐）** | Linux 服务器 / 任何装了 Docker 的机器；容器化方案本体 | `docker/` | Docker + Compose v2 |
| **Linux 一键脚本** | 没有 Docker 的 Linux 主机 | `linux/install.sh` | Python ≥ 3.11、Node.js ≥ 22.13（见 [教程](docs/linux-prerequisites.md)） |
| **Windows 一键脚本** | Windows 主机 | `windows/install.ps1` | Python ≥ 3.11、Node.js ≥ 22.13 |

---

## 一、Docker Compose（推荐）

### 容器里有什么

| 组件 | 位置 / 端口 | 说明 |
|---|---|---|
| OpenSSH Server | 22 | 远程登录（密码登录；禁止 root） |
| Samba Server | 445 | 共享名 `workspace` → 容器 `/workspace`（= 宿主机挂载目录） |
| Python 3.12 + pip | 系统 `python3` / `python`（`python-is-python3`）/ `pip`（可直接 `pip install`）+ `/opt/claude-webui/.venv` | 运行 claude-webui（editable 安装）；系统 pip 可装任意 Python 包（已去掉 PEP 668 限制） |
| Node.js 22 + npm | `/usr/local` | 运行 deckide-zh；claude CLI 由 npm 全局安装 |
| claude-webui | `/opt/claude-webui`，端口 8880 | 配置 `/etc/wzxorg/claude-webui.config.toml`（构建时拷入） |
| deckide-zh | `/opt/deckide`，端口 8787 | 默认根目录 `/workspace`，数据 `/home/dev/.deckide` |

- 系统为 Ubuntu 24.04，应用以非 root 用户 `dev`（uid 1000）运行；需要额外命令行工具时 `docker compose exec deckpilot bash` 进去后直接 `apt-get install` 即可。
- 数据持久化：named volume `claude-webui-data` → `/home/dev/.claude_web_server`（配置、会话登记、claude 会话历史），`deckide-data` → `/home/dev/.deckide`；工作目录 `WORKSPACE_DIR`（默认 `./workspace`）bind 挂载到 `/workspace`。

### 步骤

```bash
git clone https://github.com/wzxorg/deckpilot.git
cd deckpilot/docker
```

**1）修改 claude-webui 配置 —— 在构建之前改好**

编辑 `docker/claude-webui.config.toml`：

- `[server] token`：改成你自己的访问令牌（字母/数字/`._~-`），或改为 `"auto"`（每次启动随机，在 `docker compose logs` 里查看带 token 的地址）
- `[claude.env] ANTHROPIC_AUTH_TOKEN`：你的模型 API Key
- `[claude.env]` 里的端点与模型映射默认是推荐的 DeepSeek 配置（可按需修改，见 `config.example.toml` 字段说明）

> 本文件是在**构建时** COPY 进镜像的（`/etc/wzxorg/claude-webui.config.toml`）。**之后每次修改都必须重新 `docker compose build` / `up -d --build`**，只 `restart` 不会生效。
> 部署后想快速临时改配置，也可以直接进容器编辑：`docker compose exec deckpilot nano /etc/wzxorg/claude-webui.config.toml`，再 `docker compose ... restart`（容器内改动在 `down` 重建后会丢失，长期修改仍以上述宿主机文件 + 重新 build 为准）。
> 未修改的占位值（`change-me-token` / `change-me-api-key`）会在容器启动日志里告警（不阻止启动）。

**2）准备凭据与参数**

```bash
cp .env.example .env
```

| 变量 | 说明 |
|---|---|
| `SSH_USER` / `SSH_PASSWORD` | SSH 登录凭据（默认 `dev`）；**密码为空或仍是 `change-me…` 占位值时容器拒绝启动** |
| `SAMBA_USER` / `SAMBA_PASSWORD` | Samba 登录凭据（默认 `dev`）；密码同样禁止占位值。与 `SSH_USER` 为同一账号时，Linux 登录密码以 `SSH_PASSWORD` 为准，Samba 密码独立生效 |
| `TZ` | 时区，默认 `Asia/Shanghai` |
| `WORKSPACE_DIR` | 宿主机目录，挂载到容器 `/workspace`（deckide 默认根目录 + Samba 共享） |
| `SSH_HOST_PORT` / `SAMBA_HOST_PORT` | 仅单机模式：宿主机侧映射端口，默认 `22` / `445`（宿主机 22 被占用时改成如 `2222`）。**8787 / 8880 固定不可改** |
| `LAN_NETWORK` | 仅局域网模式：接入的外部 Docker 网络名，默认 `wzxorg-lan` |
| 构建参数 | `CLAUDE_WEBUI_REPO/REF`、`DECKIDE_REPO/REF`（源码仓库与分支，默认 GitHub `wzxorg` 的 `main`）、`NODE_VERSION`、`NODE_DIST_URL`、`APT_MIRROR`、`NPM_REGISTRY`、`PIP_INDEX_URL`（国内镜像加速，见下文） |

**3）启动**

- **单机单人**（一台设备一个容器，默认推荐——发布端口到宿主机）：

  ```bash
  docker compose -f docker-compose.yml -f docker-compose.ports.yml up -d --build
  ```

  发布：`8787`（deckide）、`8880`（claude-webui）、`${SSH_HOST_PORT:-22}`（SSH）、`${SAMBA_HOST_PORT:-445}`（Samba）。

- **多容器 / 局域网批量部署**（不发布端口，容器接入一个外部 Docker 网络）：

  ```bash
  docker network create wzxorg-lan          # 只建一次；已有上游网桥就把名字填到 .env 的 LAN_NETWORK
  docker compose -p wzxorg-1 -f docker-compose.yml -f docker-compose.lan.yml up -d --build
  # 第二台容器换项目名：-p wzxorg-2 ...
  ```

  多个实例用不同的 `-p` 项目名（数据卷、容器名自动按项目隔离）；若要给不同使用者各自独立的工作目录，用 shell 环境变量覆盖 `WORKSPACE_DIR`（shell 环境变量优先于 `.env`）：

  ```bash
  WORKSPACE_DIR=./workspace-alice docker compose -p wzxorg-alice -f docker-compose.yml -f docker-compose.lan.yml up -d
  WORKSPACE_DIR=./workspace-bob   docker compose -p wzxorg-bob   -f docker-compose.yml -f docker-compose.lan.yml up -d
  ```

  上游网络中的设备要能直接访问容器 IP，二选一：
  1. 把容器所在的 Docker 网桥接进上游网络（如把 `wzxorg-lan` 接到了上游网桥 / 使用上游同网段的自定义网络）；
  2. 或启用宿主机路由转发：在宿主机上开启 `net.ipv4.ip_forward=1`，并在上游网关/宿主机上加路由规则，把 Docker 网段（如 `172.x.0.0/16`）指向该宿主机。

**4）访问**

| 服务 | 地址 |
|---|---|
| deckide-zh | `http://<宿主机IP>:8787/`（工作区选 `/workspace`） |
| claude-webui | `http://<宿主机IP>:8880/?token=<你的token>`（`token = "auto"` 时用 `docker compose logs \| grep 已就绪` 查看；deckide 内嵌时首次需要输入一次 token） |
| SSH | `ssh -p <SSH_HOST_PORT> <SSH_USER>@<宿主机IP>` |
| Samba | `//<宿主机IP>/workspace`（用户 `SAMBA_USER`，Windows 资源管理器 / macOS `smb://` / Linux `smbclient`） |

**5）常用操作**

```bash
docker compose -f docker-compose.yml -f docker-compose.ports.yml logs -f     # 日志
docker compose -f docker-compose.yml -f docker-compose.ports.yml ps          # 状态
docker compose -f docker-compose.yml -f docker-compose.ports.yml restart     # 重启（不会重新构建）
docker compose -f docker-compose.yml -f docker-compose.ports.yml down        # 停止并删除容器（数据卷保留）
docker compose -f docker-compose.yml -f docker-compose.ports.yml down -v     # 连同数据卷一起删除
```

- **更新**：`git pull` →（若改了 `claude-webui.config.toml` 就同时改好）→ 重新 `up -d --build`。
- **清理**：`down -v` 删除数据卷（`~/.claude_web_server`、`~/.deckide` 对应的会话数据），`WORKSPACE_DIR` 里的文件属于宿主机，需自行处理。

### 国内网络构建加速（可选）

默认全部走官方源。国内网络可在 `.env` 里启用镜像（都有合理默认值，按需取消注释）：

| build-arg | 示例 | 说明 |
|---|---|---|
| `APT_MIRROR` | `http://mirrors.aliyun.com/ubuntu` | Ubuntu apt 源。**必须用 `http://`**：基础镜像里还没有 ca-certificates，https 源会证书校验失败 |
| `NODE_DIST_URL` | `https://npmmirror.com/mirrors/node` | Node.js 22 官方二进制下载源 |
| `NPM_REGISTRY` | `https://registry.npmmirror.com` | npm registry（装 claude CLI、前端依赖） |
| `PIP_INDEX_URL` | `https://mirrors.aliyun.com/pypi/simple/` | pip 源（装 aiohttp 等依赖） |
| `CLAUDE_WEBUI_REPO` / `DECKIDE_REPO` | 内网 GitLab 地址或本地镜像 | 源码克隆（网络不稳时可换） |

Docker 拉基础镜像（`ubuntu:24.04`）慢的话，可在宿主机 `/etc/docker/daemon.json` 配置 `registry-mirrors`。

---

## 二、Linux 一键安装脚本

在没有 Docker 的 Linux 主机上（Ubuntu / Debian 等），脚本按与容器相同的布局直接部署：下载/构建两个软件 → 写入 `~/.claude_web_server/config.toml` → 用 venv + 本机 Node 运行两个服务。

> **脚本不安装 Python 和 Node.js**，缺失时只报错并指向教程：[docs/linux-prerequisites.md](docs/linux-prerequisites.md)（含 git / curl / build-essential / Python ≥ 3.11 + venv / Node.js ≥ 22.13 的安装方法）。

```bash
git clone https://github.com/wzxorg/deckpilot.git
cd deckpilot
./linux/install.sh
```

交互流程：前置依赖检查 → **逐项询问模型接入配置** → 询问访问令牌 → 克隆/更新源码 → 构建 → 检查/安装 claude CLI → 写配置 → 询问是否启动 → 打印访问地址。

- 模型接入逐项提问规则：**回车** = 用默认（有旧配置沿用旧值，否则用推荐 DeepSeek 值）；**`+`** = 用推荐值；**`-`** = 留空；其它输入 = 自定义值
- 推荐的 DeepSeek 值：

  | 变量 | 推荐值 |
  |---|---|
  | `ANTHROPIC_BASE_URL` | `https://api.deepseek.com/anthropic` |
  | `ANTHROPIC_MODEL` | `deepseek-flash[1m]` |
  | `ANTHROPIC_DEFAULT_OPUS_MODEL` | `deepseek-v4-pro[1m]` |
  | `ANTHROPIC_DEFAULT_SONNET_MODEL` | `deepseek-flash[1m]` |
  | `ANTHROPIC_DEFAULT_HAIKU_MODEL` | `deepseek-flash[1m]` |
  | `CLAUDE_CODE_EFFORT_LEVEL` | `max` |

- 访问令牌：回车 = 沿用旧值（新建时随机生成），或直接输入自定义令牌（字母/数字/`._~-`，不能是 `auto`）
- claude CLI 缺失时会询问是否执行 `npm install -g @anthropic-ai/claude-code`；若全局目录不可写（EACCES），按提示 `npm config set prefix "$HOME/.local"` 后重跑

### 常用参数（非交互 / 批处理）

```bash
# 示例：用推荐 DeepSeek 配置 + 自己的 Key，非交互安装并跳过启动
./linux/install.sh --deepseek --api-key sk-xxx --no-start
```

| 参数 | 说明 |
|---|---|
| `--install-dir <目录>` | 安装目录（默认 `~/wzxorg`：`claude-webui/`、`deckide-zh/`、`.venv/`、`logs/`、`pids/`、`install.env`） |
| `--deepseek` | 一键填入推荐 DeepSeek 接入配置（端点 + 模型映射 + effort；API Key 仍需另给） |
| `--api-base-url` / `--api-key` | 模型端点（`ANTHROPIC_BASE_URL`）/ API Key（`ANTHROPIC_AUTH_TOKEN`） |
| `--model` / `--opus-model` / `--sonnet-model` / `--haiku-model` / `--effort` | 模型名映射与推理强度 |
| `--token <令牌>` | claude-webui 访问令牌（默认随机生成） |
| `--systemd` | 安装并启用 `systemd --user` 服务（`deckpilot-claude-webui.service` + `deckpilot-deckide.service`，登录后自启；脚本会尝试开启 linger 以支持免登录开机自启） |
| `--skip-claude-cli` | 未检测到 claude CLI 时不自动安装（已安装则照常使用） |
| `--no-start` | 安装完成后不启动服务 |
| `--claude-webui-dir` / `--deckide-dir` | 使用本地已有源码检出（不克隆/不拉取） |
| `--claude-webui-repo` / `--deckide-repo` | 源码仓库地址（默认 `https://github.com/wzxorg/claude-webui.git`、`https://github.com/wzxorg/deckide-zh.git`） |
| `--python <可执行文件>` | 指定 Python ≥ 3.11（默认自动探测 `python3` / `python3.13` / `python3.12` / `python3.11`） |

默认不带 `--systemd` 时用 **nohup + pid 文件**管理（无需 root，日志在 `<安装目录>/logs/`）。

### 配置文件与数据

- 配置写在 **`~/.claude_web_server/config.toml`**（claude-webui 的默认数据目录，`sessions.db`、`claude_home/` 会话历史也在这里），权限 600
- 已存在配置时：先备份 `config.toml.bak-<时间戳>` 再按需覆盖；重跑脚本**默认保留**现有配置与 token；传了 `--api-*` / `--token` / `--model*` 等参数或交互选择覆盖时才重写（未给的字段沿用旧值）
- 重复运行 `install.sh` = 更新源码（`git pull --ff-only`，失败只告警）并重新构建，若服务在运行会自动重启加载新构建
- **Skills（技能）**：用户级放 `~/.claude_web_server/claude_home/skills/<技能名>/SKILL.md`（所有会话共享），项目级放工作区 `.claude/skills/`；详见[「给 Claude 注入 Skills」](#给-claude-注入-skills技能)

### 服务管理：`linux/deckpilot.sh`

```bash
linux/deckpilot.sh start | stop | restart | status | logs [claude-webui|deckide]
linux/deckpilot.sh uninstall [--purge-data] [--yes]
```

- `start` 会等待健康检查通过后打印访问地址（`http://<LAN-IP>:8787/`、`http://<LAN-IP>:8880/?token=…`）
- `--install-dir <目录>` 或环境变量 `DECKPILOT_INSTALL_DIR` 可指定安装目录（默认 `~/wzxorg`）
- **卸载** `uninstall`：停服务 → 移除 systemd 单元 → 删除安装目录；**默认保留** `~/.claude_web_server` 与 `~/.deckide` 的配置和会话数据，加 `--purge-data` 才一并删除；交互确认 `[y/N]`，非交互须加 `--yes`

---

## 三、Windows 一键安装脚本

PowerShell 脚本（兼容 Windows PowerShell 5.1）。前置要求：git、Python ≥ 3.11、Node.js ≥ 22.13（均**不代装**，见 [docs/windows-prerequisites.md](docs/windows-prerequisites.md)）以及 **自行安装的 claude CLI**（脚本检测不到时只提示 `npm install -g @anthropic-ai/claude-code`，不代装）。

```powershell
git clone https://github.com/wzxorg/deckpilot.git
cd deckpilot
.\windows\install.ps1
```

交互流程与 Linux 一致（逐项询问模型接入配置与访问令牌；回车 / `+` / `-` / 自定义规则相同）。也支持参数非交互（加 `-NonInteractive`，或 stdin 被重定向时自动视为非交互）：

```powershell
.\windows\install.ps1 -DeepSeek -ApiKey sk-xxx -NonInteractive -NoStart
```

| 参数 | 说明 |
|---|---|
| `-InstallDir <目录>` | 安装目录（默认 `%LOCALAPPDATA%\wzxorg`：`claude-webui\`、`deckide-zh\`、`.venv\`、`logs\`、`pids\`、`install.json`） |
| `-DeepSeek` | 一键填入推荐 DeepSeek 接入配置（API Key 仍需另给） |
| `-ApiBaseUrl` / `-ApiKey` | 模型端点 / API Key |
| `-Model` / `-OpusModel` / `-SonnetModel` / `-HaikuModel` / `-Effort` | 模型名映射与推理强度 |
| `-Token <令牌>` | claude-webui 访问令牌（默认随机生成） |
| `-NoStart` | 安装完成后不启动服务 |
| `-NonInteractive` | 非交互模式：不提问，未传的字段沿用旧配置（stdin 被重定向时也自动视为非交互） |
| `-AllowFirewall` | 在 Windows 防火墙放行入站 TCP 8787、8880（需管理员；交互模式下不传也会询问 `[y/N]`） |
| `-ClaudeWebuiDir` / `-DeckideDir` | 使用本地已有源码检出 |
| `-ClaudeWebuiRepo` / `-DeckideRepo` | 源码仓库地址 |

- 配置同样写入 `%USERPROFILE%\.claude_web_server\config.toml`（备份 / 保留 / 覆盖规则与 Linux 相同）；安装目录下生成 `install.json`（路径与 token，供管理脚本读取）
- 服务管理（与 Linux 的 `deckpilot.sh` 对齐）：

  ```powershell
  .\windows\deckpilot.ps1 start | stop | restart | status | logs [claude-webui|deckide]
  .\windows\deckpilot.ps1 uninstall [-PurgeData] [-Yes]
  ```

  后台进程 + pid 文件 + 日志（`<安装目录>\logs\`）；`uninstall` 默认保留 `%USERPROFILE%\.claude_web_server` 与 `%USERPROFILE%\.deckide`，`-PurgeData` 才一并删除，非交互须加 `-Yes`；`-InstallDir` 或环境变量 `DECKPILOT_INSTALL_DIR` 可指定安装目录
- 脚本直接 `node dist\index.js` 运行 deckide（不依赖其自带 CLI）；Windows 上 node-pty 使用预编译包，无需 Visual Studio 编译工具
- 检测到 claude CLI（`claude.exe` 或 npm 的 `claude.cmd`）时，会自动在 `config.toml` 写入 `[claude] bin = "<完整路径>"`（Windows 上 Python 子进程不能直接执行无扩展名的 `claude`）
- **Windows 防火墙默认拦截入站**：交互安装时会询问是否放行 TCP 8787、8880（`[y/N]`，默认否）；非交互用 `-AllowFirewall`，或手动放行（见常见问题）
- 若被 PowerShell 执行策略拦截，可用 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`
- **Skills（技能）**：用户级放 `%USERPROFILE%\.claude_web_server\claude_home\skills\<技能名>\SKILL.md`（所有会话共享），项目级放工作区 `.claude\skills\`；详见[「给 Claude 注入 Skills」](#给-claude-注入-skills技能)

---

## 给 Claude 注入 Skills（技能）

Claude Code 的 Skills 是 `<技能名>/SKILL.md` 形式的目录。claude-webui 启动 `claude` 时使用**隔离的 CLI 配置目录**（`CLAUDE_CONFIG_DIR=<数据目录>/claude_home`），所以技能有两种放法：

| 放法 | 位置 | 适用 |
|---|---|---|
| **项目级**（推荐，随项目走） | 会话工作目录下的 `.claude/skills/<技能名>/SKILL.md` | 所有部署方式通用：Docker 放宿主机 `docker/workspace/.claude/skills/`；一键脚本放 deckide 里打开的工作区目录 |
| **用户级**（该部署所有会话共享） | `<数据目录>/claude_home/skills/<技能名>/SKILL.md` | Docker：宿主机 `docker/skills/`（可用 `.env` 的 `SKILLS_DIR` 改路径）→ 容器内 `/home/dev/.claude_web_server/claude_home/skills/`；Linux 脚本：`~/.claude_web_server/claude_home/skills/`；Windows 脚本：`%USERPROFILE%\.claude_web_server\claude_home\skills\` |

示例（Docker 用户级）：

```bash
mkdir -p docker/skills/my-skill
cat > docker/skills/my-skill/SKILL.md <<'EOF'
---
name: my-skill
description: 这个技能做什么、什么时候用
---
# 技能说明正文
EOF
# 容器内即可见：/home/dev/.claude_web_server/claude_home/skills/my-skill/SKILL.md（新开会话生效）
```

- 注意：`~/.claude/skills/` 对 claude-webui 的会话**不生效**（它的 CLI 配置目录被隔离到 `claude_home`）；想把个人 `~/.claude/skills` 里已有的技能带过来，复制或软链到上表的用户级目录即可
- Docker 启动时 entrypoint 会把数据目录属主调整为容器内 `dev` 用户（uid 1000），宿主机技能目录的属主也会随之变化

## 安全说明与适用范围

- **适用形态与安全边界**：本工具面向**局域网内的批量化部署**（这正是采用 Docker 容器的原因）——可在局域网主机上按容器批量部署多个互相隔离的实例，每个实例有自己的 SSH / Samba 凭据、工作目录与数据卷，对应一个使用者的开发环境；局域网内的电脑、手机、平板通过浏览器 / SSH / Samba 直接访问。**单个实例内部按单用户使用**（claude-webui 为顺序接管语义：同一用户的换设备打开同一会话即接管），多使用者之间靠容器隔离。整体应置于局域网 / VPN 内，由部署网络的防火墙控制边界，**不建议直接暴露公网**
- 访问控制：claude-webui 的 `/api/*` 与 WebSocket 需要访问令牌（`config.toml` 的 `server.token`）；deckide-zh 默认无认证，可另行启用其 Basic 认证；SSH/Samba 凭据由 `.env` 提供（Docker）或本机系统账户（一键脚本）
- 凭据文件：`~/.claude_web_server/config.toml` 含 token 与模型 API Key，脚本生成的权限为 600（容器内 640 root:dev）；`docker/.env` 不要提交到版本库（已在 `.gitignore`）
- 数据备份：claude-webui 的会话历史在 `~/.claude_web_server/claude_home/`（容器为 `claude-webui-data` 卷），`sessions.db` 是会话登记册，两者一起备份

## 常见问题

**为什么 8880 不能改端口？**
deckide-zh 内嵌 claude-webui 的地址 `http://<hostname>:8880` 是编译期常量（CSP 同样写死），改了 iframe 就打不开；所以部署脚本都把 claude-webui 固定在 8880、deckide 在 8787。宿主机侧映射必须保持 `8787:8787`、`8880:8880`。

**改了 `claude-webui.config.toml` 为什么不生效？**
Docker 版是在**构建时**把 `docker/claude-webui.config.toml` 拷进镜像的（`/etc/wzxorg/claude-webui.config.toml`），改宿主机上的文件不会自动进容器。两种做法：

- **重新构建（长期生效）**：改好宿主机上的 `docker/claude-webui.config.toml` → `docker compose ... up -d --build`
- **直接进容器改（快速生效，不用重新构建）**：

  ```bash
  docker compose exec deckpilot nano /etc/wzxorg/claude-webui.config.toml   # 容器内已装 nano / vim
  docker compose -f docker-compose.yml -f docker-compose.ports.yml restart  # 重启容器让新配置生效
  ```

  注意：容器内改动只存在于当前容器，`down` 后重建容器会丢失（回到镜像内版本）；想长期生效请改宿主机文件并重新 build。

Linux 脚本版直接改 `~/.claude_web_server/config.toml` 后 `deckpilot.sh restart` 即可。

**token 忘了 / 想换 token？**
看 `~/.claude_web_server/config.toml` 的 `server.token`（容器用 `docker compose logs | grep 令牌` 或 exec 进容器看 `/etc/wzxorg/claude-webui.config.toml`）；Linux 脚本改 token 可重跑 `./linux/install.sh --token <新值>`（自动备份）。

**Docker 构建慢 / 失败（apt、npm、Node、pip、GitHub 克隆）？**
在 `.env` 里启用国内镜像 build-arg（见上文「国内网络构建加速」）。

**`npm install -g` 报 EACCES？**
系统级 Node 的全局目录普通用户不可写：`npm config set prefix "$HOME/.local"` 并把 `~/.local/bin` 加入 PATH 后重跑（或改用 nvm 管理的 Node）。

**Windows 上 `deckide` 命令行工具不能用？**
所以脚本直接 `node dist\index.js` + 环境变量运行（其自带 CLI 依赖 curl/sleep 等 Unix 命令）。Windows 上 node-pty 有预编译包、不需要 VS 编译工具；若 `npm ci` 失败多为网络/代理问题。

**Windows 上 claude CLI 怎么装？**
脚本不代装：`npm install -g @anthropic-ai/claude-code`（详见 [docs/windows-prerequisites.md](docs/windows-prerequisites.md)）。

**Windows 上本机能访问、其他设备打不开 8787 / 8880？**
Windows 防火墙默认拦截入站。在目标机管理员 PowerShell 放行：

```powershell
New-NetFirewallRule -Name deckpilot-web -DisplayName "deckpilot web (8787,8880)" -Direction Inbound -Protocol TCP -LocalPort 8787,8880 -Action Allow
```

**容器里想装别的命令行工具？**
`docker compose exec deckpilot bash`（默认 root）后 `apt-get update && apt-get install -y <包>`，Python 包直接 `pip install <包>`（镜像内已装 python3-pip 并去掉 PEP 668 限制）；应用本身以 `dev` 用户运行。

## 相关文档

- [docs/linux-prerequisites.md](docs/linux-prerequisites.md) — Linux 前置依赖安装教程
- [docs/windows-prerequisites.md](docs/windows-prerequisites.md) — Windows 前置依赖安装教程
- [wzxorg/claude-webui](https://github.com/wzxorg/claude-webui) — 智能体 Web UI 的说明与配置字段（`config.example.toml`）
- [wzxorg/deckide-zh](https://github.com/wzxorg/deckide-zh) — Web IDE 说明

## 许可证

[Apache License 2.0](LICENSE)。Copyright 2026 wzxorg.
