<#
  Vishwa Rekha - background worker (runs as SYSTEM from a scheduled task).

  What it does on every run:
    * Keeps Microsoft Defender fully switched on (real-time, cloud, behaviour,
      PUA blocking, network protection) and repairs anything that got turned off.
    * Pulls the newest threat definitions so new threats are covered.
    * Removes any active threats and reports new detections.
    * Keeps the firewall and SmartScreen on.
    * Runs a quick scan daily and a low-priority full scan weekly.
    * Checks Windows Update and Dell Command | Update for pending updates.
    * Writes status.json / events.json to %ProgramData%\VishwaRekha for the tray app.
#>
param([switch]$Force, [switch]$InstallUpdate)

$ErrorActionPreference = 'Continue'
# Stay out of the way: everything this run starts (scans, Dell scan) inherits low priority.
try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal' } catch { }
$DataDir    = Join-Path $env:ProgramData 'VishwaRekha'
$StatusFile = Join-Path $DataDir 'status.json'
$EventsFile = Join-Path $DataDir 'events.json'
$StateFile  = Join-Path $DataDir 'state.json'
$ConfigFile = Join-Path $DataDir 'config.json'
$LogFile    = Join-Path $DataDir 'worker.log'
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
$ReqDir = Join-Path $DataDir 'requests'
if (-not (Test-Path $ReqDir)) {
    New-Item -ItemType Directory $ReqDir -Force | Out-Null
    & icacls.exe $ReqDir /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null     # Users may drop request files here
}
$StopFile = Join-Path $ReqDir 'stop'

# Only one worker at a time
$mutex = New-Object System.Threading.Mutex($false, 'Global\VishwaRekhaWorker')
# A scheduled run skips if one is already running; a run the user asked for waits its turn.
$waitMs = if ($Force -or $InstallUpdate) { 600000 } else { 0 }
try { $got = $mutex.WaitOne($waitMs) } catch [System.Threading.AbandonedMutexException] { $got = $true }
if (-not $got) { exit 0 }

function Write-Log([string]$Message) {
    try {
        if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 1MB) {
            Move-Item $LogFile "$LogFile.old" -Force
        }
        Add-Content -Path $LogFile -Value ("{0}  {1}" -f (Get-Date -Format s), $Message)
    } catch { }
}

. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Common.ps1')

function Get-Prop($Object, [string]$Name, $Default) {
    if ($null -ne $Object -and $Object.PSObject.Properties.Name -contains $Name -and $null -ne $Object.$Name) {
        return $Object.$Name
    }
    return $Default
}

# ---------------------------------------------------------------- config/state
$cfgRaw = Read-Json $ConfigFile $null
$Config = @{
    RansomwareProtection     = [bool](Get-Prop $cfgRaw 'RansomwareProtection' $false)
    AttackSurfaceReduction   = [string](Get-Prop $cfgRaw 'AttackSurfaceReduction' 'Warn')   # Off | Audit | Warn | Block
    DefinitionMaxAgeHours    = [int](Get-Prop $cfgRaw 'DefinitionMaxAgeHours' 4)
    QuickScanEveryHours      = [int](Get-Prop $cfgRaw 'QuickScanEveryHours' 24)
    FullScanEveryDays        = [int](Get-Prop $cfgRaw 'FullScanEveryDays' 7)
    DellCheckEveryHours      = [int](Get-Prop $cfgRaw 'DellCheckEveryHours' 12)
    DellAutoInstall          = [bool](Get-Prop $cfgRaw 'DellAutoInstall' $false)
    WindowsUpdateCheckHours  = [int](Get-Prop $cfgRaw 'WindowsUpdateCheckHours' 12)
    AutoUpdate               = [string](Get-Prop $cfgRaw 'AutoUpdate' 'Ask')
    UpdateCheckHours         = [int](Get-Prop $cfgRaw 'UpdateCheckHours' 24)
    UpdateRepo               = [string](Get-Prop $cfgRaw 'UpdateRepo' 'kunalchandmare/vishwa_rekha')
    UpdateToken              = [string](Get-Prop $cfgRaw 'UpdateToken' '')
}
$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path

$stRaw = Read-Json $StateFile $null
$State = @{
    LastEventId       = [int](Get-Prop $stRaw 'LastEventId' 0)
    LastThreatCheck   = [string](Get-Prop $stRaw 'LastThreatCheck' ((Get-Date).AddDays(-1).ToString('o')))
    LastQuickScan     = [string](Get-Prop $stRaw 'LastQuickScan' '2000-01-01T00:00:00')
    LastFullScan      = [string](Get-Prop $stRaw 'LastFullScan' ((Get-Date).ToString('s')))   # first full scan after a week, not right after install
    LastDellCheck     = [string](Get-Prop $stRaw 'LastDellCheck' '2000-01-01T00:00:00')
    LastWUCheck       = [string](Get-Prop $stRaw 'LastWUCheck' '2000-01-01T00:00:00')
    DellUpdates       = @(Get-Prop $stRaw 'DellUpdates' @())
    DellStatus        = [string](Get-Prop $stRaw 'DellStatus' 'Not checked yet')
    DellOk            = [bool](Get-Prop $stRaw 'DellOk' $true)
    WUPending         = [int](Get-Prop $stRaw 'WUPending' 0)
    WUStatus          = [string](Get-Prop $stRaw 'WUStatus' 'Not checked yet')
    LastDellSignature = [string](Get-Prop $stRaw 'LastDellSignature' '')
    LastAppUpdateCheck = [string](Get-Prop $stRaw 'LastAppUpdateCheck' '2000-01-01T00:00:00')
    UpdateAvailable   = [string](Get-Prop $stRaw 'UpdateAvailable' '')
    UpdateNotified    = [string](Get-Prop $stRaw 'UpdateNotified' '')
    UpdatePage        = [string](Get-Prop $stRaw 'UpdatePage' '')
    UpdateError       = [string](Get-Prop $stRaw 'UpdateError' '')
}

$events = Read-JsonList $EventsFile
$newEvents = New-Object System.Collections.ArrayList
function Add-Event([string]$Level, [string]$Title, [string]$Text) {
    $State.LastEventId++
    [void]$newEvents.Add([pscustomobject]@{
        Id = $State.LastEventId; Time = (Get-Date).ToString('s'); Level = $Level; Title = $Title; Text = $Text
    })
    Write-Log "EVENT [$Level] $Title - $Text"
}

$Checks = New-Object System.Collections.ArrayList
function Add-Check([string]$Name, [string]$Result, [string]$Detail) {
    # Result: OK | Warn | Bad
    [void]$Checks.Add([pscustomobject]@{ Name = $Name; Result = $Result; Detail = $Detail })
}

function Hours-Since([string]$Iso) {
    try { return ((Get-Date) - [datetime]$Iso).TotalHours } catch { return 99999 }
}

Write-Log "Worker started (Force=$Force)"
# Never die half-way: log the error and carry on with the next step.
trap { Write-Log "ERROR line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)"; continue }

# Show progress in the tray while slow steps run.
# The tray's "Stop" button drops a 'stop' file; every step checks for it.
function Test-Stop { return (Test-Path $StopFile) }
function Stop-Run {
    Remove-Item $StopFile -Force -ErrorAction SilentlyContinue
    Write-Log 'Stopped by the user'
    $skipped = @($script:CurrentPending | ForEach-Object { [pscustomobject]@{ Name = $_; Result = 'Skipped'; Detail = 'Stopped by you. Click Check now to run it.' } })
    $prev = Read-Json $StatusFile $null
    $overall = 'Protected'
    if ($Checks | Where-Object { $_.Result -eq 'Warn' -and $_.Name -ne 'Vishwa Rekha version' }) { $overall = 'Attention' }
    if ($Checks | Where-Object { $_.Result -eq 'Bad' }) { $overall = 'At risk' }
    Write-Json $StatusFile ([pscustomobject]@{
        Overall = $overall; Step = $null; StepNo = 0; StepCount = 0; Stopped = $true
        Version = $(if ($prev) { $prev.Version } else { '' }); UpdateAvailable = $State.UpdateAvailable
        LastRun = (Get-Date).ToString('s'); Checks = @($Checks) + $skipped; DellUpdates = @($State.DellUpdates)
        LastQuickScan = $State.LastQuickScan; LastFullScan = $State.LastFullScan
    })
    $all = @($events) + @($newEvents); Write-Json $EventsFile @($all)
    Write-Json $StateFile ([pscustomobject]$State)
    $mutex.ReleaseMutex()
    exit 0
}

# Show progress in the tray while steps run ("step 3 of 7: Windows Update").
function Save-Progress([string]$Step, [string[]]$Pending) {
    $script:CurrentPending = @($Pending)
    if (Test-Stop) { Stop-Run }
    $list = @($Checks) + @($Pending | ForEach-Object { [pscustomobject]@{ Name = $_; Result = 'Pending'; Detail = 'Waiting...' } })
    if ($list.Count -gt @($Checks).Count) { $list[@($Checks).Count].Detail = 'Checking now...' }
    $prev = Read-Json $StatusFile $null
    Write-Json $StatusFile ([pscustomobject]@{
        Overall = 'Checking'; Step = $Step
        StepNo = $allSteps.Count - @($Pending).Count + 1; StepCount = $allSteps.Count
        Version = $(if ($prev) { $prev.Version } else { '' }); UpdateAvailable = $State.UpdateAvailable
        LastRun = if ($prev) { $prev.LastRun } else { (Get-Date).ToString('s') }
        Checks = $list; DellUpdates = @($State.DellUpdates)
        LastQuickScan = $State.LastQuickScan; LastFullScan = $State.LastFullScan
    })
}
$allSteps = 'Antivirus & threat definitions', 'Firewall', 'SmartScreen (unsafe downloads)', 'User Account Control', 'Windows Update', 'Dell drivers', 'Vishwa Rekha version'
$script:CurrentPending = @($allSteps)
# A stop left over from an earlier run must not cancel this one
Remove-Item $StopFile -Force -ErrorAction SilentlyContinue
Save-Progress 'antivirus and threat definitions' $allSteps

# ---------------------------------------------------------------- 0. Self-repair
# Re-creates the helper tasks if they are missing (e.g. after an update added new ones).
function Confirm-Task([string]$Name, [string]$Script, [string]$Extra, [string]$Description) {
    if (Get-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName $Name -ErrorAction SilentlyContinue) { return }
    try {
        $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $a = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AppDir\$Script`" $Extra"
        $st = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances Queue
        $pr = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskPath '\VishwaRekha\' -TaskName $Name -Action $a -Settings $st -Principal $pr -Description $Description -Force | Out-Null
        $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
        $svc.GetFolder('\VishwaRekha').GetTask($Name).SetSecurityDescriptor('D:(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;AU)', 0)
        Write-Log "Created missing task $Name"
    } catch { Write-Log "Could not create task ${Name}: $($_.Exception.Message)" }
}
Confirm-Task 'CleanupNow' 'Remove-Apps.ps1' '-FromRequests' 'Vishwa Rekha: removes the apps picked in Clean up apps.'
Confirm-Task 'StopNow' 'Stop-Check.ps1' '' 'Vishwa Rekha: stops a running check.'

# ---------------------------------------------------------------- 1. Defender
$defenderUsable = $false
try {
    $svc = Get-Service -Name WinDefend -ErrorAction Stop
    if ($svc.Status -ne 'Running') {
        try { Start-Service WinDefend -ErrorAction Stop; Add-Event 'Warn' 'Antivirus restarted' 'Microsoft Defender service was stopped and has been started again.' } catch { }
    }
    $mp = Get-MpComputerStatus -ErrorAction Stop
    $defenderUsable = $true
} catch {
    Add-Check 'Antivirus engine' 'Bad' "Microsoft Defender is not available: $($_.Exception.Message)"
}

if ($defenderUsable) {
    if ($mp.AMRunningMode -and $mp.AMRunningMode -ne 'Normal') {
        # Another antivirus is installed and Defender is in passive mode
        Add-Check 'Antivirus engine' 'Warn' "Defender is in '$($mp.AMRunningMode)' mode (another antivirus may be active)."
    }

    # Self-healing: force every protection layer on. Tamper Protection may block
    # some of these calls, which is fine because then they cannot be turned off either.
    $prefs = @{
        DisableRealtimeMonitoring     = $false
        DisableBehaviorMonitoring     = $false
        DisableIOAVProtection         = $false
        DisableScriptScanning         = $false
        DisableBlockAtFirstSeen       = $false
        DisableArchiveScanning        = $false
        DisableEmailScanning          = $false
        DisableRemovableDriveScanning = $false
        MAPSReporting                 = 2          # Advanced cloud protection
        SubmitSamplesConsent          = 1          # Send safe samples automatically
        CloudBlockLevel               = 2          # High
        CloudExtendedTimeout          = 30
        PUAProtection                 = 1          # Block potentially unwanted apps
        EnableNetworkProtection       = 1          # Block malicious sites/IPs in every browser/app
        SignatureUpdateInterval       = [Math]::Max(1, $Config.DefinitionMaxAgeHours)
        CheckForSignaturesBeforeRunningScan = $true
        EnableLowCpuPriority          = $true      # keep scans lightweight
        ScanAvgCPULoadFactor          = 30
    }
    if ($Config.RansomwareProtection) { $prefs.EnableControlledFolderAccess = 1 }
    foreach ($k in $prefs.Keys) {
        try { $p = @{ $k = $prefs[$k]; ErrorAction = 'Stop' }; Set-MpPreference @p } catch { Write-Log "Set-MpPreference $k failed: $($_.Exception.Message)" }
    }

    # Attack Surface Reduction rules that are safe for home PCs
    if ($Config.AttackSurfaceReduction -ne 'Off') {
        $asrAction = @{ Audit = 2; Warn = 6; Block = 1 }[$Config.AttackSurfaceReduction]
        if ($null -eq $asrAction) { $asrAction = 6 }
        # Microsoft's "standard protection" rules: very low false-positive rate, always Block
        $standard = @(
            '9E6C4E1F-7D60-472F-BA1A-A39EF669E4B2', # credential stealing from LSASS
            '56A863A9-875E-4185-98A7-B882C64B5CE5', # abused vulnerable signed drivers
            'E6DB77E5-3DF2-4CF1-B95A-636979351E5B'  # persistence through WMI event subscription
        )
        # Rules that can occasionally hit legitimate apps: use the configured mode
        $tunable = @(
            'BE9BA2D9-53EA-4CDC-84E5-9B1EEEE46550', # executable content from email/webmail
            'D4F940AB-401B-4EFC-AADC-AD5F3C50688A', # Office creating child processes
            '3B576869-A4EC-4529-8536-B80A7769E899', # Office creating executable content
            '75668C1F-73B5-4CF0-BB93-3ECF5CB7CC84', # Office injecting into other processes
            '5BEB7EFE-FD9A-4556-801D-275E5FFC04CC', # obfuscated scripts
            '92E97FA1-2EDF-4476-BDD6-9DD0B4DDDC7B', # Win32 API calls from Office macros
            'B2B3F03D-6A65-4F7B-A9C7-1C7EF74A9BA4'  # untrusted USB processes
        )
        try {
            Add-MpPreference -AttackSurfaceReductionRules_Ids $standard -AttackSurfaceReductionRules_Actions ($standard | ForEach-Object { 1 }) -ErrorAction Stop
            Add-MpPreference -AttackSurfaceReductionRules_Ids $tunable -AttackSurfaceReductionRules_Actions ($tunable | ForEach-Object { $asrAction }) -ErrorAction Stop
        } catch { Write-Log "ASR rules failed: $($_.Exception.Message)" }
    }

    # Fresh definitions = protection against new threats
    $sigAge = ((Get-Date) - $mp.AntivirusSignatureLastUpdated).TotalHours
    if ($Force -or $sigAge -ge $Config.DefinitionMaxAgeHours) {
        try {
            Update-MpSignature -ErrorAction Stop
            Write-Log 'Threat definitions updated'
        } catch {
            try { & "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -SignatureUpdate -MMPC | Out-Null } catch { }
        }
    }

    $mp = Get-MpComputerStatus
    $sigAge = ((Get-Date) - $mp.AntivirusSignatureLastUpdated).TotalHours

    if ($mp.RealTimeProtectionEnabled -and $mp.AntivirusEnabled) {
        Add-Check 'Real-time virus & malware protection' 'OK' 'On'
    } else {
        Add-Check 'Real-time virus & malware protection' 'Bad' 'Off and could not be turned back on'
        Add-Event 'Bad' 'Real-time protection is OFF' 'Vishwa Rekha could not switch it back on. Open Windows Security to check.'
    }
    if ($mp.BehaviorMonitorEnabled) { Add-Check 'Behaviour monitoring' 'OK' 'On' } else { Add-Check 'Behaviour monitoring' 'Warn' 'Off' }

    $pref = Get-MpPreference
    if ($pref.EnableNetworkProtection -eq 1) { Add-Check 'Internet protection (malicious sites)' 'OK' 'Network protection on' }
    else { Add-Check 'Internet protection (malicious sites)' 'Warn' 'Network protection off' }
    if ($pref.PUAProtection -eq 1) { Add-Check 'Unwanted / adware apps' 'OK' 'Blocked' } else { Add-Check 'Unwanted / adware apps' 'Warn' 'Not blocked' }
    if ($pref.MAPSReporting -gt 0) { Add-Check 'Cloud protection (new threats)' 'OK' 'On' } else { Add-Check 'Cloud protection (new threats)' 'Warn' 'Off' }
    if ($mp.IsTamperProtected) { Add-Check 'Tamper protection' 'OK' 'On' }
    else { Add-Check 'Tamper protection' 'Warn' 'Off. Turn it on in Windows Security > Virus & threat protection settings' }

    $defVer = "$($mp.AntivirusSignatureVersion), updated $([int]$sigAge) h ago"
    if ($sigAge -le 24) { Add-Check 'Threat definitions' 'OK' $defVer }
    elseif ($sigAge -le 72) { Add-Check 'Threat definitions' 'Warn' $defVer }
    else {
        Add-Check 'Threat definitions' 'Bad' $defVer
        Add-Event 'Bad' 'Threat definitions are out of date' 'Updates are failing. Check your internet connection.'
    }

    # Threats: clean anything active, report anything new
    try {
        $since = [datetime]$State.LastThreatCheck
        $threats = @(Get-MpThreat -ErrorAction SilentlyContinue)
        $byId = @{}; foreach ($t in $threats) { $byId[[string]$t.ThreatID] = $t }
        $detections = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt $since })
        foreach ($d in $detections) {
            $name = $byId[[string]$d.ThreatID].ThreatName
            if (-not $name) { $name = "Threat ID $($d.ThreatID)" }
            $file = ($d.Resources | Select-Object -First 1) -replace '^file:_', ''
            Add-Event 'Bad' "Threat blocked: $name" "Found in $file. It has been handled by Microsoft Defender."
        }
        $active = @($threats | Where-Object { $_.IsActive })
        if ($active.Count -gt 0) {
            Remove-MpThreat -ErrorAction SilentlyContinue
            Add-Event 'Bad' "Removed $($active.Count) active threat(s)" (($active | ForEach-Object { $_.ThreatName }) -join ', ')
        }
        $State.LastThreatCheck = (Get-Date).ToString('o')
        $recent = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-7) }).Count
        if ($recent -eq 0) { Add-Check 'Threats (last 7 days)' 'OK' 'None found' }
        else { Add-Check 'Threats (last 7 days)' 'Warn' "$recent blocked or removed" }
    } catch { Write-Log "Threat check failed: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------- 2. Firewall
Save-Progress 'firewall and browser protection' $allSteps[1..6]
try {
    $off = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled })
    if ($off.Count -gt 0) {
        $names = ($off | ForEach-Object { $_.Name }) -join ', '
        Set-NetFirewallProfile -Profile Domain, Public, Private -Enabled True -DefaultInboundAction Block -ErrorAction Stop
        Add-Event 'Warn' 'Firewall turned back on' "The firewall was off for: $names."
    }
    Add-Check 'Firewall' 'OK' 'On for all networks'
} catch { Add-Check 'Firewall' 'Bad' "Could not check: $($_.Exception.Message)" }

# ---------------------------------------------------------------- 3. SmartScreen
try {
    $ssKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer'
    $ss = (Get-ItemProperty -Path $ssKey -Name SmartScreenEnabled -ErrorAction SilentlyContinue).SmartScreenEnabled
    if ($ss -eq 'Off') {
        Set-ItemProperty -Path $ssKey -Name SmartScreenEnabled -Value 'Warn'
        Add-Event 'Warn' 'SmartScreen turned back on' 'Warnings for unknown downloaded apps are on again.'
    }
    Add-Check 'SmartScreen (unsafe downloads)' 'OK' 'On'
} catch { Add-Check 'SmartScreen (unsafe downloads)' 'Warn' 'Could not check' }

# ---------------------------------------------------------------- 4. UAC
$lua = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -ErrorAction SilentlyContinue).EnableLUA
if ($lua -eq 1) { Add-Check 'User Account Control' 'OK' 'On' } else { Add-Check 'User Account Control' 'Bad' 'Off. Apps can change your PC without asking' }

# ---------------------------------------------------------------- 5. Windows Update
Save-Progress 'Windows Update' $allSteps[4..6]
if ($Force -or (Hours-Since $State.LastWUCheck) -ge $Config.WindowsUpdateCheckHours) {
    try {
        # The Windows Update search can hang on some PCs, so it runs in a job with a 5 minute limit.
        $job = Start-Job -ScriptBlock {
            $r = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().Search("IsInstalled=0 and Type='Software' and IsHidden=0")
            [pscustomobject]@{ Count = $r.Updates.Count; Security = @($r.Updates | Where-Object { $_.MsrcSeverity }).Count }
        }
        $until = (Get-Date).AddMinutes(5)
        while (-not (Wait-Job $job -Timeout 2)) {
            if (Test-Stop) { Stop-Job $job; Remove-Job $job -Force; Stop-Run }
            if ((Get-Date) -gt $until) { Stop-Job $job; Remove-Job $job -Force; throw 'Windows Update did not answer within 5 minutes' }
        }
        $wu = Receive-Job $job -ErrorAction Stop; Remove-Job $job -Force
        if (-not $wu) { throw 'Windows Update search returned nothing' }
        $count = [int]$wu.Count; $security = [int]$wu.Security
        if ($count -gt $State.WUPending -and $security -gt 0) {
            Add-Event 'Warn' "$security security update(s) for Windows" 'Open Settings > Windows Update to install them.'
        }
        $State.WUPending = $count
        $State.WUStatus = if ($count -eq 0) { 'Up to date' } else { "$count update(s) waiting ($security security)" }
        $State.LastWUCheck = (Get-Date).ToString('s')
    } catch { Write-Log "Windows Update check failed: $($_.Exception.Message)" }
}
if ($State.WUPending -eq 0) { Add-Check 'Windows Update' 'OK' $State.WUStatus } else { Add-Check 'Windows Update' 'Warn' $State.WUStatus }

# ---------------------------------------------------------------- 6. Dell drivers
Save-Progress 'Dell drivers' $allSteps[5..6]
$dcu = @("$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe") |
       Where-Object { Test-Path $_ } | Select-Object -First 1
$maker = [string](Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).Manufacturer
if ($maker -and $maker -notmatch 'Dell|Alienware') {
    # Dell's tool refuses to run on other makes, so there is nothing to check
    $State.DellStatus = "Not needed: this is not a Dell PC ($maker)"
    $State.DellOk = $true
    $State.DellUpdates = @()
} else
if (-not $dcu) {
    $State.DellStatus = 'Dell Command | Update not installed'
    $State.DellOk = $false
    $State.DellUpdates = @()
} elseif ($Force -or (Hours-Since $State.LastDellCheck) -ge $Config.DellCheckEveryHours) {
    # Dell refuses ProgramData as a report folder ("reserved folder", exit code 107), so use a
    # temporary folder on the system drive that only SYSTEM and admins can open.
    Remove-Item (Join-Path $DataDir 'dell') -Recurse -Force -ErrorAction SilentlyContinue
    $reportDir = Join-Path "$env:SystemDrive\" ('VishwaRekha-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $reportDir | Out-Null
    & icacls.exe $reportDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
    $dcuOut = Join-Path $DataDir 'dell-output.txt'
    $dp = Start-Process -FilePath $dcu -ArgumentList "/scan -silent -report=$reportDir" -WindowStyle Hidden -PassThru -RedirectStandardOutput $dcuOut
    $null = $dp.Handle      # keeps ExitCode readable
    while (-not $dp.WaitForExit(2000)) {
        if (Test-Stop) { try { $dp.Kill() } catch { }; Remove-Item $reportDir -Recurse -Force -ErrorAction SilentlyContinue; Stop-Run }
    }
    $code = $dp.ExitCode
    Write-Log "dcu-cli /scan exit code $code"
    if ($code -notin 0, 500) { Write-Log ("  Dell says: " + ((@(Get-Content $dcuOut -ErrorAction SilentlyContinue) -join ' ') -replace '\s+', ' ')) }
    $updates = @()
    $xml = Get-ChildItem $reportDir -Filter *.xml -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($xml) {
        try {
            [xml]$doc = Get-Content $xml.FullName -Raw
            $updates = @($doc.SelectNodes('//update') | ForEach-Object {
                [pscustomobject]@{ Name = $_.name; Version = $_.version; Urgency = $_.urgency; Category = $_.category }
            })
        } catch { Write-Log "Dell report parse failed: $($_.Exception.Message)" }
    }
    Remove-Item $reportDir -Recurse -Force -ErrorAction SilentlyContinue
    if ($code -eq 0 -or $code -eq 500 -or $updates.Count -gt 0) {
        $State.LastDellCheck = (Get-Date).ToString('s')
        $State.DellUpdates = $updates
        $State.DellOk = ($updates.Count -eq 0)
        if ($updates.Count -eq 0) {
            $State.DellStatus = 'All Dell drivers up to date'
            $State.LastDellSignature = ''
        } else {
            $urgent = @($updates | Where-Object { $_.Urgency -match 'Urgent|Critical' }).Count
            $State.DellStatus = "$($updates.Count) Dell update(s) available" + $(if ($urgent) { " ($urgent urgent)" } else { '' })
            $sig = (($updates | ForEach-Object { "$($_.Name)|$($_.Version)" }) | Sort-Object) -join ';'
            if ($sig -ne $State.LastDellSignature) {
                $list = (($updates | Select-Object -First 5 | ForEach-Object { "- $($_.Name) $($_.Version)" }) -join "`n")
                Add-Event 'Info' $State.DellStatus $list
                $State.LastDellSignature = $sig
            }
            if ($Config.DellAutoInstall) {
                & $dcu /applyUpdates -silent -reboot=disable | Out-Null
                Add-Event 'Info' 'Dell updates installed' 'Restart your PC when convenient to finish.'
                $State.LastDellCheck = '2000-01-01T00:00:00'   # rescan next run
            }
        }
    } else {
        $State.DellStatus = "Dell scan failed (code $code)"
        $State.DellOk = $false
    }
}
$dellResult = if ($State.DellOk) { 'OK' } else { 'Warn' }
Add-Check 'Dell drivers' $dellResult $State.DellStatus

# ---------------------------------------------------------------- 7. App updates
Save-Progress 'updates for Vishwa Rekha' $allSteps[6]
# Checks GitHub for a newer release. By default it only tells the user (tray
# notification + overview row) and installs after they click "Install".
# The tray asks for actions by dropping files in %ProgramData%\VishwaRekha\requests.
$reqInstall = $InstallUpdate -or (Test-Path (Join-Path $ReqDir 'install-update'))
$reqCheck   = Test-Path (Join-Path $ReqDir 'check-update')
Remove-Item (Join-Path $ReqDir 'install-update'), (Join-Path $ReqDir 'check-update') -Force -ErrorAction SilentlyContinue

$versionFile = Join-Path $AppDir 'version.txt'
$CurrentVersion = if (Test-Path $versionFile) { (Get-Content $versionFile -Raw).Trim() } else { '0.0.0' }
$updateMode = [string]$Config.AutoUpdate       # Ask (default) | Auto | Off ; true/false from older configs
if ($updateMode -eq 'True') { $updateMode = 'Ask' } elseif ($updateMode -eq 'False') { $updateMode = 'Off' }

function Get-LatestRelease {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $h = @{ 'User-Agent' = 'VishwaRekha-Updater'; 'Accept' = 'application/vnd.github+json' }
    if ($Config.UpdateToken) { $h.Authorization = "Bearer $($Config.UpdateToken)" }
    $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$($Config.UpdateRepo)/releases/latest" -Headers $h -UseBasicParsing -TimeoutSec 30
    $v = ($rel.tag_name -replace '^v', '').Trim()
    [pscustomobject]@{
        Version = $v; Page = $rel.html_url; Headers = $h
        Zip = $rel.assets | Where-Object { $_.name -eq "VishwaRekha-$v.zip" } | Select-Object -First 1
        Sha = $rel.assets | Where-Object { $_.name -eq "VishwaRekha-$v.zip.sha256" } | Select-Object -First 1
    }
}

function Install-Release($rel) {
    if (-not $rel.Zip -or -not $rel.Sha) { throw "Release $($rel.Version) has no update package" }
    $tmp = Join-Path $env:TEMP "VishwaRekha-update-$($rel.Version)"
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory $tmp -Force | Out-Null
    $dl = $rel.Headers.Clone(); $dl.Accept = 'application/octet-stream'
    $zip = Join-Path $tmp 'package.zip'
    Invoke-WebRequest -Uri $rel.Zip.url -Headers $dl -OutFile $zip -UseBasicParsing -TimeoutSec 300
    $shaFile = Join-Path $tmp 'package.sha256'
    Invoke-WebRequest -Uri $rel.Sha.url -Headers $dl -OutFile $shaFile -UseBasicParsing -TimeoutSec 30
    $expected = (Get-Content $shaFile -Raw).Trim().Split(' ')[0]
    $actual = (Get-FileHash $zip -Algorithm SHA256).Hash
    if ($actual -ne $expected) { throw "Checksum mismatch for $($rel.Version)" }

    $out = Join-Path $tmp 'x'
    Expand-Archive -Path $zip -DestinationPath $out -Force
    $new = Get-ChildItem $out -Recurse -Filter 'Worker.ps1' | Select-Object -First 1
    if (-not $new) { throw "Package $($rel.Version) does not contain Worker.ps1" }
    $pkgDir = $new.DirectoryName
    if ((Get-Content (Join-Path $pkgDir 'version.txt') -Raw).Trim() -ne $rel.Version) { throw 'Package version does not match release' }

    $backup = Join-Path $DataDir 'previous-version'
    Remove-Item $backup -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item $AppDir $backup -Recurse -Force
    Get-ChildItem $pkgDir -File | Where-Object { $_.Name -notin 'config.json', 'Install.cmd', 'Uninstall.cmd' } |
        ForEach-Object { Copy-Item $_.FullName $AppDir -Force }
    Get-ChildItem $AppDir | Unblock-File
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($k in 'VishwaRekha', 'VishwaRekha_is1') {
        Set-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$k" -Name DisplayVersion -Value $rel.Version -ErrorAction SilentlyContinue
    }
    Add-Event 'Info' "Vishwa Rekha updated to $($rel.Version)" "Updated from $CurrentVersion."
    $script:CurrentVersion = $rel.Version
    $State.UpdateAvailable = ''
    $State.UpdateNotified = ''
}

$due = $reqInstall -or $reqCheck -or $Force -or ((Hours-Since $State.LastAppUpdateCheck) -ge $Config.UpdateCheckHours)
if ($updateMode -ne 'Off' -or $reqInstall -or $reqCheck) {
    if ($due) {
        try {
            $rel = Get-LatestRelease
            $State.LastAppUpdateCheck = (Get-Date).ToString('s')
            $State.UpdateError = ''
            if ($rel.Version -and ([version]$rel.Version -gt [version]$CurrentVersion)) {
                $State.UpdateAvailable = $rel.Version
                $State.UpdatePage = $rel.Page
                if ($reqInstall -or $updateMode -eq 'Auto') {
                    Install-Release $rel
                } elseif ($State.UpdateNotified -ne $rel.Version) {
                    Add-Event 'Update' "Vishwa Rekha $($rel.Version) is available" 'Click here to install it.'
                    $State.UpdateNotified = $rel.Version
                }
            } else {
                $State.UpdateAvailable = ''
            }
        } catch {
            $State.UpdateError = $_.Exception.Message
            Write-Log "Update check failed: $($_.Exception.Message)"
        }
    }
}
if ($State.UpdateAvailable -and ([version]$State.UpdateAvailable -gt [version]$CurrentVersion)) {
    Add-Check 'Vishwa Rekha version' 'Warn' "$CurrentVersion, update $($State.UpdateAvailable) available"
} elseif ($State.UpdateError) {
    Add-Check 'Vishwa Rekha version' 'Warn' "$CurrentVersion (could not check for updates)"
} else {
    Add-Check 'Vishwa Rekha version' 'OK' "$CurrentVersion (latest)"
}

# ---------------------------------------------------------------- write status first
function Save-All {
    $overall = 'Protected'
    if ($Checks | Where-Object { $_.Result -eq 'Warn' -and $_.Name -ne 'Vishwa Rekha version' }) { $overall = 'Attention' }
    if ($Checks | Where-Object { $_.Result -eq 'Bad' })  { $overall = 'At risk' }
    Write-Json $StatusFile ([pscustomobject]@{
        Overall      = $overall
        Step         = $null
        StepNo       = 0
        StepCount    = 0
        Version      = $CurrentVersion
        UpdateAvailable = $State.UpdateAvailable
        LastRun      = (Get-Date).ToString('s')
        Checks       = @($Checks)
        DellUpdates  = @($State.DellUpdates)
        LastQuickScan = $State.LastQuickScan
        LastFullScan  = $State.LastFullScan
    })
    $all = @($events) + @($newEvents)
    if ($all.Count -gt 100) { $all = $all[($all.Count - 100)..($all.Count - 1)] }
    Write-Json $EventsFile @($all)
    Write-Json $StateFile ([pscustomobject]$State)
}
Save-All

# ---------------------------------------------------------------- 8. Scans
# Scans run inside Defender's own service. We only start them (low CPU priority
# is set above) and do not wait, so the next check is never blocked by a scan.
# Anything a scan finds is reported by the next run's threat check.
if ($defenderUsable) {
    $mpcmd = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
    $scanType = $null
    if ((Hours-Since $State.LastFullScan) -ge ($Config.FullScanEveryDays * 24)) { $scanType = 2 }
    elseif ((Hours-Since $State.LastQuickScan) -ge $Config.QuickScanEveryHours) { $scanType = 1 }
    if ($scanType -and (Test-Path $mpcmd)) {
        try {
            Start-Process -FilePath $mpcmd -ArgumentList "-Scan -ScanType $scanType" -WindowStyle Hidden -ErrorAction Stop | Out-Null
            $now = (Get-Date).ToString('s')
            if ($scanType -eq 2) { $State.LastFullScan = $now; $State.LastQuickScan = $now; Write-Log 'Full scan started (in Defender)' }
            else { $State.LastQuickScan = $now; Write-Log 'Quick scan started (in Defender)' }
            Save-All
        } catch { Write-Log "Scan start failed: $($_.Exception.Message)" }
    }
}

Write-Log 'Worker finished'
$mutex.ReleaseMutex()
