# deckpilot — Windows 一键安装脚本
# 流程：前置依赖检查 → 收集模型接入配置 → 获取源码 → 构建 → 检查 claude CLI → 写配置 → install.json → 启动
# 不安装 Python / Node.js / git / claude CLI；缺失时只报错/提示，并指向 docs\windows-prerequisites.md
param(
    [string]$InstallDir = "",
    [string]$ClaudeWebuiDir = "",
    [string]$DeckideDir = "",
    [string]$ClaudeWebuiRepo = "https://github.com/wzxorg/claude-webui.git",
    [string]$DeckideRepo = "https://github.com/wzxorg/deckide-zh.git",
    [string]$ApiBaseUrl = "",
    [string]$ApiKey = "",
    [string]$Model = "",
    [string]$OpusModel = "",
    [string]$SonnetModel = "",
    [string]$HaikuModel = "",
    [string]$Effort = "",
    [string]$Token = "",
    [switch]$DeepSeek,
    [switch]$NoStart,
    [switch]$NonInteractive,
    [switch]$AllowFirewall,
    [switch]$Help
)

$ErrorActionPreference = "Continue"
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# ---------- 常量 ----------
$ScriptDir = $PSScriptRoot
$DocPrereq = Join-Path (Split-Path -Parent $PSScriptRoot) "docs\windows-prerequisites.md"
$DeckpilotPs1 = Join-Path $PSScriptRoot "deckpilot.ps1"
$ConfigFile = Join-Path $env:USERPROFILE ".claude_web_server\config.toml"

# 推荐的 DeepSeek 接入配置（wzxorg 确认的默认值；API Key 需用户自备）
$DeepSeekBaseUrl = "https://api.deepseek.com/anthropic"
$DeepSeekModel = "deepseek-flash[1m]"
$DeepSeekOpusModel = "deepseek-v4-pro[1m]"
$DeepSeekSonnetModel = "deepseek-flash[1m]"
$DeepSeekHaikuModel = "deepseek-flash[1m]"
$DeepSeekEffort = "max"

$IsInputRedirected = $true
try { $IsInputRedirected = [Console]::IsInputRedirected } catch {}
$Interactive = (-not $NonInteractive) -and (-not $IsInputRedirected)

$PythonExe = ""
$NodeExe = ""
$NpmCmd = ""
$ClaudeBin = ""
$SourceDir = ""
$ConfigAction = "create"
$FinalToken = ""

# ---------- 输出 / 基础工具 ----------
function Write-Info([string]$msg) { Write-Host "[deckpilot] $msg" -ForegroundColor Cyan }
function Write-WarnMsg([string]$msg) { Write-Host "[deckpilot 警告] $msg" -ForegroundColor Yellow }
function Write-ErrMsg([string]$msg) { Write-Host "[deckpilot 错误] $msg" -ForegroundColor Red }
function Die([string]$msg) { Write-ErrMsg $msg; exit 1 }

function Test-ValidToken([string]$t) {
    if ([string]::IsNullOrEmpty($t)) { return $false }
    if ($t -eq "auto" -or $t -eq "AUTO") { return $false }
    return ($t -match "^[A-Za-z0-9._~-]+$")
}

# ---------- 帮助 ----------
function Show-Usage {
    Write-Host @'
deckpilot Windows 一键安装脚本

用法：
  .\windows\install.ps1 [参数]

参数：
  -InstallDir <目录>        安装目录（默认 %LOCALAPPDATA%\wzxorg；放 claude-webui\、deckide-zh\、.venv\、logs\）
  -ClaudeWebuiDir <目录>    使用本地已有的 claude-webui 检出（不克隆/不拉取）
  -DeckideDir <目录>        使用本地已有的 deckide-zh 检出（不克隆/不拉取）
  -ClaudeWebuiRepo <URL>    claude-webui 源码仓库（默认 https://github.com/wzxorg/claude-webui.git）
  -DeckideRepo <URL>        deckide-zh 源码仓库（默认 https://github.com/wzxorg/deckide-zh.git）
  -ApiBaseUrl <URL>         模型 API 端点（ANTHROPIC_BASE_URL）
  -ApiKey <KEY>             模型 API Key（ANTHROPIC_AUTH_TOKEN）
  -Model <名称>             默认模型（ANTHROPIC_MODEL）
  -OpusModel <名称>         Opus 档模型映射（ANTHROPIC_DEFAULT_OPUS_MODEL）
  -SonnetModel <名称>       Sonnet 档模型映射（ANTHROPIC_DEFAULT_SONNET_MODEL）
  -HaikuModel <名称>        Haiku 档模型映射（ANTHROPIC_DEFAULT_HAIKU_MODEL）
  -Effort <级别>            推理强度（CLAUDE_CODE_EFFORT_LEVEL，如 max）
  -DeepSeek                 一键填入推荐的 DeepSeek 接入配置（端点 + 模型映射 + effort；API Key 仍需另给）
  -Token <TOKEN>            claude-webui 访问令牌（字母/数字/._~-，不能为 auto）；不传则交互询问
  -NoStart                  安装完成后不启动服务
  -NonInteractive           非交互模式：不提问，未传的字段沿用旧配置（stdin 被重定向时也自动视为非交互）
  -AllowFirewall            在 Windows 防火墙放行入站 TCP 8787、8880（需管理员；交互模式下不传也会询问）
  -Help                     显示本帮助

说明：
  - 模型接入项不传时：交互模式逐项提问（回车 = 用默认：有旧配置沿用旧值，否则用推荐 DeepSeek 值；
    + = 用推荐值；- = 留空；其它输入 = 自定义值）；非交互模式未传的字段沿用旧配置
  - 推荐 DeepSeek 值：端点 https://api.deepseek.com/anthropic；ANTHROPIC_MODEL=deepseek-flash[1m]；
    OPUS=deepseek-v4-pro[1m]；SONNET / HAIKU=deepseek-flash[1m]；CLAUDE_CODE_EFFORT_LEVEL=max
  - 本脚本不会安装 Python / Node.js / git / claude CLI；缺少依赖时只报错并指向 docs\windows-prerequisites.md
    （claude CLI 请自行安装：npm install -g @anthropic-ai/claude-code）
  - claude-webui 配置写入 %USERPROFILE%\.claude_web_server\config.toml；文件已存在时先备份，再按需覆盖/保留
  - 重复运行本脚本 = 更新源码并重新构建；已有配置与 token 默认保留
'@
}

if ($Help) { Show-Usage; exit 0 }

# ---------- 参数解析辅助 ----------
$PsSet = @{
    ApiBaseUrl  = $PSBoundParameters.ContainsKey("ApiBaseUrl")
    ApiKey      = $PSBoundParameters.ContainsKey("ApiKey")
    Model       = $PSBoundParameters.ContainsKey("Model")
    OpusModel   = $PSBoundParameters.ContainsKey("OpusModel")
    SonnetModel = $PSBoundParameters.ContainsKey("SonnetModel")
    HaikuModel  = $PSBoundParameters.ContainsKey("HaikuModel")
    Effort      = $PSBoundParameters.ContainsKey("Effort")
    Token       = $PSBoundParameters.ContainsKey("Token")
}

# -DeepSeek：把未显式指定的接入字段填入推荐 DeepSeek 值（视同已传参）
if ($DeepSeek) {
    if (-not $PsSet.ApiBaseUrl)  { $ApiBaseUrl = $DeepSeekBaseUrl;       $PsSet.ApiBaseUrl = $true }
    if (-not $PsSet.Model)       { $Model = $DeepSeekModel;             $PsSet.Model = $true }
    if (-not $PsSet.OpusModel)   { $OpusModel = $DeepSeekOpusModel;     $PsSet.OpusModel = $true }
    if (-not $PsSet.SonnetModel) { $SonnetModel = $DeepSeekSonnetModel; $PsSet.SonnetModel = $true }
    if (-not $PsSet.HaikuModel)  { $HaikuModel = $DeepSeekHaikuModel;   $PsSet.HaikuModel = $true }
    if (-not $PsSet.Effort)      { $Effort = $DeepSeekEffort;           $PsSet.Effort = $true }
}

if ($PsSet.Token -and -not (Test-ValidToken $Token)) {
    Die "-Token 只能包含字母、数字和 . _ ~ -，且不能为空或 auto"
}

# ---------- 前置依赖检查（只检查，不安装） ----------
function Check-Prereqs {
    $problems = New-Object System.Collections.Generic.List[string]

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        $problems.Add("git — 未安装（见 docs\windows-prerequisites.md：winget install --id Git.Git -e 或 git-scm.com）")
    }

    # Python >= 3.11：自动探测 py -3 / python
    $script:PythonExe = ""
    $pyCur = "未找到 Python"
    $cands = @()
    if (Get-Command py -ErrorAction SilentlyContinue) { $cands += @{ Exe = "py"; Pre = @("-3") } }
    if (Get-Command python -ErrorAction SilentlyContinue) { $cands += @{ Exe = "python"; Pre = @() } }
    foreach ($c in $cands) {
        $pyArgs = @($c.Pre) + @("-c", "import sys; print('%d.%d' % sys.version_info[:2]); print(sys.executable)")
        $out = @()
        try { $out = @(& $c.Exe @pyArgs 2>$null) } catch { $out = @() }
        if ($LASTEXITCODE -ne 0 -or $out.Count -lt 2) { continue }
        $ver = [string]$out[0]
        $exe = [string]$out[1]
        $pyCur = "当前为 Python $ver"
        $verOk = $false
        try { $verOk = ([version]$ver -ge [version]"3.11") } catch { $verOk = $false }
        if (-not $verOk) { continue }
        $script:PythonExe = $exe
        break
    }
    if ($script:PythonExe -eq "") {
        $problems.Add("Python ≥ 3.11 — $pyCur（见 docs\windows-prerequisites.md：winget install --id Python.Python.3.12 -e 或 python.org）")
    } else {
        & $script:PythonExe -c "import venv, ensurepip" 2>$null
        if ($LASTEXITCODE -ne 0) {
            $problems.Add("Python venv 模块 — $($script:PythonExe) 无法创建虚拟环境（缺少 venv/ensurepip，建议用官方安装包重装 Python）")
        }
    }

    # Node.js >= 22.13 + npm
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $nodeCmd) {
        $problems.Add("Node.js ≥ 22.13 — 未安装（见 docs\windows-prerequisites.md：winget install --id OpenJS.NodeJS.LTS -e 或 nodejs.org）")
    } else {
        $script:NodeExe = $nodeCmd.Source
        $nv = [string](& $script:NodeExe -v 2>$null)
        $nv = $nv -replace "^v", ""
        $nodeOk = $false
        try { $nodeOk = ([version]$nv -ge [version]"22.13") } catch { $nodeOk = $false }
        if (-not $nodeOk) {
            $problems.Add("Node.js ≥ 22.13 — 当前为 v$nv（deckide-zh 依赖内置 node:sqlite）")
        }
    }
    $npmCmd = Get-Command npm.cmd -ErrorAction SilentlyContinue
    if (-not $npmCmd) { $npmCmd = Get-Command npm -ErrorAction SilentlyContinue }
    if (-not $npmCmd) {
        $problems.Add("npm — 未安装（通常随 Node.js 一起安装）")
    } else {
        $script:NpmCmd = $npmCmd.Source
    }

    if ($problems.Count -gt 0) {
        Write-ErrMsg "前置依赖检查未通过："
        foreach ($p in $problems) { Write-Host "    - $p" -ForegroundColor Red }
        Write-Host ""
        Write-Host "请先按教程安装：$DocPrereq"
        Write-Host "本脚本不会自动安装 Python / Node.js / git；claude CLI 也需自行安装：npm install -g @anthropic-ai/claude-code"
        exit 1
    }
    $pyVer = (& $script:PythonExe --version 2>&1 | Select-Object -First 1)
    $nodeVer = (& $script:NodeExe -v 2>$null | Select-Object -First 1)
    $gitVer = ((& git --version 2>$null | Select-Object -First 1) -replace "^git version ", "")
    Write-Info "前置依赖检查通过：$pyVer / node $nodeVer / git $gitVer"
}

# ---------- 配置读取 / 写入 ----------
function Read-ConfigToken([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return "" }
    foreach ($line in [System.IO.File]::ReadAllLines($path, [System.Text.Encoding]::UTF8)) {
        if ($line -match '^\s*token\s*=\s*"([^"]*)"') { return $Matches[1] }
    }
    return ""
}

function Read-ConfigEnv([string]$path, [string]$key) {
    if (-not (Test-Path -LiteralPath $path)) { return "" }
    $pat = '^\s*' + [regex]::Escape($key) + '\s*=\s*"([^"]*)"'
    foreach ($line in [System.IO.File]::ReadAllLines($path, [System.Text.Encoding]::UTF8)) {
        if ($line -match $pat) { return $Matches[1] }
    }
    return ""
}

function Read-Secret([string]$prompt) {
    $sec = Read-Host -Prompt $prompt -AsSecureString
    if ($null -eq $sec) { return "" }
    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function New-RandomToken {
    $bytes = New-Object byte[] 24
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([Convert]::ToBase64String($bytes).TrimEnd("=").Replace("+", "-").Replace("/", "_"))
}

function ConvertTo-TomlString([string]$s) {
    return $s.Replace("\", "\\").Replace('"', '\"')
}

$Old = @{ Token = ""; BaseUrl = ""; AuthToken = ""; Model = ""; OpusModel = ""; SonnetModel = ""; HaikuModel = ""; Effort = "" }

function Initialize-ConfigState {
    if (Test-Path -LiteralPath $ConfigFile) {
        $Old.Token = Read-ConfigToken $ConfigFile
        $Old.BaseUrl = Read-ConfigEnv $ConfigFile "ANTHROPIC_BASE_URL"
        $Old.AuthToken = Read-ConfigEnv $ConfigFile "ANTHROPIC_AUTH_TOKEN"
        $Old.Model = Read-ConfigEnv $ConfigFile "ANTHROPIC_MODEL"
        $Old.OpusModel = Read-ConfigEnv $ConfigFile "ANTHROPIC_DEFAULT_OPUS_MODEL"
        $Old.SonnetModel = Read-ConfigEnv $ConfigFile "ANTHROPIC_DEFAULT_SONNET_MODEL"
        $Old.HaikuModel = Read-ConfigEnv $ConfigFile "ANTHROPIC_DEFAULT_HAIKU_MODEL"
        $Old.Effort = Read-ConfigEnv $ConfigFile "CLAUDE_CODE_EFFORT_LEVEL"
    }
    $anyArg = $false
    foreach ($k in $PsSet.Keys) { if ($PsSet[$k]) { $anyArg = $true } }

    if (-not (Test-Path -LiteralPath $ConfigFile)) {
        $script:ConfigAction = "create"
    } elseif ($anyArg) {
        $script:ConfigAction = "overwrite"
    } elseif ($Interactive) {
        Write-Host ""
        Write-Host "检测到已有配置：$ConfigFile"
        $ans = Read-Host -Prompt "是否重新生成该配置？（覆盖前自动备份；选 N 则保留现有配置）[y/N]"
        if ($ans -match "^(y|Y|yes|YES)$") { $script:ConfigAction = "overwrite" } else { $script:ConfigAction = "keep" }
    } else {
        $script:ConfigAction = "keep"
    }
}

# 交互提示一个模型接入字段：回车 = 旧值优先否则推荐值；+ = 推荐值；- = 留空；其它 = 自定义
function Read-ModelField([string]$var, [string]$label, [string]$rec, [string]$old) {
    if ($old -ne "") { $hint = "回车沿用现有值：$old；+ 用推荐值：$rec；- 清空；或直接输入自定义值" }
    else { $hint = "回车用推荐值：$rec；- 留空；或直接输入自定义值" }
    $ans = Read-Host -Prompt "  $label $var（$hint）"
    if ($null -eq $ans -or $ans -eq "") { if ($old -ne "") { return $old } else { return $rec } }
    if ($ans -eq "+") { return $rec }
    if ($ans -eq "-") { return "" }
    return $ans
}

function Collect-ModelSettings {
    if ($Interactive) {
        if (-not $PsSet.ApiBaseUrl) { $script:ApiBaseUrl = Read-ModelField "ANTHROPIC_BASE_URL" "模型 API 端点" $DeepSeekBaseUrl $Old.BaseUrl }
        if (-not $PsSet.ApiKey) {
            if ($Old.AuthToken -ne "") { $hint = "输入不回显；回车沿用现有值；- 清空" }
            else { $hint = "输入不回显；回车留空（之后可手工编辑配置）" }
            $v = Read-Secret "  模型 API Key ANTHROPIC_AUTH_TOKEN（$hint）"
            if ($v -eq "") { if ($Old.AuthToken -ne "") { $v = $Old.AuthToken } }
            elseif ($v -eq "-") { $v = "" }
            $script:ApiKey = $v
        }
        if (-not $PsSet.Model) { $script:Model = Read-ModelField "ANTHROPIC_MODEL" "默认模型" $DeepSeekModel $Old.Model }
        if (-not $PsSet.OpusModel) { $script:OpusModel = Read-ModelField "ANTHROPIC_DEFAULT_OPUS_MODEL" "Opus 档模型映射" $DeepSeekOpusModel $Old.OpusModel }
        if (-not $PsSet.SonnetModel) { $script:SonnetModel = Read-ModelField "ANTHROPIC_DEFAULT_SONNET_MODEL" "Sonnet 档模型映射" $DeepSeekSonnetModel $Old.SonnetModel }
        if (-not $PsSet.HaikuModel) { $script:HaikuModel = Read-ModelField "ANTHROPIC_DEFAULT_HAIKU_MODEL" "Haiku 档模型映射" $DeepSeekHaikuModel $Old.HaikuModel }
        if (-not $PsSet.Effort) { $script:Effort = Read-ModelField "CLAUDE_CODE_EFFORT_LEVEL" "推理强度" $DeepSeekEffort $Old.Effort }
    } else {
        # 非交互：未传参数的字段沿用旧配置（新建时旧值为空）
        if (-not $PsSet.ApiBaseUrl) { $script:ApiBaseUrl = $Old.BaseUrl }
        if (-not $PsSet.ApiKey) { $script:ApiKey = $Old.AuthToken }
        if (-not $PsSet.Model) { $script:Model = $Old.Model }
        if (-not $PsSet.OpusModel) { $script:OpusModel = $Old.OpusModel }
        if (-not $PsSet.SonnetModel) { $script:SonnetModel = $Old.SonnetModel }
        if (-not $PsSet.HaikuModel) { $script:HaikuModel = $Old.HaikuModel }
        if (-not $PsSet.Effort) { $script:Effort = $Old.Effort }
        if (-not $PsSet.ApiBaseUrl -and -not $PsSet.ApiKey -and -not $PsSet.Model -and -not $PsSet.OpusModel -and -not $PsSet.SonnetModel -and -not $PsSet.HaikuModel -and -not $PsSet.Effort) {
            if ($script:ConfigAction -eq "overwrite") {
                Write-Info "未提供模型接入配置：模型接入项沿用现有配置中的值"
            } else {
                Write-Info "未提供模型接入配置：配置中保留占位注释，之后可直接编辑 $ConfigFile（或加 -DeepSeek 用推荐 DeepSeek 配置，缺 API Key）"
            }
        }
    }
}

function Collect-TokenSetting {
    if (-not $Interactive -or $PsSet.Token) { return }
    if ($Old.Token -ne "" -and $Old.Token -ne "auto") { $hint = "回车沿用现有值；或直接输入自定义令牌（字母/数字/._~-）" }
    else { $hint = "回车随机生成；或直接输入自定义令牌（字母/数字/._~-）" }
    while ($true) {
        $ans = Read-Secret "  claude-webui 访问令牌 server.token（$hint）"
        if ([string]::IsNullOrEmpty($ans)) { return }
        if (Test-ValidToken $ans) { $script:Token = $ans; $PsSet.Token = $true; return }
        Write-WarnMsg "令牌只能包含字母、数字和 . _ ~ -，且不能是 auto；请重新输入（或直接回车用默认）"
    }
}

function Write-ConfigFile {
    $dir = Split-Path -Parent $ConfigFile
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

    if ($script:ConfigAction -eq "keep") {
        $script:FinalToken = $Old.Token
        if ($Old.Token -eq "auto") {
            $script:FinalToken = ""
            Write-WarnMsg "保留现有配置：token = `"auto`"（每次启动随机）；带 token 的访问地址请查看启动日志"
        } elseif ($Old.Token -eq "") {
            Write-WarnMsg "保留现有配置，但未能从中读取 server.token；访问地址请在 $ConfigFile 中查看"
        } else {
            Write-Info "保留现有配置：$ConfigFile"
        }
        return
    }

    # token 取值优先级：-Token > 旧配置里的 token（非 auto）> 随机生成
    if ($PsSet.Token) { $tok = $Token }
    elseif ($Old.Token -ne "" -and $Old.Token -ne "auto") { $tok = $Old.Token }
    else { $tok = New-RandomToken }
    $script:FinalToken = $tok

    if (Test-Path -LiteralPath $ConfigFile) {
        $bak = "$ConfigFile.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $ConfigFile -Destination $bak
        Write-Info "已备份原配置：$bak"
    }

    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# 由 deckpilot windows/install.ps1 生成（$ts）")
    $lines.Add("# 手工修改后执行 windows/deckpilot.ps1 restart 生效")
    $lines.Add("")
    $lines.Add("[server]")
    $lines.Add('host = "0.0.0.0"      # 监听全部网卡：局域网/VPN 内多设备访问（安全由网络环境负责）')
    $lines.Add('port = 8880           # 固定：deckide-zh 内嵌 claude-webui 的地址写死 8880，请勿修改')
    $lines.Add('token = "' + (ConvertTo-TomlString $tok) + '"')
    $lines.Add("")
    if ($script:ClaudeBin -ne "") {
        $lines.Add("# claude CLI 可执行文件（Windows 上 npm 安装的是 claude.cmd 垫片，写完整路径才能被 claude-webui 直接启动）")
        $lines.Add("[claude]")
        $lines.Add('bin = "' + (ConvertTo-TomlString $script:ClaudeBin) + '"')
        $lines.Add("")
    }
    $lines.Add("# 注入给 claude 子进程（模型 API 端点 / 密钥等）；日志中脱敏")
    $lines.Add("[claude.env]")
    if ($ApiBaseUrl -ne "") { $lines.Add('ANTHROPIC_BASE_URL = "' + (ConvertTo-TomlString $ApiBaseUrl) + '"') }
    if ($ApiKey -ne "") { $lines.Add('ANTHROPIC_AUTH_TOKEN = "' + (ConvertTo-TomlString $ApiKey) + '"') }
    if ($Model -ne "") { $lines.Add('ANTHROPIC_MODEL = "' + (ConvertTo-TomlString $Model) + '"') }
    if ($OpusModel -ne "") { $lines.Add('ANTHROPIC_DEFAULT_OPUS_MODEL = "' + (ConvertTo-TomlString $OpusModel) + '"') }
    if ($SonnetModel -ne "") { $lines.Add('ANTHROPIC_DEFAULT_SONNET_MODEL = "' + (ConvertTo-TomlString $SonnetModel) + '"') }
    if ($HaikuModel -ne "") { $lines.Add('ANTHROPIC_DEFAULT_HAIKU_MODEL = "' + (ConvertTo-TomlString $HaikuModel) + '"') }
    if ($Effort -ne "") { $lines.Add('CLAUDE_CODE_EFFORT_LEVEL = "' + (ConvertTo-TomlString $Effort) + '"') }
    if ($ApiBaseUrl -eq "" -and $ApiKey -eq "") {
        $lines.Add("# 未填写模型 API 端点 / Key：可取消注释并填写")
        $lines.Add('# ANTHROPIC_BASE_URL = "' + $DeepSeekBaseUrl + '"')
        $lines.Add('# ANTHROPIC_AUTH_TOKEN = "sk-..."')
    }
    if ($Model -eq "" -and $OpusModel -eq "" -and $SonnetModel -eq "" -and $HaikuModel -eq "" -and $Effort -eq "") {
        $lines.Add("# 未填写模型名称映射：可取消注释并按需填写（下面是 deckpilot 推荐的 DeepSeek 示例）")
        $lines.Add('# ANTHROPIC_MODEL = "' + $DeepSeekModel + '"')
        $lines.Add('# ANTHROPIC_DEFAULT_OPUS_MODEL = "' + $DeepSeekOpusModel + '"')
        $lines.Add('# ANTHROPIC_DEFAULT_SONNET_MODEL = "' + $DeepSeekSonnetModel + '"')
        $lines.Add('# ANTHROPIC_DEFAULT_HAIKU_MODEL = "' + $DeepSeekHaikuModel + '"')
        $lines.Add('# CLAUDE_CODE_EFFORT_LEVEL = "' + $DeepSeekEffort + '"')
    }
    $content = ($lines -join "`n") + "`n"
    [System.IO.File]::WriteAllText($ConfigFile, $content, (New-Object System.Text.UTF8Encoding($false)))

    # 收紧文件权限（best-effort）：仅当前用户与 Administrators 可访问
    try {
        & icacls.exe $ConfigFile /inheritance:r /grant:r "$($env:USERNAME):F" /grant:r "*S-1-5-32-544:F" 2>$null | Out-Null
    } catch { }

    if ($script:ConfigAction -eq "overwrite") { Write-Info "已覆盖配置：$ConfigFile（原文件已备份）" }
    else { Write-Info "已写入配置：$ConfigFile" }
}

# ---------- 源码获取 ----------
function Resolve-Source([string]$name, [string]$dirArg, [string]$repo, [string]$target, [string]$marker) {
    if ($dirArg -ne "") {
        if (-not (Test-Path -LiteralPath $dirArg -PathType Container)) { Die "$name 本地目录不存在：$dirArg" }
        $abs = (Resolve-Path -LiteralPath $dirArg).Path
        if (-not (Test-Path -LiteralPath (Join-Path $abs $marker))) { Die "$name 本地目录看起来不是源码检出（缺少 $marker）：$abs" }
        $script:SourceDir = $abs
        Write-Info "$name：使用本地目录 $abs"
        return
    }
    if (Test-Path -LiteralPath $target) {
        if (Test-Path -LiteralPath (Join-Path $target ".git")) {
            Write-Info "$name：更新已有检出（git pull --ff-only）…"
            & git -C $target pull --ff-only
            if ($LASTEXITCODE -ne 0) { Write-WarnMsg "$name：更新失败（网络不可用？），继续使用现有代码" }
        } else {
            Die "目录已存在但不是 git 仓库：$target（请移走该目录，或用对应 -ClaudeWebuiDir / -DeckideDir 参数指定本地检出处）"
        }
    } else {
        Write-Info "$name：克隆 $repo → $target"
        & git clone $repo $target
        if ($LASTEXITCODE -ne 0) { Die "$name 克隆失败：$repo" }
    }
    $script:SourceDir = $target
}

# ---------- 构建 ----------
function Build-All {
    $venvPy = Join-Path $VenvDir "Scripts\python.exe"
    Write-Info "准备 Python 虚拟环境：$VenvDir"
    if (-not (Test-Path -LiteralPath $venvPy)) {
        & $script:PythonExe -m venv $VenvDir
        if ($LASTEXITCODE -ne 0) { Die "创建虚拟环境失败：$VenvDir" }
    }

    Write-Info "安装 claude-webui（pip install -e）…"
    & $venvPy -m pip install --disable-pip-version-check -e $ClaudeWebuiDir
    if ($LASTEXITCODE -ne 0) { Die "claude-webui 安装失败（pip install -e）" }

    Write-Info "构建 claude-webui 前端（npm ci && npm run build）…"
    Push-Location (Join-Path $ClaudeWebuiDir "webui")
    try {
        & $script:NpmCmd ci --no-audit --no-fund
        if ($LASTEXITCODE -ne 0) { Die "claude-webui 前端构建失败（npm ci）" }
        & $script:NpmCmd run build
        if ($LASTEXITCODE -ne 0) { Die "claude-webui 前端构建失败（npm run build）" }
    } finally { Pop-Location }

    Write-Info "构建 deckide-zh（npm ci && npm run build）…"
    Push-Location $DeckideDir
    try {
        & $script:NpmCmd ci --no-audit --no-fund
        if ($LASTEXITCODE -ne 0) { Die "deckide-zh 构建失败（npm ci；检查网络/代理，Windows 上 node-pty 走预编译无需 VS 编译工具）" }
        & $script:NpmCmd run build
        if ($LASTEXITCODE -ne 0) { Die "deckide-zh 构建失败（npm run build）" }
    } finally { Pop-Location }

    Write-Info "构建完成"
}

# ---------- claude CLI（不代装，只检查+提示） ----------
# 解析出可被 CreateProcess 直接执行的 claude 路径：优先 .exe，其次 npm 的 .cmd 垫片。
# Windows 上 Python 子进程直接执行无扩展名的 "claude" 找不到 claude.cmd，
# 所以要在生成的 config.toml 里写 [claude] bin = "<完整路径>"。
function Resolve-ClaudeExe {
    $cands = @()
    try { $cands += @(Get-Command claude -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source }) } catch { }
    try { $cands += @(where.exe claude 2>$null) } catch { }
    foreach ($p in $cands) { if ($p -and $p -match '\.exe$' -and (Test-Path -LiteralPath $p)) { return $p } }
    foreach ($p in $cands) { if ($p -and $p -match '\.cmd$' -and (Test-Path -LiteralPath $p)) { return $p } }
    return ""
}

function Check-ClaudeCli {
    $exe = Resolve-ClaudeExe
    if ($exe -ne "") {
        $script:ClaudeBin = $exe
        Write-Info "claude CLI：$exe"
        return
    }
    $cmd = Get-Command claude -ErrorAction SilentlyContinue
    if ($cmd) {
        $script:ClaudeBin = $cmd.Source
        Write-Info "claude CLI：$($cmd.Source)"
        return
    }
    Write-WarnMsg "未检测到 claude CLI。本脚本不代装它，请自行安装（需要 npm）："
    Write-WarnMsg "    npm install -g @anthropic-ai/claude-code"
    Write-WarnMsg "    （若已安装但找不到，请确认 npm 全局目录 %APPDATA%\npm 在 PATH 中）"
    Write-WarnMsg "未安装前 claude-webui 无法创建会话；装好后重跑本脚本即可。"
}

# ---------- Windows 防火墙放行 ----------
function Add-FirewallRules {
    # 放行入站 TCP 8787（deckide）与 8880（claude-webui）；需要管理员权限
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-WarnMsg "需要管理员权限才能添加防火墙规则；请用管理员 PowerShell 重跑，或手动执行："
        Write-WarnMsg '    New-NetFirewallRule -Name deckpilot-web -DisplayName "deckpilot web (8787,8880)" -Direction Inbound -Protocol TCP -LocalPort 8787,8880 -Action Allow'
        return $false
    }
    try {
        Get-NetFirewallRule -Name "deckpilot-web" -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
        New-NetFirewallRule -Name "deckpilot-web" -DisplayName "deckpilot web (8787,8880)" -Direction Inbound -Protocol TCP -LocalPort 8787,8880 -Action Allow | Out-Null
        Write-Info "已在 Windows 防火墙放行入站 TCP 8787、8880（规则名：deckpilot-web）"
        return $true
    } catch {
        Write-WarnMsg "添加防火墙规则失败：$($_.Exception.Message)"
        Write-WarnMsg '    可手动执行：New-NetFirewallRule -Name deckpilot-web -DisplayName "deckpilot web (8787,8880)" -Direction Inbound -Protocol TCP -LocalPort 8787,8880 -Action Allow'
        return $false
    }
}

# ---------- install.json ----------
function Write-InstallInfo {
    $info = [ordered]@{
        install_dir      = $InstallDir
        claude_webui_dir = $ClaudeWebuiDir
        deckide_dir      = $DeckideDir
        venv_dir         = $VenvDir
        python_exe       = (Join-Path $VenvDir "Scripts\python.exe")
        node_exe         = $script:NodeExe
        claude_bin       = $script:ClaudeBin
        token            = $script:FinalToken
    }
    $json = $info | ConvertTo-Json
    [System.IO.File]::WriteAllText((Join-Path $InstallDir "install.json"), $json, (New-Object System.Text.UTF8Encoding($false)))
}

# ---------- 主流程 ----------
Check-Prereqs

if ($InstallDir -eq "") { $InstallDir = Join-Path $env:LOCALAPPDATA "wzxorg" }
if (-not (Test-Path -LiteralPath $InstallDir)) { New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null }
$InstallDir = (Resolve-Path -LiteralPath $InstallDir).Path

Initialize-ConfigState
if ($script:ConfigAction -ne "keep") {
    Collect-ModelSettings
    Collect-TokenSetting
}

Resolve-Source "claude-webui" $ClaudeWebuiDir $ClaudeWebuiRepo (Join-Path $InstallDir "claude-webui") "pyproject.toml"
$ClaudeWebuiDir = $script:SourceDir
Resolve-Source "deckide-zh" $DeckideDir $DeckideRepo (Join-Path $InstallDir "deckide-zh") "package.json"
$DeckideDir = $script:SourceDir

$VenvDir = Join-Path $InstallDir ".venv"
Build-All
Check-ClaudeCli
Write-ConfigFile
Write-InstallInfo

# 启动
$startResult = "未启动"
$doStart = $true
if ($NoStart) {
    $doStart = $false
} elseif ($Interactive) {
    $ans = Read-Host -Prompt "现在启动服务？[Y/n]"
    if ($ans -match "^(n|N|no|NO)$") { $doStart = $false }
}
if ($doStart) {
    Write-Info "启动服务（如已在运行则重启以加载新构建）…"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $DeckpilotPs1 -Action restart -InstallDir $InstallDir
    if ($LASTEXITCODE -eq 0) { $startResult = "已启动" }
    else { $startResult = "启动未完全成功（用 deckpilot.ps1 status / logs 排查）" }
} else {
    Write-Info "已跳过启动。之后可运行：windows\deckpilot.ps1 start"
}

# 防火墙放行：-AllowFirewall 直接放行；交互模式询问 [y/N]；非交互未指定则只提示
$fwState = "未放行（其他设备访问需放行 TCP 8787、8880，见 README 常见问题）"
if ($AllowFirewall) {
    if (Add-FirewallRules) { $fwState = "已放行 TCP 8787、8880（规则 deckpilot-web）" }
    else { $fwState = "未放行（见上方提示）" }
} elseif ($Interactive) {
    $ans = Read-Host -Prompt "是否在 Windows 防火墙放行 TCP 8787、8880（供局域网内其他设备访问）？[y/N]"
    if ($ans -match "^(y|Y|yes|YES)$") {
        if (Add-FirewallRules) { $fwState = "已放行 TCP 8787、8880（规则 deckpilot-web）" }
        else { $fwState = "未放行（见上方提示）" }
    }
} else {
    $fwState = "未放行（非交互未指定；可加 -AllowFirewall，或见 README 常见问题手动放行）"
}

Write-Host ""
Write-Info "安装完成"
Write-Host "  安装目录 : $InstallDir"
Write-Host "  配置文件 : $ConfigFile"
Write-Host "  运行模式 : 后台进程（windows\deckpilot.ps1 管理）"
Write-Host "  服务状态 : $startResult"
Write-Host "  防火墙   : $fwState"
Write-Host "  管理命令 : windows\deckpilot.ps1 start | stop | restart | status | logs | uninstall"
