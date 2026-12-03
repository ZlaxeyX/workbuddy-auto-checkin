<#
.SYNOPSIS
    注册 / 卸载 WorkBuddy 每日积分自动领取的 Windows 计划任务。

.DESCRIPTION
    注册两条每日任务（幂等，重复执行不会重复领积分）：
      主任务  默认 10:00   <前缀>-主签到
      补签    默认 21:00   <前缀>-补签
    勾选 “StartWhenAvailable”，因此错过时间点（如当时电脑关机）会在下次开机后自动补跑。

    时间的**唯一真源是 config.json 的 schedule 段**：不传 -PrimaryTime / -RetryTime 时，
    本脚本会自动读取 config.json。因此日常改时间建议直接用：
        python checkin.py --set-time 10:00      (改配置 + 自动同步计划任务)

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File install_task.ps1                  # 用 config.json 里的时间
    powershell -ExecutionPolicy Bypass -File install_task.ps1 -PrimaryTime 08:30 -RetryTime 20:30
    powershell -ExecutionPolicy Bypass -File install_task.ps1 -RunNow
    powershell -ExecutionPolicy Bypass -File install_task.ps1 -Remove
#>
[CmdletBinding()]
param(
    [string]$PrimaryTime = "",
    [string]$RetryTime   = "",
    [string]$TaskPrefix  = "",
    [string]$PythonPath  = "",
    [int]$RepeatMinutes  = -1,
    [int]$RepeatHours    = -1,
    [switch]$NoRetry,
    [switch]$NoUnlockTrigger,
    [switch]$RunNow,
    [switch]$Remove
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$MainPy    = Join-Path $ScriptDir "checkin.py"

# ---------------- 读取 config.json（定时时间的唯一真源） ----------------
$CfgPath = Join-Path $ScriptDir "config.json"
$Cfg = $null
if (Test-Path $CfgPath) {
    try { $Cfg = Get-Content $CfgPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $Cfg = $null }
}
$CfgSchedule = if ($Cfg -and $Cfg.schedule) { $Cfg.schedule } else { $null }

if (-not $TaskPrefix) {
    if ($CfgSchedule -and $CfgSchedule.task_prefix) { $TaskPrefix = $CfgSchedule.task_prefix }
    else { $TaskPrefix = "WorkBuddy每日积分" }
}
if (-not $PrimaryTime) {
    if ($CfgSchedule -and $CfgSchedule.primary_time) { $PrimaryTime = [string]$CfgSchedule.primary_time }
    else { $PrimaryTime = "09:00" }
}
if (-not $RetryTime) {
    if ($CfgSchedule -and $CfgSchedule.retry_time) { $RetryTime = [string]$CfgSchedule.retry_time }
    else { $RetryTime = "21:00" }
}

# 补签是否启用：命令行 -NoRetry 优先，否则跟随 config.json
$RetryOn = $true
if ($CfgSchedule -and $CfgSchedule.retry_enabled -eq $false) { $RetryOn = $false }
if ($PSBoundParameters.ContainsKey("NoRetry") -and $NoRetry) { $RetryOn = $false }

# 断网韧性：主签到在当天内按间隔重复触发（脚本幂等，已领取会自动跳过）。
# 这样网络恢复后无需等到补签时间点，最多一个间隔就能补领。
# 命令行优先，其次 config.json，默认 30 分钟 / 持续 12 小时。
if ($RepeatMinutes -lt 0) {
    if ($CfgSchedule -and $null -ne $CfgSchedule.repeat_minutes) { $RepeatMinutes = [int]$CfgSchedule.repeat_minutes }
    else { $RepeatMinutes = 30 }
}
if ($RepeatHours -lt 0) {
    if ($CfgSchedule -and $null -ne $CfgSchedule.repeat_hours) { $RepeatHours = [int]$CfgSchedule.repeat_hours }
    else { $RepeatHours = 11 }
}
if ($RepeatMinutes -lt 5 -or $RepeatMinutes -gt 720) { $RepeatMinutes = 0 }   # 越界即关闭重复
if ($RepeatHours -lt 1 -or $RepeatHours -gt 23) { $RepeatHours = 11 }

# 解锁补领是否启用：命令行 -NoUnlockTrigger 优先，否则跟随 config.json（默认开）
$UnlockOn = $true
if ($CfgSchedule -and $CfgSchedule.unlock_trigger -eq $false) { $UnlockOn = $false }
if ($PSBoundParameters.ContainsKey("NoUnlockTrigger") -and $NoUnlockTrigger) { $UnlockOn = $false }

function Write-Step($msg) { Write-Host "  $msg" }
function Fail($msg) { Write-Host "  [×] $msg" -ForegroundColor Red; exit 1 }
function Assert-Time($value, $label) {
    if ($value -notmatch '^\s*([01]?\d|2[0-3])\s*[:：]\s*([0-5]?\d)\s*$') {
        Fail "$label 时间格式无效: '$value'（应为 HH:MM，24 小时制，例如 10:00）"
    }
}

Write-Host ""
Write-Host "=== WorkBuddy 每日积分自动领取 · 计划任务 ===" -ForegroundColor Cyan
Write-Host "脚本目录: $ScriptDir"
if (Test-Path $CfgPath) { Write-Host "配置来源: config.json" } else { Write-Host "配置来源: 内置默认值（config.json 尚未生成）" }
Write-Host ""

if (-not (Test-Path $MainPy)) { Fail "找不到 checkin.py，请确认脚本与本文件在同一目录" }
Assert-Time $PrimaryTime "主签到"
if ($RetryOn) { Assert-Time $RetryTime "补签" }

# ---------------- 卸载 ----------------
if ($Remove) {
    $removed = 0
    Get-ScheduledTask -TaskName "$TaskPrefix*" -ErrorAction SilentlyContinue | ForEach-Object {
        Unregister-ScheduledTask -TaskName $_.TaskName -Confirm:$false
        Write-Step "已删除计划任务: $($_.TaskName)"
        $removed++
    }
    if ($removed -eq 0) { Write-Step "没有找到已注册的任务" }
    $manifest = Join-Path $ScriptDir "state\tasks.json"
    if (Test-Path $manifest) { Remove-Item $manifest -Force; Write-Step "已清理任务清单 state\tasks.json" }
    Write-Host ""
    Write-Host "完成。" -ForegroundColor Green
    exit 0
}

# ---------------- 找 Python ----------------
function Resolve-Python {
    param([string]$Explicit)

    if ($Explicit) {
        if (Test-Path $Explicit) { return (Resolve-Path $Explicit).Path }
        Fail "指定的 PythonPath 不存在: $Explicit"
    }

    $candidates = @()

    # 1) 注册表：官方安装器写入的 InstallPath，最可信
    foreach ($hive in @("HKCU:", "HKLM:")) {
        $base = Join-Path $hive "Software\Python\PythonCore"
        if (-not (Test-Path $base)) { continue }
        Get-ChildItem $base -ErrorAction SilentlyContinue | ForEach-Object {
            $ip = Join-Path $_.PSPath "InstallPath"
            if (Test-Path $ip) {
                $dir = (Get-Item $ip).GetValue("")
                if ($dir) {
                    $exe = Join-Path $dir "python.exe"
                    if (Test-Path $exe) { $candidates += $exe }
                }
            }
        }
    }

    # 2) 文件扫描：排除 venv 重定向器 stub 与虚拟环境。
    #    Lib\venv\scripts\nt\python.exe 是 venv redirector，旁边没有 pyvenv.cfg，
    #    运行即弹 "No pyvenv.cfg file" 模态框并阻塞任务；Scripts\、.venv\ 同理。
    $roots = @(
        (Join-Path $env:USERPROFILE ".workbuddy\binaries\python\versions"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python"),
        "C:\Python313", "C:\Python312", "C:\Python311"
    )
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        $candidates += Get-ChildItem -Path $root -Filter "python.exe" -Recurse -ErrorAction SilentlyContinue |
            Where-Object {
                $_.FullName -notmatch '\\Lib\\venv\\' -and
                $_.FullName -notmatch '\\Scripts\\' -and
                $_.FullName -notmatch '\\\.?venv\\'
            } | Select-Object -ExpandProperty FullName
    }

    # 3) PATH 兜底，排除 Microsoft Store 别名（同样是 stub）
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -notmatch 'WindowsApps') { $candidates += $cmd.Source }

    if ($candidates.Count -eq 0) { return $null }

    # 版本号降序：从目录名解析真实版本号，不再依赖字符串位移排序。
    # 旧写法 ($_ -split 'versions\\|Python')[1] 因路径含多个 Python 而恒为 '\'，排序失效。
    $best = $candidates | Sort-Object -Unique | ForEach-Object {
        $leaf = Split-Path -Leaf (Split-Path -Parent $_)
        if ($leaf -match '^Python(\d)(\d+)$') {
            $ver = [version]("{0}.{1}" -f $Matches[1], $Matches[2])
        } elseif ($leaf -match '^\d+\.\d+(\.\d+)?$') {
            $ver = [version]$leaf
        } else {
            try { $ver = [version](Get-Item $_).VersionInfo.FileVersion } catch { $ver = [version]"0.0" }
        }
        [pscustomobject]@{ Path = $_; Ver = $ver }
    } | Sort-Object Ver -Descending | Select-Object -First 1

    return $best.Path
}

$py = Resolve-Python -Explicit $PythonPath
if (-not $py) { Fail "未找到 python.exe，请用 -PythonPath 参数指定，例如 -PythonPath 'C:\Python313\python.exe'" }
Write-Step "Python: $py"

# 后台静默运行用 pythonw（无控制台黑框）
$pyw = Join-Path (Split-Path -Parent $py) "pythonw.exe"
$runner = if (Test-Path $pyw) { $pyw } else { $py }
Write-Step "任务执行器: $runner"

# 快速自检：PowerShell 5.1 不会把外部程序非零退出码变成异常，
# 必须用 $LASTEXITCODE 显式判断，否则 stub 解释器会一路走到注册完成。
& $py -c "import sys" *> $null
if ($LASTEXITCODE -ne 0) { Fail "解释器自检失败（退出码 $LASTEXITCODE）: $py" }
& $py $MainPy --config (Join-Path $ScriptDir "config.json") --show-status *> $null
if ($LASTEXITCODE -ne 0) { Write-Step "警告: checkin.py 状态自检返回 $LASTEXITCODE（不影响注册）" }
else { Write-Step "checkin.py 自检通过" }

# ---------------- 注册 ----------------
function New-CheckinTask {
    param(
        [string]$Name,
        [string]$Time,
        [string]$Tag,
        [int]$RepMinutes = 0,
        [int]$RepHours = 0,
        [switch]$WithUnlock
    )

    $hh, $mm = $Time.Split(":")
    $at = (Get-Date).Date.AddHours([int]$hh).AddMinutes([int]$mm)

    $action = New-ScheduledTaskAction `
        -Execute $runner `
        -Argument ('"{0}" --mode auto --scheduled --config "{1}"' -f $MainPy, (Join-Path $ScriptDir "config.json")) `
        -WorkingDirectory $ScriptDir

    $trigger = New-ScheduledTaskTrigger -Daily -At $at

    # 断网韧性：当天内按间隔重复触发。脚本幂等（本地状态 + 服务端 10001），
    # 已领取时几乎瞬间退出，重复执行无副作用。
    #
    # 坑：-RepetitionInterval / -RepetitionDuration 只存在于 Once 参数集，
    # 和 -Daily 一起用会报 AmbiguousParameterSet；而 Daily 触发器的
    # $trigger.Repetition 默认是 $null，直接 .Interval 赋值则报找不到属性。
    # 正确做法是手工构造 MSFT_TaskRepetitionPattern 的 CIM 实例再挂上去。
    if ($RepMinutes -ge 5) {
        $trigger.Repetition = New-CimInstance `
            -ClassName MSFT_TaskRepetitionPattern `
            -Namespace "Root/Microsoft/Windows/TaskScheduler" `
            -ClientOnly `
            -Property @{
                Interval           = ("PT{0}M" -f $RepMinutes)
                Duration           = ("PT{0}H" -f $RepHours)
                # 必须是 $true：为 $false 时"持续时间结束后仍继续重复"，
                # 会导致重复窗口结束后仍继续跑、甚至凌晨提前领掉新一天的积分（实测踩过）。$true 才能
                # 把重复窗口严格限制在 [主签到时间, 主签到时间+持续时长] 内。
                StopAtDurationEnd  = $true
            }
    }

    $settings = New-ScheduledTaskSettingsSet `
        -StartWhenAvailable `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 30) `
        -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 10)

    # 会话解锁触发器：电脑从睡眠/合盖唤醒并解锁时立即补一次。
    # 起因：笔记本白天长期睡眠，主签到时刻的定时触发被 Windows 直接错过
    # （实测 Missed=3，任务根本没执行），而 StartWhenAvailable 要等下次
    # 真正醒来才有机会补。加这个触发器后，一解锁就补领。
    # 脚本里的 --scheduled 会判断"当前时间是否已过 primary_time"，
    # 未到点自动跳过，所以不会造成提前领取。
    #
    # 坑：New-CimInstance 造出的 MSFT_TaskSessionStateChangeTrigger 无法直接
    # 传给 Register-ScheduledTask -Trigger，会报 PSTypeName 不匹配
    # （要求 MSFT_TaskTrigger）。因此改为：先注册基础任务，再导出 XML
    # 插入 SessionUnlock 节点，最后用 -Xml 重新注册。
    $triggers = @($trigger)

    $principal = New-ScheduledTaskPrincipal `
        -UserId ("{0}\{1}" -f $env:USERDOMAIN, $env:USERNAME) `
        -LogonType Interactive `
        -RunLevel Limited

    Register-ScheduledTask `
        -TaskName $Name `
        -Action $action `
        -Trigger $triggers `
        -Settings $settings `
        -Principal $principal `
        -Description "WorkBuddy 每日积分自动领取（$Tag）。幂等：当天已领取会自动跳过。" `
        -Force | Out-Null

    if ($WithUnlock) {
        # 加「会话解锁」触发器：电脑从睡眠/合盖唤醒并解锁时立即补一次，
        # 解决"主签到时刻电脑在睡眠，定时触发被 Windows 直接错过"（实测 Missed=3）。
        #
        # 这段踩了三个坑，记下来免得重踩：
        # 1) New-CimInstance 造 MSFT_TaskSessionStateChangeTrigger 传给 -Trigger
        #    → PSTypeName 不匹配（要求 MSFT_TaskTrigger）
        # 2) 往 XML 里写 <SessionStateChange> → "任务 XML 包含意外节点"
        #    正确元素名是 <SessionStateChangeTrigger>
        # 3) 不带 <UserId> → "拒绝访问"；必须显式写当前用户 SID
        # 4) COM 的 RegisterTaskDefinition 修改既有任务 → E_ACCESSDENIED，走不通
        # 另外顺序：它必须排在 CalendarTrigger 之前（插到 <Triggers> 开头）。
        try {
            $sid = ([System.Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
            $xmlText = Export-ScheduledTask -TaskName $Name
            $unlockXml = '<SessionStateChangeTrigger><Enabled>true</Enabled><StateChange>SessionUnlock</StateChange><UserId>' + $sid + '</UserId></SessionStateChangeTrigger>'
            $newXml = $xmlText -replace '<Triggers>', ('<Triggers>' + $unlockXml)
            Register-ScheduledTask -TaskName $Name -Xml $newXml -Force | Out-Null
            Write-Step "已附加「解锁时补领」触发器（SessionUnlock）"
        } catch {
            Write-Step "警告: 解锁触发器添加失败（$($_.Exception.Message)）"
        }
    }

    if ($RepMinutes -ge 5) {
        Write-Step "已注册: $Name  ->  每天 $Time 起，每 $RepMinutes 分钟重试一次，持续 $RepHours 小时（断网恢复后自动补领）"
    } else {
        Write-Step "已注册: $Name  ->  每天 $Time"
    }
    return [pscustomobject]@{ name = $Name; time = $Time; tag = $Tag }
}

# C:\Windows\System32\Tasks 未提权不能列举，把任务名登记下来供 checkin.py --discover 按名读取
function Save-TaskManifest($items) {
    $stateDir = Join-Path $ScriptDir "state"
    if (-not (Test-Path $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
    $payload = [pscustomobject]@{
        updated_at  = (Get-Date).ToString("s")
        task_prefix = $TaskPrefix
        tasks       = @($items)
    }
    $payload | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $stateDir "tasks.json") -Encoding UTF8
    Write-Step "任务清单已登记到 state\tasks.json"
}

# 若命令行显式传了时间，回写 config.json，避免配置与计划任务不一致
function Save-ScheduleToConfig($primary, $retry, $retryOn, $explicit) {
    if (-not $explicit) { return }
    if (-not (Test-Path $CfgPath)) { Write-Step "config.json 尚不存在，跳过回写"; return }
    try {
        $doc = Get-Content $CfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $doc.schedule) {
            $doc | Add-Member -NotePropertyName schedule -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        $doc.schedule | Add-Member -NotePropertyName primary_time  -NotePropertyValue $primary -Force
        $doc.schedule | Add-Member -NotePropertyName retry_time    -NotePropertyValue $retry   -Force
        $doc.schedule | Add-Member -NotePropertyName retry_enabled -NotePropertyValue $retryOn -Force

        Copy-Item $CfgPath "$CfgPath.bak" -Force
        $json = $doc | ConvertTo-Json -Depth 10
        # 不写 BOM，否则 Python 侧 json.load 会因 BOM 报错
        [System.IO.File]::WriteAllText($CfgPath, $json, (New-Object System.Text.UTF8Encoding($false)))
        Write-Step "已把时间回写到 config.json（备份: config.json.bak）"
    } catch {
        Write-Step "回写 config.json 失败（不影响计划任务）: $($_.Exception.Message)"
    }
}

$created = @()
# 主签到带重复触发（断网韧性）+ 解锁补领（应对睡眠错过主签到时刻）；补签保持单次，作为当天最后的兜底
$created += New-CheckinTask -Name "$TaskPrefix-主签到" -Time $PrimaryTime -Tag "主签到" `
    -RepMinutes $RepeatMinutes -RepHours $RepeatHours `
    -WithUnlock:($UnlockOn)
if ($RetryOn) {
    $created += New-CheckinTask -Name "$TaskPrefix-补签" -Time $RetryTime -Tag "补签兜底"
} else {
    Write-Step "补签任务已跳过（config.json 中 schedule.retry_enabled = false）"
    $stale = Join-Path $ScriptDir "state\tasks.json"
    if (Test-Path $stale) {
        $old = (Get-Content $stale -Raw -Encoding UTF8 | ConvertFrom-Json).tasks
        foreach ($t in @($old)) {
            $nm = if ($t -is [string]) { $t } else { $t.name }
            if ($nm -and $nm -like "*-补签") {
                Get-ScheduledTask -TaskName $nm -ErrorAction SilentlyContinue |
                    Unregister-ScheduledTask -Confirm:$false
                Write-Step "已移除不再需要的补签任务: $nm"
            }
        }
    }
}
Save-TaskManifest $created
Save-ScheduleToConfig -primary $PrimaryTime -retry $RetryTime -retryOn $RetryOn -explicit (
    $PSBoundParameters.ContainsKey("PrimaryTime") -or
    $PSBoundParameters.ContainsKey("RetryTime") -or
    $PSBoundParameters.ContainsKey("NoRetry"))

Write-Host ""
Write-Host "完成。已注册的计划任务：" -ForegroundColor Green
Get-ScheduledTask -TaskName "$TaskPrefix*" |
    Select-Object TaskName, State |
    Format-Table -AutoSize | Out-String | Write-Host

Write-Host "常用操作：" -ForegroundColor Cyan
Write-Host "  立即试跑一次 : powershell -ExecutionPolicy Bypass -File install_task.ps1 -RunNow"
Write-Host "  查看任务     : Get-ScheduledTask -TaskName '$TaskPrefix*'"
Write-Host "  手动触发     : Start-ScheduledTask -TaskName '$TaskPrefix-主签到'"
Write-Host "  卸载         : powershell -ExecutionPolicy Bypass -File install_task.ps1 -Remove"
Write-Host ""

if ($RunNow) {
    Write-Host "立即试跑一次..." -ForegroundColor Cyan
    Start-ScheduledTask -TaskName "$TaskPrefix-主签到"
    Start-Sleep -Seconds 3
    Get-ScheduledTaskInfo -TaskName "$TaskPrefix-主签到" |
        Select-Object LastRunTime, LastTaskResult, NextRunTime |
        Format-List | Out-String | Write-Host
}
