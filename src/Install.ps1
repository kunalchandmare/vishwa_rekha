<#
  PC Guardian installer. Run as administrator (Install.cmd does this for you).
#>
$ErrorActionPreference = 'Stop'
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Please run Install.cmd (it asks for administrator rights).' -ForegroundColor Red
    exit 1
}

$Src     = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppDir  = Join-Path $env:ProgramFiles 'PCGuardian'
$DataDir = Join-Path $env:ProgramData 'PCGuardian'

Write-Host '== PC Guardian setup ==' -ForegroundColor Cyan

# 1. Files
New-Item -ItemType Directory $AppDir, $DataDir -Force | Out-Null
foreach ($f in 'Worker.ps1', 'Tray.ps1', 'Launch-Tray.vbs', 'Uninstall.ps1') {
    Copy-Item (Join-Path $Src $f) $AppDir -Force
}
if (-not (Test-Path "$DataDir\config.json")) { Copy-Item (Join-Path $Src 'config.json') $DataDir }
Get-ChildItem $AppDir | Unblock-File

# Only admins/SYSTEM may change the program; users may read status files.
& icacls.exe $AppDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
Write-Host "Installed to $AppDir"

# 2. Background worker: SYSTEM, at startup + every 2 hours
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$workerAction = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AppDir\Worker.ps1`""
$boot = New-ScheduledTaskTrigger -AtStartup
$boot.Delay = 'PT2M'
$repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(5) -RepetitionInterval (New-TimeSpan -Hours 2)
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Hours 4) -MultipleInstances IgnoreNew -Priority 7
$system = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskPath '\PCGuardian\' -TaskName 'Worker' -Action $workerAction -Trigger $boot, $repeat `
    -Settings $settings -Principal $system -Description 'PC Guardian: keeps protection on and up to date.' -Force | Out-Null

# Let signed-in users start the worker from the tray ("Check now") without UAC.
try {
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    $task = $svc.GetFolder('\PCGuardian').GetTask('Worker')
    $task.SetSecurityDescriptor('D:(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;AU)', 0)
} catch { Write-Host "Note: 'Check now' will ask for admin rights ($($_.Exception.Message))" -ForegroundColor Yellow }

# 3. Tray icon: every user, at sign-in, no window
$trayAction = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\wscript.exe" -Argument "`"$AppDir\Launch-Tray.vbs`""
$logon = New-ScheduledTaskTrigger -AtLogOn
$users = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
$traySettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskPath '\PCGuardian\' -TaskName 'Tray' -Action $trayAction -Trigger $logon `
    -Settings $traySettings -Principal $users -Description 'PC Guardian tray icon.' -Force | Out-Null
Write-Host 'Scheduled tasks created'

# 4. Dell Command | Update (driver updates)
$isDell = (Get-CimInstance Win32_ComputerSystem).Manufacturer -match 'Dell'
$dcu = @("$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe") | Where-Object { Test-Path $_ }
if ($isDell -and -not $dcu) {
    Write-Host 'Dell Command | Update is needed for Dell driver notifications.'
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        $ans = Read-Host 'Install it now with winget? (Y/n)'
        if ($ans -notmatch '^[nN]') {
            & winget.exe install --id Dell.CommandUpdate -e --silent --accept-package-agreements --accept-source-agreements
        }
    } else {
        Write-Host 'Install "Dell Command | Update" from https://www.dell.com/support/home and PC Guardian will use it automatically.' -ForegroundColor Yellow
    }
}

# 5. First run
Write-Host 'Running first protection check (updating threat definitions)...'
Start-ScheduledTask -TaskPath '\PCGuardian\' -TaskName 'Worker'
Start-Process "$env:SystemRoot\System32\wscript.exe" -ArgumentList "`"$AppDir\Launch-Tray.vbs`""
Write-Host ''
Write-Host 'Done. Look for the shield icon in the system tray (you may need to click ^ to see it).' -ForegroundColor Green
Write-Host 'Tip: turn on Tamper Protection in Windows Security so nothing can switch protection off.'
