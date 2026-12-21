# Install -> first protection check -> update check request -> tray starts -> uninstall.
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Assert.ps1"
. "$root\src\Common.ps1"
$AppDir = Join-Path $env:ProgramFiles 'VishwaRekha'
$DataDir = Join-Path $env:ProgramData 'VishwaRekha'

function Wait-Status([string]$NotLastRun, [int]$Minutes) {
    $until = (Get-Date).AddMinutes($Minutes)
    while ((Get-Date) -lt $until) {
        $st = Read-Json "$DataDir\status.json"
        if ($st -and -not $st.Step -and [string]$st.LastRun -ne $NotLastRun) { return $st }
        Start-Sleep -Seconds 10
    }
    return $null
}

Write-Host '== Install'
& "$root\src\Install.ps1"
Assert (Test-Path "$AppDir\Worker.ps1") 'files copied to Program Files'
Assert (Test-Path "$AppDir\Common.ps1") 'Common.ps1 installed'
Assert (Test-Path "$AppDir\AppInventory.ps1") 'AppInventory.ps1 installed'
foreach ($t in 'Worker', 'WorkerNow', 'Tray', 'CleanupNow', 'StopNow') { Assert ([bool](Get-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName $t -ErrorAction SilentlyContinue)) "task $t registered" }
Assert (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VishwaRekha') 'listed in Settings > Apps'
Assert (Test-Path "$DataDir\requests") 'requests folder created'

Write-Host '== First protection check (scheduled task as SYSTEM)'
$st = Wait-Status '' 20
Get-Content "$DataDir\worker.log" -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "    log: $_" }
Assert ($null -ne $st) 'first check finished within 20 minutes'
if ($st) {
    $st.Checks | ForEach-Object { Write-Host "    [$($_.Result)] $($_.Name): $($_.Detail)" }
    Assert (@($st.Checks).Count -ge 10) "status has $(@($st.Checks).Count) checks"
    Assert ($st.Overall -in 'Protected', 'Attention', 'At risk') "overall status is '$($st.Overall)'"
    Assert (-not ($st.Checks | Where-Object { $_.Result -eq 'Pending' })) 'no check left pending'
    Assert ([bool]($st.Checks | Where-Object { $_.Name -eq 'Vishwa Rekha version' })) 'version row present'
}
$evText = Get-Content "$DataDir\events.json" -Raw -ErrorAction SilentlyContinue
$evOk = $false; try { $null = ConvertFrom-Json $evText -ErrorAction Stop; $evOk = $true } catch { }
Assert $evOk 'events.json exists and is valid JSON'
Assert (-not (Select-String -Path "$DataDir\worker.log" -Pattern 'ERROR line' -Quiet)) 'worker logged no script errors'

Write-Host '== Update check requested from the tray'
New-Item -ItemType File "$DataDir\requests\check-update" -Force | Out-Null
$before = [string]$st.LastRun
Start-Sleep -Seconds 2
& schtasks.exe /Run /TN '\VishwaRekha\WorkerNow' | Out-Null
$st2 = Wait-Status $before 20
Assert ($null -ne $st2) 'on-demand check finished'
Assert (-not (Test-Path "$DataDir\requests\check-update")) 'request file was consumed'

Write-Host '== Stop check cancels a running check at once'
& schtasks.exe /Run /TN '\VishwaRekha\WorkerNow' | Out-Null
$sawStep = $false
for ($i = 0; $i -lt 60; $i++) { $s = Read-Json "$DataDir\status.json"; if ($s -and $s.Step) { $sawStep = $true; break }; Start-Sleep -Milliseconds 500 }
Write-Host "    check was running: $sawStep"
New-Item -ItemType File "$DataDir\requests\stop" -Force | Out-Null
& schtasks.exe /Run /TN '\VishwaRekha\StopNow' | Out-Null
Start-Sleep -Seconds 15
$workers = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'VishwaRekha\\Worker\.ps1' })
Assert ($workers.Count -eq 0) 'no check is running after Stop'
$s = Read-Json "$DataDir\status.json"
Assert ($s -and -not $s.Step) 'status is no longer "checking"'
if ($sawStep) {
    Assert ([bool]$s.Stopped) 'status says it was stopped'
    Assert (@($s.Checks | Where-Object { $_.Result -eq 'Skipped' }).Count -gt 0) 'steps that did not run are marked skipped'
}
Assert (-not (Test-Path "$DataDir\requests\stop")) 'stop request was cleared'
# The next check must run normally (a stop must not stick)
$before = [string]$s.LastRun
& schtasks.exe /Run /TN '\VishwaRekha\WorkerNow' | Out-Null
$s2 = Wait-Status $before 20
Assert ($s2 -and -not $s2.Stopped -and -not ($s2.Checks | Where-Object { $_.Result -in 'Skipped', 'Pending' })) 'a new check after Stop completes fully'

Write-Host '== Clean up apps through the background task (no admin prompt)'
$uninst = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
$fake = Join-Path $env:ProgramData 'vr-fake'; New-Item -ItemType Directory $fake -Force | Out-Null
$defs = @(
    @{ Key = 'VRLife1'; Name = 'VR Life App 1'; Uninst = 'cmd' },
    @{ Key = 'VRLife2'; Name = 'VR Life App 2'; Uninst = 'quiet' },
    @{ Key = 'VRLife3'; Name = 'VR Life App 3'; Uninst = 'exe' },
    @{ Key = 'VRLife4'; Name = 'Intel Graphics Driver VR Test'; Uninst = 'cmd' }
)
foreach ($d in $defs) {
    $cmd = Join-Path $fake "$($d.Key).cmd"
    "@echo off`r`nreg delete `"HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$($d.Key)`" /f >nul`r`n" | Set-Content $cmd -Encoding ascii
    New-Item "$uninst\$($d.Key)" -Force | Out-Null
    Set-ItemProperty "$uninst\$($d.Key)" -Name DisplayName -Value $d.Name
    switch ($d.Uninst) {
        'cmd'   { Set-ItemProperty "$uninst\$($d.Key)" -Name UninstallString -Value "`"$cmd`"" }
        'quiet' { Set-ItemProperty "$uninst\$($d.Key)" -Name UninstallString -Value "`"$fake\setup.exe`" /uninstall"
                  Set-ItemProperty "$uninst\$($d.Key)" -Name QuietUninstallString -Value "`"$cmd`"" }
        'exe'   { Set-ItemProperty "$uninst\$($d.Key)" -Name UninstallString -Value "`"$fake\setup.exe`" /uninstall" }
    }
}
. "$root\src\AppInventory.ps1"
$apps = @(Get-InstalledApps | Where-Object { $_.Name -like 'VR Life App*' -or $_.Name -like '*VR Test' } | Sort-Object Name)
Assert ($apps.Count -eq 4) 'inventory lists the 4 test apps'
Assert (($apps | Where-Object { $_.Name -like 'Intel*' }).Kind -eq 'Keep') 'the driver-like test app is locked (Keep)'
$work = Join-Path $DataDir ("requests\cleanup-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work -Force | Out-Null
Write-Json "$work\queue.json" $apps          # exactly what the Clean up window writes
& schtasks.exe /Run /TN '\VishwaRekha\CleanupNow' | Out-Null
$lines = @()
for ($i = 0; $i -lt 120; $i++) { $lines = @(Get-Content "$work\results.txt" -ErrorAction SilentlyContinue); if ($lines -match '^DONE') { break }; Start-Sleep -Seconds 3 }
$lines | ForEach-Object { Write-Host "    $_" }
Assert (($lines -match '^DONE').Count -eq 1) 'clean-up finished (DONE)'
Assert ($lines -contains "OK`tVR Life App 1`t") 'silent app 1 removed'
Assert ($lines -contains "OK`tVR Life App 2`t") 'app 2 removed with its quiet uninstaller'
Assert (@($lines | Where-Object { $_ -match '^INTERACTIVE\tVR Life App 3\t' }).Count -eq 1) 'app 3 (needs its own window) handed back to the user'
Assert (@($lines | Where-Object { $_ -match '^FAILED\tIntel Graphics Driver VR Test\t.*needed by Windows' }).Count -eq 1) 'locked app refused even if queued'
Assert (-not (Test-Path "$uninst\VRLife1") -and -not (Test-Path "$uninst\VRLife2")) 'apps 1 and 2 are really gone'
Assert ((Test-Path "$uninst\VRLife3") -and (Test-Path "$uninst\VRLife4")) 'apps 3 and 4 are untouched'

Write-Host '== Clean up window end to end (self-test: opens, loads, selects, uninstalls)'
foreach ($n in 5, 6) {
    $key = "VRLife$n"; $cmd = Join-Path $fake "$key.cmd"
    "@echo off`r`nreg delete `"HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$key`" /f >nul`r`n" | Set-Content $cmd -Encoding ascii
    New-Item "$uninst\$key" -Force | Out-Null
    Set-ItemProperty "$uninst\$key" -Name DisplayName -Value "VR Window App $n"
    Set-ItemProperty "$uninst\$key" -Name UninstallString -Value "`"$cmd`""
}
$st = Join-Path $env:TEMP 'vr-selftest.json'; $res = Join-Path $env:TEMP 'vr-selftest-result.json'
Remove-Item $res -ErrorAction SilentlyContinue
Write-Json $st ([pscustomobject]@{ Select = @('VR Window App 5', 'VR Window App 6'); Result = $res })
# Started exactly like the tray does it: hidden PowerShell
$w = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\AppCleanup.ps1`"", '-SelfTest', "`"$st`"")
if (-not $w.WaitForExit(600000)) { Stop-Process -Id $w.Id -Force; Write-Host '    window did not finish in 10 minutes' }
Get-Content (Join-Path $env:LOCALAPPDATA 'VishwaRekha\cleanup-window.log') -ErrorAction SilentlyContinue | Select-Object -Last 20 | ForEach-Object { Write-Host "    ui: $_" }
$r = Read-Json $res
Assert ($null -ne $r) 'self-test wrote its result'
if ($r) {
    Assert ($r.WindowState -eq 'Normal') "window opened normal (was '$($r.WindowState)'), not minimized"
    Assert ([bool]$r.Visible) 'window was visible'
    Assert ($r.Loaded -gt 5) "window listed $($r.Loaded) apps"
    Assert (@($r.Results | Where-Object { $_ -match '^OK\tVR Window App [56]\t' }).Count -eq 2) 'both selected apps removed from the window'
}
Assert (-not (Test-Path "$uninst\VRLife5") -and -not (Test-Path "$uninst\VRLife6")) 'apps really gone'

Write-Host '== Clean up opens even when an invisible leftover window holds its lock'
$leftover = Join-Path $env:TEMP 'vr-leftover.ps1'
@'
Add-Type -AssemblyName System.Windows.Forms
$m = New-Object System.Threading.Mutex($true, 'Local\VishwaRekhaCleanup')
$f = New-Object System.Windows.Forms.Form; $f.Text = 'Vishwa Rekha - Clean up apps'
$null = $f.Handle      # the window exists but is never shown
[System.Windows.Forms.Application]::Run()
'@ | Set-Content $leftover -Encoding ascii
$lo = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$leftover`"")
Start-Sleep -Seconds 6
Assert (-not (Show-ExistingWindow 'Vishwa Rekha - Clean up apps')) 'an invisible window does not count as open'
$cleanArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\AppCleanup.ps1`"")
$w1 = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList $cleanArgs
Start-Sleep -Seconds 20
Assert (-not $w1.HasExited) 'window stays open next to the leftover'
Assert (Show-ExistingWindow 'Vishwa Rekha - Clean up apps') 'window is visible'
$w2 = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList $cleanArgs
Assert ($w2.WaitForExit(20000)) 'a second click reuses the open window'
. "$AppDir\Common.ps1"; Stop-UserWindows; Start-Sleep -Seconds 2
Assert ($w1.HasExited) 'Stop-UserWindows (used by the installer) closes it'
foreach ($x in $lo, $w1, $w2) { if (-not $x.HasExited) { Stop-Process -Id $x.Id -Force } }

Write-Host '== Loading window shows at once and closes when Clean up apps is open'
Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing
$sw = [Diagnostics.Stopwatch]::StartNew()
Open-WithLoading 'Vishwa Rekha - Clean up apps' "$AppDir\AppCleanup.ps1" 'Opening Clean up apps...'
Assert ($script:Loading -and $script:Loading.Form.Visible) "loading window visible after $($sw.ElapsedMilliseconds) ms"
$lp = $script:Loading.Process
while ($script:Loading -and $sw.Elapsed.TotalSeconds -lt 60) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
Assert (-not $script:Loading) "loading window closed after $($sw.ElapsedMilliseconds) ms"
Assert (Show-ExistingWindow 'Vishwa Rekha - Clean up apps') 'Clean up apps is open'
if ($lp -and -not $lp.HasExited) { Stop-Process -Id $lp.Id -Force }

Write-Host '== Clean-up Stop'
$work2 = Join-Path $DataDir ("requests\cleanup-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work2 -Force | Out-Null
Write-Json "$work2\queue.json" @($apps | Where-Object { $_.Name -eq 'VR Life App 3' })
New-Item -ItemType File "$work2\stop" -Force | Out-Null
& schtasks.exe /Run /TN '\VishwaRekha\CleanupNow' | Out-Null
$l2 = @()
for ($i = 0; $i -lt 60; $i++) { $l2 = @(Get-Content "$work2\results.txt" -ErrorAction SilentlyContinue); if ($l2 -match '^DONE') { break }; Start-Sleep -Seconds 2 }
Assert (($l2 -match '^STOPPED').Count -eq 1 -and -not ($l2 -match '^START')) 'Stop prevents further removals'
foreach ($d in $defs) { Remove-Item "$uninst\$($d.Key)" -Force -ErrorAction SilentlyContinue }

Write-Host '== Tray starts and keeps running'
$tray = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Tray.ps1`"")
Start-Sleep -Seconds 20
$alive = -not $tray.HasExited
if (-not $alive) {
    # A second copy exits at once when the scheduled tray task is already running
    $alive = [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'VishwaRekha\\Tray\.ps1' })
}
Assert $alive 'tray process is running'
if (-not $tray.HasExited) { Stop-Process -Id $tray.Id -Force }

Write-Host '== Uninstall'
& "$AppDir\Uninstall.ps1"
Start-Sleep -Seconds 2
Assert (-not (Get-ScheduledTask -TaskPath '\VishwaRekha\' -ErrorAction SilentlyContinue)) 'tasks removed'
Assert (-not (Test-Path $AppDir)) 'program folder removed'
Assert (-not (Test-Path $DataDir)) 'data folder removed'
Assert (-not (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VishwaRekha')) 'removed from Settings > Apps'
Complete-Tests
