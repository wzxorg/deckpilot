# deckpilot — Windows 服务管理（start | stop | restart | status | logs | uninstall）
# 路径信息来自 <安装目录>\install.json（由 windows\install.ps1 生成）
param(
    [Parameter(Position = 0)][string]$Action = "",
    [Parameter(Position = 1)][string]$Target = "",
    [string]$InstallDir = "",
    [switch]$PurgeData,
    [switch]$Yes,
    [switch]$Help
)

$ErrorActionPreference = "Continue"
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

function Write-Info([string]$msg) { Write-Host "[deckpilot] $msg" -ForegroundColor Cyan }
function Write-WarnMsg([string]$msg) { Write-Host "[deckpilot 警告] $msg" -ForegroundColor Yellow }
function Write-ErrMsg([string]$msg) { Write-Host "[deckpilot 错误] $msg" -ForegroundColor Red }
function Die([string]$msg) { Write-ErrMsg $msg; exit 1 }

function Show-Usage {
    Write-Host @'
用法：windows\deckpilot.ps1 [参数] <命令>

命令：
  start                 启动 claude-webui 与 deckide-zh，等待就绪并打印访问地址
  stop                  停止两个服务
  restart               重启两个服务
  status                查看运行状态与访问地址
  logs [服务名]         跟踪日志（服务名：claude-webui | deckide；缺省看两个）
  uninstall [-PurgeData] [-Yes]
                        卸载清理：停服务、删除安装目录（源码 / .venv / logs 等）；
                        默认保留 %USERPROFILE%\.claude_web_server 与 %USERPROFILE%\.deckide 的配置和会话数据，
                        -PurgeData 一并删除；非交互模式必须加 -Yes 确认

参数：
  -InstallDir <目录>    安装目录（默认 %LOCALAPPDATA%\wzxorg；也可用环境变量 DECKPILOT_INSTALL_DIR 指定）
  -Help                 显示本帮助
'@
}

if ($Help) { Show-Usage; exit 0 }
if ($Action -eq "" -or $Action -eq "help") { Show-Usage; exit 1 }

if ($InstallDir -eq "") {
    if ($env:DECKPILOT_INSTALL_DIR) { $InstallDir = $env:DECKPILOT_INSTALL_DIR }
    else { $InstallDir = Join-Path $env:LOCALAPPDATA "wzxorg" }
}

$InstallInfoPath = Join-Path $InstallDir "install.json"
if (-not (Test-Path -LiteralPath $InstallInfoPath)) {
    Die "未找到 $InstallInfoPath；请先运行 windows\install.ps1 安装"
}
$info = Get-Content -LiteralPath $InstallInfoPath -Raw -Encoding UTF8 | ConvertFrom-Json

$ClaudeWebuiDir = [string]$info.claude_webui_dir
$DeckideDir = [string]$info.deckide_dir
$VenvPython = [string]$info.python_exe
$NodeExe = [string]$info.node_exe
$ClaudeBin = [string]$info.claude_bin
$Token = [string]$info.token

$UserHome = $env:USERPROFILE
$LogDir = Join-Path $InstallDir "logs"
$PidDir = Join-Path $InstallDir "pids"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
New-Item -ItemType Directory -Force -Path $PidDir | Out-Null
$ClaudePidFile = Join-Path $PidDir "claude-webui.pid"
$DeckidePidFile = Join-Path $PidDir "deckide.pid"

# ---------- 通用工具 ----------
function Get-ChildPath {
    $dirs = @()
    if ($ClaudeBin -ne "") { $dirs += (Split-Path -Parent $ClaudeBin) }
    if ($NodeExe -ne "") { $dirs += (Split-Path -Parent $NodeExe) }
    $uniq = @($dirs | Where-Object { $_ -ne "" } | Select-Object -Unique)
    if ($uniq.Count -gt 0) { return (($uniq -join ";") + ";" + $env:PATH) }
    return $env:PATH
}

function Test-HttpOk([string]$url, [hashtable]$headers = $null) {
    try {
        $req = [System.Net.HttpWebRequest]::Create($url)
        $req.Timeout = 2000
        $req.Proxy = $null
        if ($headers) { foreach ($k in $headers.Keys) { $req.Headers.Add($k, $headers[$k]) } }
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $resp.Close()
        return ($code -eq 200)
    } catch {
        return $false
    }
}

function Test-ClaudeHealthy {
    if ($Token -ne "") { return (Test-HttpOk "http://127.0.0.1:8880/api/health" @{ Authorization = "Bearer $Token" }) }
    return (Test-HttpOk "http://127.0.0.1:8880/")
}

function Test-DeckideHealthy {
    return (Test-HttpOk "http://127.0.0.1:8787/health")
}

function Wait-Healthy([int]$tries = 60) {
    $c = $false
    $d = $false
    for ($i = 0; $i -lt $tries; $i++) {
        $c = Test-ClaudeHealthy
        $d = Test-DeckideHealthy
        if ($c -and $d) { return $true }
        Start-Sleep -Seconds 1
    }
    if (-not $c) { Write-WarnMsg "claude-webui（8880）未就绪（查看日志：windows\deckpilot.ps1 logs claude-webui）" }
    if (-not $d) { Write-WarnMsg "deckide-zh（8787）未就绪（查看日志：windows\deckpilot.ps1 logs deckide）" }
    return $false
}

function Get-LanIp {
    try {
        $ips = [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) |
            Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and -not $_.IPAddressToString.StartsWith("127.") }
        $first = $ips | Select-Object -First 1
        if ($first) { return $first.IPAddressToString }
    } catch { }
    return ""
}

function Show-Urls {
    $ip = Get-LanIp
    if ($ip -eq "") { $ip = "<本机IP>" }
    Write-Host "  deckide      : http://${ip}:8787/"
    if ($Token -ne "") {
        Write-Host "  claude-webui : http://${ip}:8880/?token=$Token"
    } else {
        Write-Host "  claude-webui : http://${ip}:8880/（token 为 auto 或未记录：请见配置或启动日志）"
    }
}

function Get-PidFromFile([string]$file) {
    if (-not (Test-Path -LiteralPath $file)) { return 0 }
    $txt = @(Get-Content -LiteralPath $file -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($txt.Count -eq 0) { return 0 }
    $n = 0
    if ([int]::TryParse(([string]$txt[0]).Trim(), [ref]$n)) { return $n }
    return 0
}

function Test-PidAlive([int]$procId) {
    if ($procId -le 0) { return $false }
    return ($null -ne (Get-Process -Id $procId -ErrorAction SilentlyContinue))
}

function Test-PortInUse([int]$port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect("127.0.0.1", $port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(300, $false)) {
            $client.EndConnect($iar)
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

# ---------- 启停 ----------
function Start-Pair {
    $cAlive = Test-PidAlive (Get-PidFromFile $ClaudePidFile)
    $dAlive = Test-PidAlive (Get-PidFromFile $DeckidePidFile)
    if ($cAlive -or $dAlive) {
        Write-Info "服务已在运行，跳过启动"
        return $true
    }
    Remove-Item -LiteralPath $ClaudePidFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $DeckidePidFile -Force -ErrorAction SilentlyContinue

    $busy = $false
    if (Test-PortInUse 8880) { Write-WarnMsg "端口 8880 已被其他进程占用"; $busy = $true }
    if (Test-PortInUse 8787) { Write-WarnMsg "端口 8787 已被其他进程占用"; $busy = $true }
    if ($busy) { return $false }

    $savedPath = $env:PATH
    $env:PATH = Get-ChildPath
    try {
        Write-Info "启动 claude-webui（后台）…"
        $p1 = Start-Process -FilePath $VenvPython -ArgumentList @("-m", "claude_web_server") -WorkingDirectory $ClaudeWebuiDir -WindowStyle Hidden `
            -RedirectStandardOutput (Join-Path $LogDir "claude-webui.out.log") -RedirectStandardError (Join-Path $LogDir "claude-webui.err.log") -PassThru
        [System.IO.File]::WriteAllText($ClaudePidFile, [string]$p1.Id)

        $env:PORT = "8787"
        $env:HOST = "0.0.0.0"
        $env:DECKIDE_DATA_DIR = Join-Path $UserHome ".deckide"
        $env:DEFAULT_ROOT = $UserHome
        Write-Info "启动 deckide-zh（后台）…"
        $p2 = Start-Process -FilePath $NodeExe -ArgumentList @("dist\index.js") -WorkingDirectory $DeckideDir -WindowStyle Hidden `
            -RedirectStandardOutput (Join-Path $LogDir "deckide.out.log") -RedirectStandardError (Join-Path $LogDir "deckide.err.log") -PassThru
        [System.IO.File]::WriteAllText($DeckidePidFile, [string]$p2.Id)
    } finally {
        $env:PATH = $savedPath
    }
    return $true
}

function Stop-One([string]$name, [string]$pidFile) {
    $procId = Get-PidFromFile $pidFile
    if ($procId -le 0 -or -not (Test-PidAlive $procId)) {
        Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
        return $false
    }
    # 连子进程树一起结束（claude 会话 / 终端 PTY 子进程）
    & taskkill.exe /PID $procId /T /F 2>$null | Out-Null
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    Write-Info "已停止 $name（pid $procId）"
    return $true
}

function Invoke-Start {
    if (-not (Start-Pair)) { Die "启动失败" }
    Write-Info "等待服务就绪…"
    if (Wait-Healthy 60) {
        Write-Info "服务已就绪，访问地址："
        Show-Urls
    } else {
        Write-ErrMsg "服务未能全部就绪"
        exit 1
    }
}

function Invoke-Stop {
    $a = Stop-One "claude-webui" $ClaudePidFile
    $b = Stop-One "deckide" $DeckidePidFile
    if ($a -or $b) { Write-Info "已停止" } else { Write-Info "服务未在运行" }
}

function Invoke-Status {
    Write-Info "运行模式：后台进程（安装目录：$InstallDir）"
    foreach ($name in @("claude-webui", "deckide")) {
        if ($name -eq "claude-webui") {
            $procId = Get-PidFromFile $ClaudePidFile
            $state = if (Test-PidAlive $procId) { "运行中（pid $procId）" } else { "未运行" }
            if (Test-ClaudeHealthy) { $state += "，8880 就绪" } else { $state += "，8880 无响应" }
        } else {
            $procId = Get-PidFromFile $DeckidePidFile
            $state = if (Test-PidAlive $procId) { "运行中（pid $procId）" } else { "未运行" }
            if (Test-DeckideHealthy) { $state += "，8787 就绪" } else { $state += "，8787 无响应" }
        }
        Write-Host ("  {0,-13}: {1}" -f $name, $state)
    }
    Show-Urls
}

function Invoke-Logs {
    $svc = $Target
    if ($svc -notin @("", "claude-webui", "deckide")) {
        Die "未知服务名：$svc（可选：claude-webui | deckide）"
    }
    $files = @()
    if ($svc -eq "") {
        $files = @(
            (Join-Path $LogDir "claude-webui.out.log"), (Join-Path $LogDir "claude-webui.err.log"),
            (Join-Path $LogDir "deckide.out.log"), (Join-Path $LogDir "deckide.err.log")
        )
    } else {
        $files = @((Join-Path $LogDir "$svc.out.log"), (Join-Path $LogDir "$svc.err.log"))
    }
    $existing = @($files | Where-Object { Test-Path -LiteralPath $_ })
    if ($existing.Count -eq 0) { Die "日志文件不存在：$($files -join ', ')" }
    Get-Content -LiteralPath $existing -Wait -Tail 50
}

function Invoke-Uninstall {
    # 安全护栏：只清理 $env:LOCALAPPDATA 或 $env:USERPROFILE 下的安装目录，且不能是目录本身
    $norm = $InstallDir.TrimEnd("\")
    $localApp = ([string]$env:LOCALAPPDATA).TrimEnd("\")
    $userProf = ([string]$env:USERPROFILE).TrimEnd("\")
    if ($norm -eq "" -or $norm -eq $localApp -or $norm -eq $userProf) {
        Die "安装目录异常（$InstallDir），拒绝清理"
    }
    $under = $norm.StartsWith($localApp + "\", [System.StringComparison]::OrdinalIgnoreCase) -or `
             $norm.StartsWith($userProf + "\", [System.StringComparison]::OrdinalIgnoreCase)
    if (-not $under) {
        Die "安装目录不在 `$env:LOCALAPPDATA 或 `$env:USERPROFILE 下（$InstallDir），为安全起见拒绝自动删除"
    }

    $dataDir = Join-Path $UserHome ".claude_web_server"
    $deckideData = Join-Path $UserHome ".deckide"

    Write-Host "将执行清理："
    Write-Host "  1) 停止服务"
    Write-Host "  2) 删除安装目录：$InstallDir（源码 / .venv / logs / pids / install.json）"
    if ($ClaudeWebuiDir -ne "" -and -not $ClaudeWebuiDir.StartsWith($norm + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "     · 外部源码目录保留不动：$ClaudeWebuiDir"
    }
    if ($DeckideDir -ne "" -and -not $DeckideDir.StartsWith($norm + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "     · 外部源码目录保留不动：$DeckideDir"
    }
    if ($PurgeData) {
        Write-Host "  3) 删除配置与会话数据：$dataDir、$deckideData"
    } else {
        Write-Host "  3) 保留配置与会话数据：$dataDir、$deckideData（加 -PurgeData 可一并删除）"
    }

    if (-not $Yes) {
        $isRedirected = $true
        try { $isRedirected = [Console]::IsInputRedirected } catch { }
        if ($isRedirected) { Die "非交互模式需要加 -Yes 确认卸载" }
        $ans = Read-Host -Prompt "确认卸载？[y/N]"
        if ($ans -notmatch "^(y|Y|yes|YES)$") { Write-Info "已取消"; return }
    }

    # 1) 停服务
    $a = Stop-One "claude-webui" $ClaudePidFile
    $b = Stop-One "deckide" $DeckidePidFile
    if (-not ($a -or $b)) { Write-Info "服务未在运行" }

    # 2) 删除安装目录
    Remove-Item -LiteralPath $InstallDir -Recurse -Force
    Write-Info "已删除安装目录：$InstallDir"

    # 3) 配置与会话数据
    if ($PurgeData) {
        foreach ($d in @($dataDir, $deckideData)) {
            if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
        }
        Write-Info "已删除配置与会话数据：$dataDir、$deckideData"
    } else {
        Write-Info "已保留配置与会话数据：$dataDir、$deckideData（需要时手工删除，或卸载时加 -PurgeData）"
    }
    Write-Info "卸载完成"
}

switch ($Action.ToLower()) {
    "start"     { Invoke-Start }
    "stop"      { Invoke-Stop }
    "restart"   { Invoke-Stop; Start-Sleep -Seconds 1; Invoke-Start }
    "status"    { Invoke-Status }
    "logs"      { Invoke-Logs }
    "uninstall" { Invoke-Uninstall }
    default     { Write-ErrMsg "未知命令：$Action"; Show-Usage; exit 1 }
}
