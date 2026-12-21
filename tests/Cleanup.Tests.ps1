# Bulk uninstall end to end: two fake apps are registered, picked up by the
# inventory, removed by Remove-Apps.ps1 in one run, and must be gone after.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Assert.ps1"
. "$root\src\Common.ps1"
. "$root\src\AppInventory.ps1"

$work = Join-Path $env:TEMP 'vr-cleanup'; New-Item -ItemType Directory $work -Force | Out-Null
$uninst = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
foreach ($n in 1, 2, 3) {
    $key = "VRTestApp$n"
    # The fake uninstaller removes its own registry entry, like a real one would
    $cmd = Join-Path $work "uninstall$n.cmd"
    "@echo off`r`nreg delete `"HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$key`" /f >nul`r`n" | Set-Content $cmd -Encoding ascii
    New-Item "$uninst\$key" -Force | Out-Null
    Set-ItemProperty "$uninst\$key" -Name DisplayName -Value "VR Test App $n"
    Set-ItemProperty "$uninst\$key" -Name Publisher -Value 'Vishwa Rekha tests'
    if ($n -eq 2) { Set-ItemProperty "$uninst\$key" -Name QuietUninstallString -Value "`"$cmd`"" }
    if ($n -eq 3) { Set-ItemProperty "$uninst\$key" -Name UninstallString -Value "`"$work\does-not-exist.exe`"" }
    else { Set-ItemProperty "$uninst\$key" -Name UninstallString -Value "`"$cmd`"" }
}

$apps = @(Get-InstalledApps | Where-Object { $_.Name -like 'VR Test App*' } | Sort-Object Name)
Assert ($apps.Count -eq 3) 'inventory lists the 3 test apps'

$queue = Join-Path $work 'queue.json'; $results = Join-Path $work 'results.txt'
Remove-Item $results -ErrorAction SilentlyContinue
Write-Json $queue $apps
$p = Start-Process powershell.exe -Wait -PassThru -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$root\src\Remove-Apps.ps1`"", '-Queue', "`"$queue`"", '-Results', "`"$results`"", '-NoRestorePoint')
$lines = @(Get-Content $results)
$lines | ForEach-Object { Write-Host "    $_" }
Assert ($p.ExitCode -eq 0) 'Remove-Apps.ps1 finished without error'
Assert (($lines -match '^DONE').Count -eq 1) 'results end with DONE'
Assert (@($lines | Where-Object { $_ -match '^START\t' }).Count -eq 3) 'progress shows a START line for every app'
Assert ($lines -contains "OK`tVR Test App 1`t") 'app 1 (normal uninstaller) reported removed'
Assert ($lines -contains "OK`tVR Test App 2`t") 'app 2 (quiet uninstaller) reported removed'
Assert (@($lines | Where-Object { $_ -match '^FAILED\tVR Test App 3\t' }).Count -eq 1) 'app 3 (missing uninstaller) reported as not removed'
Assert (-not (Test-Path "$uninst\VRTestApp1")) 'app 1 is really gone'
Assert (-not (Test-Path "$uninst\VRTestApp2")) 'app 2 is really gone'
Remove-Item "$uninst\VRTestApp3" -Force -ErrorAction SilentlyContinue

& "$PSScriptRoot\Stuck.Tests.ps1"
if ($LASTEXITCODE) { $script:Failures++ }
Complete-Tests
