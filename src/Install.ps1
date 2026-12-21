<#
  Vishwa Rekha installer. Run as administrator (Install.cmd does this for you).
  -FromSetup: called by the setup .exe, which has already copied the files and
  registers its own entry in Settings > Apps. Never asks questions.
#>
param([switch]$FromSetup)
$ErrorActionPreference = 'Stop'
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Please run Install.cmd (it asks for administrator rights).' -ForegroundColor Red
    exit 1
}

$Src     = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppDir  = Join-Path $env:ProgramFiles 'VishwaRekha'
$DataDir = Join-Path $env:ProgramData 'VishwaRekha'

Write-Host '== Vishwa Rekha setup ==' -ForegroundColor Cyan

# 0. Remove the first version (PC Guardian) if it is installed
& (Join-Path $Src 'Uninstall.ps1') -Product PCGuardian

# Close the tray and Clean up windows of the version being replaced, so nothing old keeps running
. (Join-Path $Src 'Common.ps1')
Stop-UserWindows

# 1. Files
New-Item -ItemType Directory $AppDir, $DataDir -Force | Out-Null
$sameDir = (Resolve-Path $Src).Path.TrimEnd('\') -ieq $AppDir.TrimEnd('\')
if (-not $sameDir) {
foreach ($f in (Get-ChildItem $Src -File | Where-Object { $_.Extension -ne '.cmd' -and $_.Name -ne 'config.json' } | ForEach-Object { $_.Name })) {
    Copy-Item (Join-Path $Src $f) $AppDir -Force
}
}
if (-not (Test-Path "$DataDir\config.json")) { Copy-Item (Join-Path $Src 'config.json') $DataDir }
Get-ChildItem $AppDir | Unblock-File

# Only admins/SYSTEM may change the program; users may read status files.
& icacls.exe $AppDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
# Users may drop request files (check/install update, clean-up progress) here
New-Item -ItemType Directory (Join-Path $DataDir 'requests') -Force | Out-Null
& icacls.exe (Join-Path $DataDir 'requests') /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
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
Register-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'Worker' -Action $workerAction -Trigger $boot, $repeat `
    -Settings $settings -Principal $system -Description 'Vishwa Rekha: keeps protection on and up to date.' -Force | Out-Null

# On-demand run with -Force (repair + update everything now), started from the tray.
$nowAction = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AppDir\Worker.ps1`" -Force"
Register-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'WorkerNow' -Action $nowAction `
    -Settings $settings -Principal $system -Description 'Vishwa Rekha: repair and update now (started from the tray).' -Force | Out-Null

# Clean up apps: removes the apps the user picked, as SYSTEM, without an admin prompt.
$cleanAction = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AppDir\Remove-Apps.ps1`" -FromRequests"
$cleanSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances Queue
Register-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'CleanupNow' -Action $cleanAction `
    -Settings $cleanSettings -Principal $system -Description 'Vishwa Rekha: removes the apps picked in Clean up apps.' -Force | Out-Null

# Stop: cancels a running check at once.
$stopAction = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AppDir\Stop-Check.ps1`""
Register-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'StopNow' -Action $stopAction `
    -Settings $cleanSettings -Principal $system -Description 'Vishwa Rekha: stops a running check.' -Force | Out-Null

# Let signed-in users start these tasks from the tray without an admin prompt.
try {
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    foreach ($name in 'Worker', 'WorkerNow', 'CleanupNow', 'StopNow') {
        $svc.GetFolder('\VishwaRekha').GetTask($name).SetSecurityDescriptor('D:(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;AU)', 0)
    }
} catch { Write-Host "Note: 'Fix now' will ask for admin rights ($($_.Exception.Message))" -ForegroundColor Yellow }

# 3. Tray icon: every user, at sign-in, no window
$trayAction = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\wscript.exe" -Argument "`"$AppDir\Launch-Tray.vbs`""
$logon = New-ScheduledTaskTrigger -AtLogOn
$users = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
$traySettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'Tray' -Action $trayAction -Trigger $logon `
    -Settings $traySettings -Principal $users -Description 'Vishwa Rekha tray icon.' -Force | Out-Null
Write-Host 'Scheduled tasks created'

# The setup .exe has its own Settings > Apps entry: drop the one from the older script installer
if ($FromSetup) { Remove-Item 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VishwaRekha' -Recurse -Force -ErrorAction SilentlyContinue }

# 4. Show in Settings > Apps so it can be removed like any other app (the setup .exe does its own)
if (-not $FromSetup) {
$reg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VishwaRekha'
New-Item $reg -Force | Out-Null
$version = (Get-Content (Join-Path $Src 'version.txt') -Raw).Trim()
$uninstallCmd = "`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$AppDir\Uninstall.ps1`""
@{
    DisplayName = 'Vishwa Rekha'; DisplayVersion = $version; Publisher = 'Vishwa Rekha'
    DisplayIcon = "$AppDir\vishwa-rekha.ico"; InstallLocation = $AppDir
    UninstallString = $uninstallCmd; QuietUninstallString = $uninstallCmd
    URLInfoAbout = 'https://github.com/kunalchandmare/vishwa_rekha'
}.GetEnumerator() | ForEach-Object { Set-ItemProperty $reg -Name $_.Key -Value $_.Value }
Set-ItemProperty $reg -Name NoModify -Value 1 -Type DWord
Set-ItemProperty $reg -Name NoRepair -Value 1 -Type DWord
}

# 5. Dell Command | Update (driver updates)
$isDell = (Get-CimInstance Win32_ComputerSystem).Manufacturer -match 'Dell'
$dcu = @("$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe") | Where-Object { Test-Path $_ }
if ($isDell -and -not $dcu) {
    Write-Host 'Dell Command | Update is needed for Dell driver notifications.'
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        $ans = if ($FromSetup) { 'y' } else { Read-Host 'Install it now with winget? (Y/n)' }
        if ($ans -notmatch '^[nN]') {
            & winget.exe install --id Dell.CommandUpdate -e --silent --accept-package-agreements --accept-source-agreements
        }
    } else {
        Write-Host 'Install "Dell Command | Update" from https://www.dell.com/support/home and Vishwa Rekha will use it automatically.' -ForegroundColor Yellow
    }
}

# 6. First run
Write-Host 'Running first protection check (updating threat definitions)...'
Start-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'Worker'
# Start the tray in the signed-in user's own session (not as admin)
try { Start-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName 'Tray' -ErrorAction Stop }
catch { Start-Process "$env:SystemRoot\System32\wscript.exe" -ArgumentList "`"$AppDir\Launch-Tray.vbs`"" }
Write-Host ''
Write-Host 'Done. Look for the shield icon in the system tray (you may need to click ^ to see it).' -ForegroundColor Green
Write-Host 'Tip: turn on Tamper Protection in Windows Security so nothing can switch protection off.'
