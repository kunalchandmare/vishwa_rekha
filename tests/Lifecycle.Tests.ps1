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
foreach ($t in 'Worker', 'WorkerNow', 'Tray') { Assert ([bool](Get-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName $t -ErrorAction SilentlyContinue)) "task $t registered" }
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
