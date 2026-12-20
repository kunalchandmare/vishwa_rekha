<#
  Vishwa Rekha - uninstalls a queue of apps (started elevated by AppCleanup.ps1).
  Writes progress to the results file, one line each:
    STEP <tab> text        what is happening (restore point...)
    START <tab> name       starting this app
    OK|FAILED <tab> name <tab> detail
    REBOOT <tab> name      a restart is needed to finish
#>
param([Parameter(Mandatory)][string]$Queue, [Parameter(Mandatory)][string]$Results, [switch]$NoRestorePoint)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Common.ps1')
$logDir = Join-Path $env:ProgramData 'VishwaRekha'
New-Item -ItemType Directory $logDir -Force -ErrorAction SilentlyContinue | Out-Null
$log = Join-Path $logDir 'cleanup.log'
function Log($m) { try { Add-Content $log ("{0}  {1}" -f (Get-Date -Format s), $m) } catch { } }
function Out-Result([string]$State, [string]$Name, [string]$Detail = '') {
    Add-Content -Path $Results -Value ("{0}`t{1}`t{2}" -f $State, $Name, ($Detail -replace '[\t\r\n]+', ' '))
}

$apps = Read-JsonList $Queue
Log "Clean-up started: $($apps.Count) app(s)"
if (-not $apps.Count) { Log 'Queue empty or unreadable'; exit 1 }

# Safety net first (Windows allows one restore point per 24 h; that is fine).
if (-not $NoRestorePoint) {
    Out-Result 'STEP' 'Creating a restore point (can take a minute)...'
    try {
        Checkpoint-Computer -Description 'Vishwa Rekha app clean-up' -RestorePointType APPLICATION_UNINSTALL -ErrorAction Stop
        Log 'Restore point created'
    } catch { Log "Restore point skipped: $($_.Exception.Message)" }
}

function Split-Command([string]$Cmd) {
    $Cmd = [Environment]::ExpandEnvironmentVariables($Cmd.Trim())
    if ($Cmd.StartsWith('"')) {
        $end = $Cmd.IndexOf('"', 1)
        if ($end -gt 0) { return @($Cmd.Substring(1, $end - 1), $Cmd.Substring($end + 1).Trim()) }
    }
    $m = [regex]::Match($Cmd, '^(.+?\.(exe|cmd|bat))(\s+.*)?$', 'IgnoreCase')
    if ($m.Success) { return @($m.Groups[1].Value, $m.Groups[3].Value.Trim()) }
    return @($Cmd, '')
}

function Test-StillInstalled($app) {
    if ($app.Type -eq 'Store') { return [bool](Get-AppxPackage | Where-Object { $_.PackageFullName -eq $app.Package }) }
    if ($app.RegPath) { return (Test-Path -LiteralPath $app.RegPath) }
    return $false
}

function Invoke-Uninstall($app) {
    if ($app.Type -eq 'Store') {
        Remove-AppxPackage -Package $app.Package -ErrorAction Stop
        return 0
    }
    $guid = [regex]::Match("$($app.ProductCode) $($app.Uninstall)", '\{[0-9A-Fa-f-]{36}\}').Value
    if (($app.Msi -or $app.Uninstall -match 'msiexec') -and $guid) {
        $exe = "$env:SystemRoot\System32\msiexec.exe"; $argList = "/x $guid /qn /norestart"
    } elseif ($app.Quiet) {
        $exe, $argList = Split-Command $app.Quiet
    } else {
        $exe, $argList = Split-Command $app.Uninstall
        $leaf = [IO.Path]::GetFileName($exe)
        # Add the silent switch of the common installer engines
        if ($leaf -match '^unins\d+\.exe$') { $argList = "$argList /VERYSILENT /SUPPRESSMSGBOXES /NORESTART".Trim() }   # Inno Setup
        elseif ($leaf -match '^(uninst|uninstall|un_a)[\w-]*\.exe$' -and $argList -notmatch '(^|\s)/S(\s|$)') { $argList = "$argList /S".Trim() }   # NSIS
    }
    if (-not (Test-Path -LiteralPath $exe) -and -not (Get-Command $exe -ErrorAction SilentlyContinue)) { throw "Uninstaller not found: $exe" }
    Log "  run: `"$exe`" $argList"
    $p = if ($argList) { Start-Process -FilePath $exe -ArgumentList $argList -PassThru } else { Start-Process -FilePath $exe -PassThru }
    if (-not $p.WaitForExit(20 * 60 * 1000)) { throw 'Timed out after 20 minutes' }
    return $p.ExitCode
}

foreach ($app in $apps) {
    $name = [string]$app.Name
    Out-Result 'START' $name
    Log "Uninstalling $name ($($app.Type))"
    try {
        $code = Invoke-Uninstall $app
        Log "  exit code $code"
        # Many uninstallers hand off to a copy of themselves and exit at once,
        # so wait up to 3 minutes for the app to really disappear.
        $gone = $false
        for ($i = 0; $i -lt 90; $i++) {
            if (-not (Test-StillInstalled $app)) { $gone = $true; break }
            Start-Sleep -Seconds 2
        }
        if ($gone -or $code -eq 1605) {
            Out-Result 'OK' $name
            if ($code -in 1641, 3010) { Out-Result 'REBOOT' $name }
        } else {
            Out-Result 'FAILED' $name "still installed (exit code $code; the uninstall may have been cancelled)"
        }
    } catch {
        Out-Result 'FAILED' $name $_.Exception.Message
        Log "  failed: $($_.Exception.Message)"
    }
}
Log 'Clean-up finished'
