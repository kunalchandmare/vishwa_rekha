<#
  Removes Vishwa Rekha, and the older "PC Guardian" version if it is still there.
  Microsoft Defender protection settings that were switched on are left on.

  Uninstall.ps1                       remove everything (asks nothing)
  Uninstall.ps1 -Product PCGuardian   remove only the old PC Guardian (used by Install.ps1)
#>
param([string[]]$Product = @('VishwaRekha', 'PCGuardian'))

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Please run Uninstall.cmd (it asks for administrator rights).' -ForegroundColor Red
    exit 1
}

function Remove-Product([string]$Name) {
    $appDir  = Join-Path $env:ProgramFiles $Name
    $dataDir = Join-Path $env:ProgramData $Name
    $tasks = @(Get-ScheduledTask -TaskPath "\$Name\" -ErrorAction SilentlyContinue)
    if (-not $tasks.Count -and -not (Test-Path $appDir) -and -not (Test-Path $dataDir)) { return $false }

    # Stop the tray / worker of every signed-in user
    foreach ($t in $tasks) { Stop-ScheduledTask -InputObject $t -ErrorAction SilentlyContinue }
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='wscript.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match [regex]::Escape("\$Name\") -and $_.ProcessId -ne $PID } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    foreach ($t in $tasks) { Unregister-ScheduledTask -InputObject $t -Confirm:$false -ErrorAction SilentlyContinue }
    try { $s = New-Object -ComObject Schedule.Service; $s.Connect(); $s.GetFolder('\').DeleteFolder($Name, 0) } catch { }

    Remove-Item "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$Name" -Recurse -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    foreach ($dir in $appDir, $dataDir) {
        if (Test-Path $dir) {
            & takeown.exe /f $dir /r /d y 2>&1 | Out-Null          # in case permissions were changed
            & icacls.exe $dir /reset /t /q 2>&1 | Out-Null
            Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path $dir) { Write-Host "Could not delete $dir (a file is in use). Restart and run Uninstall.cmd again." -ForegroundColor Yellow }
        }
    }
    return $true
}

foreach ($p in $Product) {
    if (Remove-Product $p) {
        $label = if ($p -eq 'PCGuardian') { 'PC Guardian (old version)' } else { 'Vishwa Rekha' }
        Write-Host "$label removed." -ForegroundColor Green
    }
}
Write-Host 'Microsoft Defender keeps protecting your PC.'
