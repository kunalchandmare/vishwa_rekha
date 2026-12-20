<#
  Vishwa Rekha - cancels a running check at once (run as SYSTEM by the
  \VishwaRekha\StopNow task when you click Stop).
  Ends the worker and everything it started (Windows Update search, Dell scan,
  Defender scan) and marks the steps that did not run as skipped.
#>
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Common.ps1')
$DataDir = Join-Path $env:ProgramData 'VishwaRekha'
$log = Join-Path $DataDir 'worker.log'
function Log($m) { try { Add-Content $log ("{0}  {1}" -f (Get-Date -Format s), $m) } catch { } }

# 1. The worker processes and all their children
$procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
$kill = New-Object System.Collections.Generic.HashSet[int]
foreach ($p in $procs) { if ($p.CommandLine -match 'VishwaRekha\\Worker\.ps1' -and $p.ProcessId -ne $PID) { [void]$kill.Add([int]$p.ProcessId) } }
do {
    $added = $false
    foreach ($p in $procs) { if ($kill.Contains([int]$p.ParentProcessId) -and -not $kill.Contains([int]$p.ProcessId)) { [void]$kill.Add([int]$p.ProcessId); $added = $true } }
} while ($added)
foreach ($id in $kill) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
foreach ($t in 'Worker', 'WorkerNow') { & schtasks.exe /End /TN "\VishwaRekha\$t" 2>&1 | Out-Null }

# 2. A Defender scan started by the check
$mpcmd = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
if (Test-Path $mpcmd) { & $mpcmd -Scan -Cancel 2>&1 | Out-Null }

# 3. Leave a clean status behind
$st = Read-Json (Join-Path $DataDir 'status.json')
if ($st) {
    $checks = @($st.Checks | ForEach-Object {
        if ($_.Result -eq 'Pending') { [pscustomobject]@{ Name = $_.Name; Result = 'Skipped'; Detail = 'Stopped by you. Click Check now to run it.' } } else { $_ }
    })
    $overall = 'Protected'
    if ($checks | Where-Object { $_.Result -eq 'Warn' -and $_.Name -ne 'Vishwa Rekha version' }) { $overall = 'Attention' }
    if ($checks | Where-Object { $_.Result -eq 'Bad' }) { $overall = 'At risk' }
    $st.Checks = $checks; $st.Overall = $overall; $st.Step = $null
    $st | Add-Member -NotePropertyName Stopped -NotePropertyValue $true -Force
    $st | Add-Member -NotePropertyName StepNo -NotePropertyValue 0 -Force
    $st.LastRun = (Get-Date).ToString('s')
    Write-Json (Join-Path $DataDir 'status.json') $st
}
Remove-Item (Join-Path $DataDir 'requests\stop') -Force -ErrorAction SilentlyContinue
Log "Check stopped by the user ($($kill.Count) process(es) ended)"
