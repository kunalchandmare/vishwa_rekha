# Uninstallers that wait for an answer in a window nobody can see must not hang the
# clean-up, and Stop must work at once. Uses per-user test apps, so it needs no admin rights.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Assert.ps1"
. "$root\src\Common.ps1"
. "$root\src\AppInventory.ps1"
$work = Join-Path $env:TEMP ('vr-stuck-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $work -Force | Out-Null
$uninst = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
$exe = Join-Path $work 'Uninstaller.exe'      # looks like NSIS by name, ignores /S, waits forever
Add-Type -OutputAssembly $exe -OutputType ConsoleApplication -TypeDefinition 'class P { static void Main(string[] a) { System.IO.File.AppendAllText(System.Reflection.Assembly.GetEntryAssembly().Location + ".ran", "x"); System.Threading.Thread.Sleep(-1); } }'

function Start-Removal([string]$Id, [hashtable]$Props, [int]$Idle, [switch]$StopSoon) {
    $key = "$uninst\VRStuck$Id"; New-Item $key -Force | Out-Null
    Set-ItemProperty $key -Name DisplayName -Value "VR Stuck App $Id"
    foreach ($k in $Props.Keys) { Set-ItemProperty $key -Name $k -Value $Props[$k] }
    $dir = Join-Path $work $Id; New-Item -ItemType Directory $dir | Out-Null
    Write-Json "$dir\queue.json" @(Get-InstalledApps | Where-Object { $_.Name -eq "VR Stuck App $Id" })
    $p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$root\src\Remove-Apps.ps1`" -Queue `"$dir\queue.json`" -Results `"$dir\results.txt`" -NoRestorePoint -IdleSeconds $Idle"
    return [pscustomobject]@{ Id = $Id; Dir = $dir; P = $p; Key = $key; StopSoon = [bool]$StopSoon; Sw = [Diagnostics.Stopwatch]::StartNew() }
}
try {
    # All three run at the same time
    $a = Start-Removal 'A' @{ UninstallString = $exe } 10
    $b = Start-Removal 'B' @{ UninstallString = $exe; QuietUninstallString = "`"$exe`" /quiet" } 10
    $c = Start-Removal 'C' @{ UninstallString = $exe; QuietUninstallString = "`"$exe`" /quiet" } 600 -StopSoon
    $until = (Get-Date).AddSeconds(20)
    while (-not ((Test-Path "$($c.Dir)\results.txt") -and (@(Get-Content "$($c.Dir)\results.txt") -match '^START')) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 300 }
    Start-Sleep -Seconds 4
    New-Item -ItemType File "$($c.Dir)\stop" | Out-Null; $stopAt = [Diagnostics.Stopwatch]::StartNew()
    foreach ($j in $a, $b, $c) { [void]$j.P.WaitForExit(45000) }
    foreach ($j in $a, $b, $c) {
        $l = @(Get-Content "$($j.Dir)\results.txt" -ErrorAction SilentlyContinue)
        Assert ($j.P.HasExited) "app $($j.Id): the clean-up did not hang"
        Assert (@($l | Where-Object { $_ -match "^INTERACTIVE\tVR Stuck App $($j.Id)\t" }).Count -eq 1) "app $($j.Id): handed back to the user"
        Assert (($l -match '^DONE').Count -eq 1) "app $($j.Id): results end with DONE"
    }
    Assert ($c.P.HasExited -and ($c.P.ExitTime - $c.P.StartTime).TotalSeconds -lt 45) 'Stop ended a stuck uninstaller without waiting for the 10-minute idle limit'
    Assert (@(Get-Content "$exe.ran" -Raw).Trim().Length -eq 2) 'the uninstaller without a real silent option (app A) was never started hidden'
    $left = @(Get-Process Uninstaller -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
    Assert ($left.Count -eq 0) 'no stuck uninstaller is left running'
} finally {
    foreach ($j in $a, $b, $c) { if ($j) { if (-not $j.P.HasExited) { Stop-Process -Id $j.P.Id -Force }; Remove-Item $j.Key -Recurse -Force -ErrorAction SilentlyContinue } }
    Get-Process Uninstaller -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
    Start-Sleep -Milliseconds 500; Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
Complete-Tests
