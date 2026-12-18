# Windows 前置依赖安装教程（Python / Node.js / Git 等）

deckpilot 的 Windows 安装脚本（`windows\install.ps1`）**不会自动安装 Python、Node.js、git，也不会代装 claude CLI**。
运行脚本前请先按下文教程装好依赖；脚本启动时会检查这些依赖，缺失时只报错并指向本文件。

## 需要什么

| 依赖 | 版本要求 | 用途 |
|---|---|---|
| git | 任意较新版本 | 克隆 / 更新 claude-webui、deckide-zh 源码 |
| Python | ≥ 3.11（官方安装包，带 venv / ensurepip） | 运行 claude-webui 后端（`pip install -e .`） |
| Node.js | ≥ 22.13（推荐 22 LTS 或更新版本） | 运行 deckide-zh（依赖内置 `node:sqlite`）与前端构建 |
| npm | 随 Node.js 一起安装 | 前端依赖安装与构建 |
| claude CLI | 最新版（**自行安装**） | claude-webui 创建会话时调用；脚本检测不到时只提示，不代装：`npm install -g @anthropic-ai/claude-code` |

> 为什么 Node 要 ≥ 22.13：deckide-zh 使用 Node 内置的 `node:sqlite` 模块；22.5–22.12 仍需实验性 flag，22.13 起默认可用。
>
> Windows 上 node-pty 自带 `win32-x64` / `win32-arm64` 预编译包，**不需要** Visual Studio / 编译工具。

## 安装（PowerShell）

### 方式 A：winget（Windows 10 1809+ / Windows Server 2019+ 带 App Installer 时）

```powershell
winget install --id Git.Git -e
winget install --id Python.Python.3.12 -e
winget install --id OpenJS.NodeJS.LTS -e
```

### 方式 B：官方安装包

- Git：<https://git-scm.com/download/win>
- Python：<https://www.python.org/downloads/windows/>（安装时勾选 **Add python.exe to PATH**）
- Node.js：<https://nodejs.org/>（下载 22 LTS 或更新版本）

装完请**重新打开终端**，让 PATH 生效。

## claude CLI（需要自己装）

`install.ps1` 检测不到 `claude` 时只会提示，**不会代替你安装**。请自行执行：

```powershell
npm install -g @anthropic-ai/claude-code
claude --version
```

- 若提示找不到 `claude`：确认 npm 全局 bin 目录在 PATH 中（默认 `%APPDATA%\npm`，可用 `npm config get prefix` 查看），或重开终端。
- 若 `npm install -g` 报权限错误：用管理员终端，或 `npm config set prefix "$env:APPDATA\npm"` 后重试。
- npm 安装的 `claude` 是 `claude.cmd` 垫片；`windows\install.ps1` 检测到后会自动在 `%USERPROFILE%\.claude_web_server\config.toml` 里写入 `[claude] bin = "<claude.cmd 的完整路径>"`，保证 claude-webui 能正常启动它（手动编辑配置时别删掉这一段）。

## 验证

```powershell
git --version
python --version            # ≥ 3.11；也可以 py -3 --version
python -c "import venv, ensurepip"
node -v                     # ≥ v22.13.0
npm -v
claude --version            # 自行安装 claude CLI 后验证
```

全部通过后，回到 deckpilot 目录运行 `.\windows\install.ps1`。

若提示脚本被执行策略禁止（如「无法加载文件，因为在此系统上禁止运行脚本」），可临时绕过：

```powershell
powershell -ExecutionPolicy Bypass -File .\windows\install.ps1
```

## 常见问题

- **脚本说 Python / Node 找不到**：装完 Python / Node 后重开终端（PATH 需要刷新）；脚本同时支持 `py -3`（Python 启动器）与 `python`。
- **系统里有多个 Python**：脚本会依次尝试 `py -3` 与 `python`，选第一个 ≥ 3.11 且带 venv/ensurepip 的解释器。
- **公司代理 / 网络慢**：`git clone`、`npm ci` 走你的代理设置；`pip` 可用环境变量 `PIP_INDEX_URL` 指定镜像。
