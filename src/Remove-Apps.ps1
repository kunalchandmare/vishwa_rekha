<#
  Vishwa Rekha - removes the apps picked in "Clean up apps".

  Normal use: the \VishwaRekha\CleanupNow task runs this as SYSTEM with
  -FromRequests. It picks up %ProgramData%\VishwaRekha\requests\cleanup-*\queue.json
  written by the Clean up window. No admin prompt is needed.

  For safety it never runs a command taken from the queue: it only takes the
  app's registry key / Store package name, re-reads the uninstall command from
  the machine registry (which only admins can change) and refuses anything
  Vishwa Rekha marks as needed by Windows or hardware.

  Fallback: -Queue <file> -Results <file> (run elevated by the window itself).

  Progress is written to results.txt, one line each:
    STEP <tab> text | START <tab> name | OK|FAILED <tab> name <tab> detail
    INTERACTIVE <tab> name <tab> regpath   (has no silent uninstall: the window runs it for the user)
    REBOOT <tab> name | DONE
  Writing a 'stop' file into the request folder stops after the current app.
#>
param([string]$Queue, [string]$Results, [switch]$FromRequests, [switch]$NoRestorePoint)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Common.ps1')
. (Join-Path $here 'AppInventory.ps1')
$DataDir = Join-Path $env:ProgramData 'VishwaRekha'
New-Item -ItemType Directory $DataDir -Force -ErrorAction SilentlyContinue | Out-Null
$log = Join-Path $DataDir 'cleanup.log'
function Log($m) { try { Add-Content $log ("{0}  {1}" -f (Get-Date -Format s), $m) } catch { } }

$IsSystem = ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18')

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

# Builds the silent uninstall command for a registry entry, or $null if the app has none.
function Get-SilentCommand($props, [string]$keyName) {
    $guid = [regex]::Match("$keyName $($props.UninstallString)", '\{[0-9A-Fa-f-]{36}\}').Value
    if (($props.WindowsInstaller -eq 1 -or $props.UninstallString -match 'msiexec') -and $guid) {
        return @("$env:SystemRoot\System32\msiexec.exe", "/x $guid /qn /norestart")
    }
    if ($props.QuietUninstallString) { return (Split-Command $props.QuietUninstallString) }
    if (-not $props.UninstallString) { return $null }
    $exe, $argList = Split-Command $props.UninstallString
    $leaf = [IO.Path]::GetFileName($exe)
    if ($leaf -match '^unins\d+\.exe$') { return @($exe, "$argList /VERYSILENT /SUPPRESSMSGBOXES /NORESTART".Trim()) }       # Inno Setup
    if ($leaf -match '^(uninst|uninstall|un_a)[\w-]*\.exe$') {                                                               # NSIS
        if ($argList -notmatch '(^|\s)/S(\s|$)') { $argList = "$argList /S".Trim() }
        return @($exe, $argList)
    }
    if ($leaf -match '\.(cmd|bat)$') { return @($exe, $argList) }      # scripts need no window
    return $null
}

function Test-StillInstalled($app) {
    if ($app.Type -eq 'Store') {
        $all = if ($IsSystem) { Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue } else { Get-AppxPackage -ErrorAction SilentlyContinue }
        return [bool]($all | Where-Object { $_.PackageFullName -eq $app.Package })
    }
    return (Test-Path -LiteralPath $app.RegPath)
}

function Remove-One($app, [string]$Results) {
    $name = [string]$app.Name
    function Out-R([string]$S, [string]$D = '') { Add-Content -Path $Results -Value ("{0}`t{1}`t{2}" -f $S, $name, ($D -replace '[\t\r\n]+', ' ')) }
    Out-R 'START'
    Log "Uninstalling $name ($($app.Type))"
    try {
        if ((Get-Advice $name).Kind -eq 'Keep') { Out-R 'FAILED' 'needed by Windows or your hardware, not removed'; return }
        $code = 0
        if ($app.Type -eq 'Store') {
            if ($IsSystem) { Remove-AppxPackage -Package $app.Package -AllUsers -ErrorAction Stop }
            else { Remove-AppxPackage -Package $app.Package -ErrorAction Stop }
        } else {
            $path = [string]$app.RegPath
            if (-not $path -or -not (Test-Path -LiteralPath $path)) { Out-R 'OK'; return }   # already gone
            $isMachine = $path -match 'HKEY_LOCAL_MACHINE|^HKLM:'
            if ($IsSystem -and -not $isMachine) { Out-R 'INTERACTIVE' $path; return }      # per-user app: run as the user
            $props = Get-ItemProperty -LiteralPath $path
            $cmd = Get-SilentCommand $props (Split-Path $path -Leaf)
            if (-not $cmd) {
                if ($IsSystem) { Out-R 'INTERACTIVE' $path; return }     # needs its own window in the user's session
                $cmd = Split-Command $props.UninstallString               # elevated fallback runs it visibly
            }
            $exe, $argList = $cmd
            if (-not (Test-Path -LiteralPath $exe) -and -not (Get-Command $exe -ErrorAction SilentlyContinue)) { throw "Uninstaller not found: $exe" }
            Log "  run: `"$exe`" $argList"
            $p = if ($argList) { Start-Process -FilePath $exe -ArgumentList $argList -PassThru -WindowStyle Hidden } else { Start-Process -FilePath $exe -PassThru -WindowStyle Hidden }
            if (-not $p.WaitForExit(20 * 60 * 1000)) { try { $p.Kill() } catch { }; throw 'Timed out after 20 minutes' }
            $code = $p.ExitCode
            Log "  exit code $code"
        }
        # Many uninstallers hand off to a copy of themselves and exit at once: wait up to 3 minutes.
        $gone = $false
        for ($i = 0; $i -lt 90; $i++) { if (-not (Test-StillInstalled $app)) { $gone = $true; break }; Start-Sleep -Seconds 2 }
        if ($gone -or $code -eq 1605) { Out-R 'OK'; if ($code -in 1641, 3010) { Out-R 'REBOOT' } }
        else { Out-R 'FAILED' "still installed after uninstall (exit code $code)" }
    } catch {
        Out-R 'FAILED' $_.Exception.Message
        Log "  failed: $($_.Exception.Message)"
    }
}

function Invoke-Queue([string]$QueueFile, [string]$ResultsFile) {
    $dir = Split-Path $QueueFile
    $apps = Read-JsonList $QueueFile
    Log "Clean-up started: $($apps.Count) app(s) as $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
    if (-not $apps.Count) { Add-Content $ResultsFile "DONE`t`t"; return }
    if (-not $NoRestorePoint) {
        Add-Content $ResultsFile "STEP`tCreating a restore point (can take a minute)...`t"
        try { Checkpoint-Computer -Description 'Vishwa Rekha app clean-up' -RestorePointType APPLICATION_UNINSTALL -ErrorAction Stop; Log 'Restore point created' }
        catch { Log "Restore point skipped: $($_.Exception.Message)" }
    }
    foreach ($app in $apps) {
        if (Test-Path (Join-Path $dir 'stop')) { Add-Content $ResultsFile "STOPPED`t`t"; Log 'Stopped by the user'; break }
        Remove-One $app $ResultsFile
    }
    Add-Content $ResultsFile "DONE`t`t"
    Log 'Clean-up finished'
}

if ($FromRequests) {
    foreach ($d in Get-ChildItem (Join-Path $DataDir 'requests') -Directory -Filter 'cleanup-*' -ErrorAction SilentlyContinue) {
        $q = Join-Path $d.FullName 'queue.json'
        $taken = Join-Path $d.FullName 'queue.taken'
        if (-not (Test-Path $q)) { continue }
        try { Move-Item $q $taken -ErrorAction Stop } catch { continue }    # claim it (another run may have)
        Invoke-Queue $taken (Join-Path $d.FullName 'results.txt')
    }
    # Tidy request folders older than a day
    Get-ChildItem (Join-Path $DataDir 'requests') -Directory -Filter 'cleanup-*' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
} elseif ($Queue -and $Results) {
    Invoke-Queue $Queue $Results
} else {
    Write-Host 'Usage: Remove-Apps.ps1 -FromRequests | -Queue <file> -Results <file>'
    exit 2
}
