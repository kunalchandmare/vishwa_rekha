<#
  Removes Vishwa Rekha. Windows Defender protection settings it switched on are left on.
#>
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Please run Uninstall.cmd (it asks for administrator rights).' -ForegroundColor Red
    exit 1
}
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -match 'VishwaRekha\\(Tray|Worker)\.ps1' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
foreach ($t in 'Worker', 'WorkerNow', 'Tray') {
    Unregister-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName $t -Confirm:$false -ErrorAction SilentlyContinue
}
try { $s = New-Object -ComObject Schedule.Service; $s.Connect(); $s.GetFolder('\').DeleteFolder('VishwaRekha', 0) } catch { }
Remove-Item (Join-Path $env:ProgramFiles 'VishwaRekha') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:ProgramData 'VishwaRekha') -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'Vishwa Rekha removed. Microsoft Defender keeps protecting your PC.' -ForegroundColor Green
