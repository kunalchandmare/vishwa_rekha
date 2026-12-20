<#
  Vishwa Rekha - uninstalls a queue of desktop apps (started elevated by AppCleanup.ps1).
  Writes one line per app to the results file: OK|FAILED|REBOOT <tab> name [<tab> detail]
#>
param([Parameter(Mandatory)][string]$Queue, [Parameter(Mandatory)][string]$Results)

$apps = @(Get-Content $Queue -Raw | ConvertFrom-Json)
$log = Join-Path $env:ProgramData 'VishwaRekha\cleanup.log'
function Log($m) { try { Add-Content $log ("{0}  {1}" -f (Get-Date -Format s), $m) } catch { } }
function Result($state, $name, $detail) { Add-Content $Results ("{0}`t{1}`t{2}" -f $state, $name, $detail) }

# Safety net first (Windows allows one restore point per 24 h; that's fine).
try {
    Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
    Checkpoint-Computer -Description 'Vishwa Rekha app clean-up' -RestorePointType APPLICATION_UNINSTALL -ErrorAction Stop
} catch { Log "Restore point skipped: $($_.Exception.Message)" }

function Split-Command([string]$Cmd) {
    $Cmd = $Cmd.Trim()
    if ($Cmd.StartsWith('"')) {
        $end = $Cmd.IndexOf('"', 1)
        return @($Cmd.Substring(1, $end - 1), $Cmd.Substring($end + 1).Trim())
    }
    $m = [regex]::Match($Cmd, '^(.+?\.exe)\s*(.*)$', 'IgnoreCase')
    if ($m.Success) { return @($m.Groups[1].Value, $m.Groups[2].Value) }
    return @($Cmd, '')
}

function Invoke-Uninstall($app) {
    $guid = [regex]::Match("$($app.ProductCode) $($app.Uninstall)", '\{[0-9A-Fa-f-]{36}\}').Value
    if (($app.Msi -or $app.Uninstall -match 'msiexec') -and $guid) {
        $exe = "$env:SystemRoot\System32\msiexec.exe"; $argList = "/x $guid /qn /norestart"
    } elseif ($app.Quiet) {
        $exe, $argList = Split-Command $app.Quiet
    } else {
        # No silent option: the vendor's own uninstaller opens and the user finishes it.
        $exe, $argList = Split-Command $app.Uninstall
    }
    $exe = [Environment]::ExpandEnvironmentVariables($exe)
    if (-not (Test-Path $exe) -and -not (Get-Command $exe -ErrorAction SilentlyContinue)) { throw "Uninstaller not found: $exe" }
    $p = if ($argList) { Start-Process -FilePath $exe -ArgumentList $argList -PassThru } else { Start-Process -FilePath $exe -PassThru }
    if (-not $p.WaitForExit(20 * 60 * 1000)) { throw 'Timed out after 20 minutes' }
    return $p.ExitCode
}

foreach ($app in $apps) {
    Log "Uninstalling $($app.Name)"
    try {
        $code = Invoke-Uninstall $app
        switch ($code) {
            { $_ -in 0, 1605 }    { Result 'OK' $app.Name '' }                 # 1605 = already gone
            { $_ -in 1641, 3010 } { Result 'OK' $app.Name ''; Result 'REBOOT' $app.Name '' }
            default {
                # Many uninstallers return odd codes; trust the registry instead.
                Start-Sleep -Seconds 3
                $still = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
                         Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DisplayName -eq $app.Name }
                if ($still) { Result 'FAILED' $app.Name "exit code $code" } else { Result 'OK' $app.Name '' }
            }
        }
        Log "  exit code $code"
    } catch {
        Result 'FAILED' $app.Name $_.Exception.Message
        Log "  failed: $($_.Exception.Message)"
    }
}
