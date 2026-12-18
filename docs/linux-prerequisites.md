# Linux 前置依赖安装教程（Python / Node.js 等）

deckpilot 的 Linux 安装脚本（`linux/install.sh`）**不会自动安装 Python 和 Node.js**。
运行脚本前请先按下文教程装好依赖；脚本启动时会检查这些依赖，缺失时只报错并指向本文件。

## 需要什么

| 依赖 | 版本要求 | 用途 |
|---|---|---|
| git | 任意较新版本 | 克隆 / 更新 claude-webui、deckide-zh 源码 |
| curl | 任意较新版本 | 启动时健康检查 |
| make / g++ | 任意较新版本（`build-essential`） | 编译 deckide-zh 依赖的原生模块 node-pty（node-gyp 需要 make、g++、python3） |
| Python | ≥ 3.11，且带 `venv`（含 ensurepip） | 运行 claude-webui 后端（`pip install -e .`） |
| Node.js | ≥ 22.13（推荐 22 LTS） | 运行 deckide-zh（依赖内置 `node:sqlite`）与前端构建 |
| npm | 随 Node.js 一起安装 | 前端依赖安装与构建 |
| claude CLI | 最新版（可选） | claude-webui 创建会话时调用；`install.sh` 检测到缺失会询问是否用 npm 全局安装（非交互模式默认自动安装） |

> 为什么 Node 要 ≥ 22.13：deckide-zh 使用 Node 内置的 `node:sqlite` 模块；22.5–22.12 仍需实验性 flag，22.13 起默认可用。

## Ubuntu / Debian

### 1. 基础工具（git / curl / 编译工具）

```bash
sudo apt-get update
sudo apt-get install -y git curl build-essential
```

> `build-essential` 提供 make / g++：`npm ci` 安装 deckide-zh 的依赖时，node-pty（终端模块）需要在本机编译原生代码，没有它会报 `not found: make` 导致构建失败。

### 2. Python ≥ 3.11（含 venv）

**Ubuntu 24.04 / Debian 12 及以上**（系统自带 3.11+）：

```bash
sudo apt-get install -y python3 python3-venv
```

**Ubuntu 22.04**（系统自带 3.10，需要额外装 3.11）：

```bash
sudo apt-get install -y software-properties-common
sudo add-apt-repository -y ppa:deadsnakes/ppa
sudo apt-get update
sudo apt-get install -y python3.11 python3.11-venv
```

装完后系统里会有 `python3.11` 命令；`install.sh` 会自动探测 `python3` / `python3.13` / `python3.12` / `python3.11`，也可以用 `--python /usr/bin/python3.11` 显式指定。

> 不要替换系统默认的 `python3`（会影响 apt 等系统工具）。

### 3. Node.js ≥ 22.13

二选一：

**方式 A：NodeSource 源（系统级安装，最简单）**

```bash
curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
sudo apt-get install -y nodejs
node -v    # 应为 v22.13.0 或更高
```

**方式 B：nvm（装到用户目录，不需要 sudo，`npm install -g` 也可写）**

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
source ~/.nvm/nvm.sh
nvm install 22
node -v
```

> 若 `raw.githubusercontent.com` 访问不稳定，改用方式 A（NodeSource）即可。

### 4. claude CLI（可选）

`install.sh` 检测不到 `claude` 时会询问是否自动执行 `npm install -g @anthropic-ai/claude-code`；也可以自己提前装：

```bash
npm install -g @anthropic-ai/claude-code
claude --version
```

若 `npm install -g` 报 `EACCES`（Node 是系统级装的，全局目录 `/usr` 普通用户不可写）：

```bash
npm config set prefix "$HOME/.local"
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

（或者改用上面方式 B 的 nvm。）

## 其他发行版

- **Fedora**：`sudo dnf install -y git curl make gcc-c++ python3 python3-pip`；Node 22 用 NodeSource 的 Fedora 脚本或 nvm。
- 只要下面「验证」一节的命令都通过即可，不限于 Debian 系。

## 验证

```bash
git --version
curl --version | head -1
make --version | head -1
g++ --version | head -1
python3 --version                      # 或实际使用的 python3.11 等
python3 -c 'import venv, ensurepip'    # 无输出即正常（Ubuntu 22.04 请把 python3 换成 python3.11）
node -v                                # ≥ v22.13.0
npm -v
claude --version                       # 可选
```

全部通过后，回到 deckpilot 目录运行 `./linux/install.sh`。
