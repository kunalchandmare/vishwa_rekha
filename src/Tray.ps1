<#
  Vishwa Rekha - tray icon (runs for the signed-in user, no console window).
  Shows a shield in the notification area, pops up notifications for new
  events written by the worker, and opens a small overview on demand.
#>
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$created = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\VishwaRekhaTray", [ref]$created)
if (-not $created) { exit 0 }

$DataDir    = Join-Path $env:ProgramData 'VishwaRekha'
$StatusFile = Join-Path $DataDir 'status.json'
$EventsFile = Join-Path $DataDir 'events.json'
$SeenFile   = Join-Path $env:LOCALAPPDATA 'VishwaRekha\seen.txt'
$AppDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$ReqDir     = Join-Path $DataDir 'requests'
New-Item -ItemType Directory (Split-Path $SeenFile) -Force | Out-Null

. (Join-Path $AppDir 'Common.ps1')
Hide-Console

$script:LastSeen = 0
if (Test-Path $SeenFile) { [int]::TryParse((Get-Content $SeenFile -Raw).Trim(), [ref]$script:LastSeen) | Out-Null }
$script:FirstRun = -not (Test-Path $SeenFile)

function Load-Icon([string]$File, $Fallback) {
    $path = Join-Path $AppDir $File
    if (Test-Path $path) { try { return New-Object System.Drawing.Icon($path, 32, 32) } catch { } }
    return $Fallback
}
$icons = @{
    'Protected' = Load-Icon 'vishwa-rekha.ico'      ([System.Drawing.SystemIcons]::Shield)
    'Attention' = Load-Icon 'vishwa-rekha-warn.ico' ([System.Drawing.SystemIcons]::Warning)
    'At risk'   = Load-Icon 'vishwa-rekha-risk.ico' ([System.Drawing.SystemIcons]::Error)
}
$icons['Checking'] = $icons['Protected']
$VersionFile = Join-Path $AppDir 'version.txt'
function Get-AppVersion { if (Test-Path $VersionFile) { (Get-Content $VersionFile -Raw).Trim() } else { '0.0.0' } }
$script:Version = Get-AppVersion

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $icons['Protected']
$tray.Text = 'Vishwa Rekha: starting...'
$tray.Visible = $true

$script:PendingSince = $null     # when the user asked for a check (for progress display)
$script:PendingRun = ''
function Start-Check([switch]$Quiet) {
    $st = Read-Json $StatusFile
    $script:PendingRun = if ($st) { [string]$st.LastRun } else { '' }
    $script:PendingSince = Get-Date
    if ($timer) { $timer.Interval = 5000 }
    # The installer lets normal users start the SYSTEM task; fall back to elevation.
    $null = & schtasks.exe /Run /TN '\VishwaRekha\WorkerNow' 2>&1
    if ($LASTEXITCODE -ne 0) {
        try {
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Worker.ps1`"", '-Force')
        } catch { return }
    }
    if (-not $Quiet) { $tray.ShowBalloonTip(3000, 'Vishwa Rekha', 'Checking your PC and updating threat definitions...', 'Info') }
}

function Stop-Check {
    # Cancels the running check at once (ends the worker and its Windows Update/Dell/Defender scans).
    try { New-Item -ItemType File -Path (Join-Path $ReqDir 'stop') -Force -ErrorAction Stop | Out-Null } catch { }
    $null = & schtasks.exe /Run /TN '\VishwaRekha\StopNow' 2>&1
    if ($LASTEXITCODE -ne 0) {
        try {
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Stop-Check.ps1`"")
        } catch { return }
    }
    $script:PendingSince = $null
    $script:Stopping = Get-Date
    $tray.ShowBalloonTip(3000, 'Vishwa Rekha', 'Check stopped.', 'Info')
    if ($script:Ov) { $script:Ov.Stamp = ''; $script:Ov.Sub.Text = 'Stopping...' }
}
$script:Stopping = $null

# ------------------------------------------------------------ fix actions
function Find-Dcu([string]$Exe) {
    @("$env:ProgramFiles\Dell\CommandUpdate\$Exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\$Exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
}

function Invoke-Fix($Check) {
    switch -Wildcard ($Check.Name) {
        'Tamper protection'      { Start-Process 'windowsdefender://threatsettings'; Show-Tip 'Turn on Tamper Protection' 'Switch "Tamper Protection" to On in the window that opened.' }
        'Threats*'               { Start-Process 'windowsdefender://history' }
        'User Account Control'   { Start-Process "$env:SystemRoot\System32\UserAccountControlSettings.exe" }
        'Windows Update'         { Start-Process 'ms-settings:windowsupdate-action' }
        'Antivirus engine'       { Start-Process 'windowsdefender:' }
        'Dell drivers'           { Invoke-DellFix $Check }
        'Vishwa Rekha version'   { if ($Check.Result -eq 'OK') { Check-Updates } else { Prompt-Update } }
        default                  { Start-Check }   # protection settings, definitions, firewall, SmartScreen: repair + update now
    }
}

function Show-Tip([string]$Title, [string]$Text) { $tray.ShowBalloonTip(6000, $Title, $Text, 'Info') }

# Wait for a process without freezing the tray, then run $OnExit (gets the exit code).
$script:Watches = New-Object System.Collections.ArrayList
function Watch-Process($Process, [scriptblock]$OnExit) {
    [void]$script:Watches.Add([pscustomobject]@{ Process = $Process; OnExit = $OnExit })
}
$watchTimer = New-Object System.Windows.Forms.Timer
$watchTimer.Interval = 2000
$watchTimer.Add_Tick({
    foreach ($w in @($script:Watches)) {
        if ($w.Process.HasExited) {
            [void]$script:Watches.Remove($w)
            try { & $w.OnExit $w.Process.ExitCode } catch { }
        }
    }
})
$watchTimer.Start()

function Invoke-DellFix($Check) {
    $cli = Find-Dcu 'dcu-cli.exe'
    if (-not $cli) {
        if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
            Show-Tip 'Installing Dell Command | Update' 'Accept the admin prompt. Driver checks start automatically afterwards.'
            $p = Start-Process winget.exe -PassThru -WindowStyle Hidden -ArgumentList 'install --id Dell.CommandUpdate -e --silent --accept-package-agreements --accept-source-agreements'
            Watch-Process $p { param($code) Show-Tip 'Dell Command | Update' $(if ($code -eq 0) { 'Installed. Checking for Dell updates now.' } else { "Install finished with code $code." }); Start-Check -Quiet }
        } else { Start-Process 'https://www.dell.com/support/home' }
        return
    }
    if ($Check.Result -eq 'OK') { $gui = Find-Dcu 'DellCommandUpdate.exe'; if ($gui) { Start-Process $gui }; return }
    $r = [System.Windows.Forms.MessageBox]::Show("Install the available Dell updates now?`n`nYour PC will NOT restart by itself; restart later to finish.",
        'Vishwa Rekha', 'YesNo', 'Question')
    if ($r -ne 'Yes') { return }
    Show-Tip 'Installing Dell updates' 'This runs in the background and can take several minutes.'
    try {
        $p = Start-Process $cli -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList '/applyUpdates', '-silent', '-reboot=disable'
        Watch-Process $p {
            param($code)
            $msg = switch ($code) { 0 { 'Dell updates installed.' } 1 { 'Dell updates installed. Restart your PC to finish.' } 5 { 'Restart your PC to finish the Dell updates.' } 500 { 'No Dell updates were needed.' } default { "Dell Command | Update finished with code $code." } }
            Show-Tip 'Dell updates' $msg
            Start-Check -Quiet
        }
    } catch { return }   # admin prompt declined
}

function Get-FixLabel($Check) {
    switch -Wildcard ($Check.Name) {
        'Dell drivers' { if ($Check.Result -eq 'OK') { 'Open' } elseif ($Check.Detail -match 'not installed') { 'Install' } else { 'Install updates' } }
        'Threats*'     { 'History' }
        'Vishwa Rekha version' { if ($Check.Detail -match 'available') { 'Install update' } else { 'Check' } }
        default        { if ($Check.Result -eq 'OK') { 'Open' } else { 'Fix now' } }
    }
}

# ------------------------------------------------------------ app updates
$script:AwaitUpdate = $null      # LastRun value we are waiting to change after "Check for updates"
$script:BalloonKind = ''

function Request-Worker([string]$What) {
    # Ask the SYSTEM worker to do something that needs admin rights.
    try {
        New-Item -ItemType File -Path (Join-Path $ReqDir $What) -Force -ErrorAction Stop | Out-Null
        Start-Check -Quiet
    } catch {
        $extra = if ($What -eq 'install-update') { '-InstallUpdate' } else { '' }
        try {
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Worker.ps1`"", '-Force', $extra)
        } catch { }
    }
}

function Check-Updates {
    $st = Read-Json $StatusFile
    $script:AwaitUpdate = if ($st) { [string]$st.LastRun } else { '' }
    $tray.ShowBalloonTip(3000, 'Vishwa Rekha', 'Checking for updates...', 'Info')
    $timer.Interval = 5000
    Request-Worker 'check-update'
}

function Prompt-Update {
    $st = Read-Json $StatusFile
    if (-not $st -or -not $st.UpdateAvailable) { Check-Updates; return }
    $r = [System.Windows.Forms.MessageBox]::Show(
        "Vishwa Rekha $($st.UpdateAvailable) is available.`nYou have $script:Version.`n`nInstall it now? It takes a few seconds and needs no restart.",
        'Vishwa Rekha update', 'YesNo', 'Question')
    if ($r -ne 'Yes') { return }
    $tray.ShowBalloonTip(4000, 'Vishwa Rekha', "Installing $($st.UpdateAvailable)...", 'Info')
    Request-Worker 'install-update'
}

function Test-UpdateCheckDone($status) {
    if ($null -eq $script:AwaitUpdate -or -not $status -or $status.Step) { return }
    if ([string]$status.LastRun -eq $script:AwaitUpdate) { return }
    $script:AwaitUpdate = $null
    if (-not $script:Ov) { $timer.Interval = 30000 }
    if ($status.UpdateAvailable) { Prompt-Update; return }
    $row = $status.Checks | Where-Object { $_.Name -eq 'Vishwa Rekha version' } | Select-Object -First 1
    $msg = if ($row -and $row.Detail -match 'could not') { 'Could not reach GitHub to check for updates. Try again later.' } else { "You have the latest version ($script:Version)." }
    $tray.ShowBalloonTip(5000, 'Vishwa Rekha', $msg, 'Info')
}

# ------------------------------------------------------------ overview window
# One window only. It is built when first opened, refreshed while open, and
# disposed when closed, so it costs nothing while hidden.
$script:Ov = $null

function Show-Overview {
    if ($script:Ov -and -not $script:Ov.Form.IsDisposed) {
        Show-Front $script:Ov.Form; Update-Overview; return
    }
    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Vishwa Rekha $script:Version"
    $f.Size = New-Object System.Drawing.Size(520, 520)
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false
    $f.Icon = $icons['Protected']; $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $head = New-Object System.Windows.Forms.Label
    $head.Location = '12,10'; $head.Size = '480,30'
    $head.Font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    $sub = New-Object System.Windows.Forms.Label
    $sub.Location = '14,42'; $sub.Size = '480,18'; $sub.ForeColor = 'DimGray'

    $pb = New-Object System.Windows.Forms.ProgressBar
    $pb.Location = '14,60'; $pb.Size = '476,6'; $pb.Style = 'Marquee'; $pb.MarqueeAnimationSpeed = 25; $pb.Visible = $false

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location = '12,70'; $lv.Size = '480,224'; $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HeaderStyle = 'None'
    [void]$lv.Columns.Add('', 20); [void]$lv.Columns.Add('Check', 185); [void]$lv.Columns.Add('Detail', 185); [void]$lv.Columns.Add('Action', 85)
    $lv.ShowItemToolTips = $true; $lv.Activation = 'OneClick'; $lv.Cursor = [System.Windows.Forms.Cursors]::Hand
    $lv.Add_ItemActivate({ $sel = $this.SelectedItems; if ($sel.Count -and $sel[0].Tag) { Invoke-Fix $sel[0].Tag; Update-Overview } })

    $evLabel = New-Object System.Windows.Forms.Label
    $evLabel.Location = '12,300'; $evLabel.Size = '480,18'; $evLabel.Text = 'Click any check to fix or open it.   Recent activity:'
    $box = New-Object System.Windows.Forms.TextBox
    $box.Location = '12,320'; $box.Size = '480,110'; $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Vertical'

    $f.Controls.AddRange(@($head, $sub, $pb, $lv, $evLabel, $box))
    $buttons = @(
        @('Check now',     { if ($script:Ov.Busy) { Stop-Check } else { Start-Check }; Update-Overview }),
        @('Clean up apps', { Open-Cleanup }),
        @('Dell updates',  { Open-Dell }),
        @('Close',         { $script:Ov.Form.Close() })
    )
    $x = 12
    foreach ($bd in $buttons) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $bd[0]; $b.Location = "$x,442"; $b.Size = '115,28'; $b.Add_Click($bd[1])
        $f.Controls.Add($b); $x += 121
        if ($bd[0] -eq 'Check now') { $checkBtn = $b }
    }
    $f.Add_FormClosed({
        $script:Ov.Form.Dispose(); $script:Ov = $null
        if (-not $script:PendingSince -and $null -eq $script:AwaitUpdate) { $timer.Interval = 30000 }
        Reduce-Memory
    })
    $script:Ov = [pscustomobject]@{ Form = $f; Head = $head; Sub = $sub; Bar = $pb; Check = $checkBtn; List = $lv; Box = $box; Stamp = ''; Busy = $false }
    Update-Overview
    $timer.Interval = 2000          # refresh quickly only while the window is open
    Show-Front $f
}

function Test-Busy($status) {
    if ($script:Stopping) {
        if (((Get-Date) - $script:Stopping).TotalSeconds -lt 20 -and -not ($status -and $status.Stopped)) { return $false }
        $script:Stopping = $null
    }
    if ($status -and $status.Step) { return $true }
    if ($script:Ov -and $timer.Interval -gt 2000) { $timer.Interval = 2000 }
    if ($script:PendingSince) {
        $changed = $status -and ([string]$status.LastRun -ne $script:PendingRun)
        if ($changed -or ((Get-Date) - $script:PendingSince).TotalMinutes -gt 3) {
            $script:PendingSince = $null
            if (-not $script:Ov -and $null -eq $script:AwaitUpdate) { $timer.Interval = 30000 }
            return $false
        }
        return $true
    }
    return $false
}

function Update-Overview {
    $o = $script:Ov
    if (-not $o -or $o.Form.IsDisposed) { return }
    $status = Read-Json $StatusFile
    $busy = Test-Busy $status
    $o.Busy = [bool]$busy
    $o.Bar.Visible = [bool]$busy
    $o.Check.Text = if ($busy) { 'Stop check' } else { 'Check now' }
    if ($busy -and $status -and $status.StepNo -and $status.StepCount) {
        $o.Bar.Style = 'Continuous'; $o.Bar.Maximum = [int]$status.StepCount; $o.Bar.Value = [Math]::Min([int]$status.StepNo - 1, [int]$status.StepCount)
    } else { $o.Bar.Style = 'Marquee' }
    $stamp = if ($status) { "$($status.LastRun)|$($status.Step)|$(@($status.Checks).Count)|$busy" } else { "none|$busy" }
    $evStamp = if (Test-Path $EventsFile) { (Get-Item $EventsFile).LastWriteTimeUtc.Ticks } else { 0 }
    if ("$stamp|$evStamp" -eq $o.Stamp) { return }      # nothing changed: do no work
    $o.Stamp = "$stamp|$evStamp"

    if ($status) {
        $o.Head.Text = "Status: $($status.Overall)"
        $o.Head.ForeColor = switch ($status.Overall) { 'Protected' { 'ForestGreen' } 'Attention' { 'DarkOrange' } 'Checking' { 'RoyalBlue' } default { 'Firebrick' } }
        $o.Sub.Text = if ($status.Step) { "Step $($status.StepNo) of $($status.StepCount): checking $($status.Step)..." }
                      elseif ($status.Stopped -and -not $busy) { "Stopped by you at $($status.LastRun.Replace('T',' ')). Click Check now to run it again." } elseif ($busy) { 'Starting the check...' } else { "Last check $($status.LastRun.Replace('T',' '))   |   Last scan $([string]$status.LastQuickScan -replace 'T',' ' -replace '^2000.*','not yet')" }
    } else {
        $o.Head.Text = 'Status: starting first check...'; $o.Head.ForeColor = 'RoyalBlue'
        $o.Sub.Text = 'Results appear here within a minute.'
    }
    $o.List.BeginUpdate(); $o.List.Items.Clear()
    if ($status) {
        foreach ($c in $status.Checks) {
            $mark = switch ($c.Result) { 'OK' { [char]0x2714 } 'Warn' { '!' } 'Pending' { [char]0x2026 } 'Skipped' { '-' } default { [char]0x2716 } }
            $item = New-Object System.Windows.Forms.ListViewItem([string]$mark)
            $item.UseItemStyleForSubItems = $false
            $item.ForeColor = switch ($c.Result) { 'OK' { 'ForestGreen' } 'Warn' { 'DarkOrange' } 'Pending' { 'Gray' } 'Skipped' { 'Gray' } default { 'Firebrick' } }
            $n = $item.SubItems.Add($c.Name); $n.ForeColor = $item.ForeColor
            [void]$item.SubItems.Add($c.Detail)
            if ($c.Result -eq 'Skipped') { $c = [pscustomobject]@{ Name = 'Run check'; Result = 'Warn'; Detail = $c.Detail } }
            if ($c.Result -ne 'Pending') {
                $act = $item.SubItems.Add((Get-FixLabel $c)); $act.ForeColor = 'RoyalBlue'
                $item.Tag = $c
                $item.ToolTipText = "$($c.Detail)`nClick to $((Get-FixLabel $c).ToLower())"
            }
            [void]$o.List.Items.Add($item)
        }
    }
    $o.List.EndUpdate()
    $events = Read-JsonList $EventsFile
    $lines = @($events | Where-Object { $_ } | Sort-Object { [int]$_.Id } -Descending | Select-Object -First 15 | ForEach-Object { "$($_.Time.Replace('T',' '))  $($_.Title)" })
    $o.Box.Text = if ($lines.Count) { $lines -join "`r`n" } else { 'Nothing yet. All quiet.' }
}

# Give memory back to Windows after the window closes (keeps the tray at a few MB of working set)
Add-Type -Namespace VR -Name Mem -MemberDefinition '[DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h);'
function Reduce-Memory {
    [System.GC]::Collect(); [System.GC]::WaitForPendingFinalizers()
    try { [void][VR.Mem]::EmptyWorkingSet([System.Diagnostics.Process]::GetCurrentProcess().Handle) } catch { }
}

function Open-Cleanup {
    if (Show-ExistingWindow 'Vishwa Rekha - Clean up apps') { return }
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\AppCleanup.ps1`"")
}

function Open-Dell {
    $exe = @("$env:ProgramFiles\Dell\CommandUpdate\DellCommandUpdate.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\DellCommandUpdate.exe") |
           Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($exe) { Start-Process $exe }
    else { Start-Process 'https://www.dell.com/support/home' }
}

# ------------------------------------------------------------ menu
$menu = New-Object System.Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Overview', $null, { Show-Overview })
[void]$menu.Items.Add('Check && update now', $null, { Start-Check })
[void]$menu.Items.Add('Stop check', $null, { Stop-Check })
[void]$menu.Items.Add('Open Windows Security', $null, { Start-Process 'windowsdefender:' })
[void]$menu.Items.Add('Open Dell updates', $null, { Open-Dell })
[void]$menu.Items.Add('Clean up apps...', $null, { Open-Cleanup })
[void]$menu.Items.Add('Check for updates', $null, { Check-Updates })
[void]$menu.Items.Add('Open log folder', $null, { Start-Process explorer.exe $DataDir })
[void]$menu.Items.Add('-')
[void]$menu.Items.Add("Version $script:Version", $null, { Start-Process 'https://github.com/kunalchandmare/vishwa_rekha/releases' })
[void]$menu.Items.Add('Hide icon until next sign-in', $null, { $tray.Visible = $false; [System.Windows.Forms.Application]::Exit() })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Overview } })
$tray.Add_BalloonTipClicked({ if ($script:BalloonKind -eq 'Update') { $script:BalloonKind = ''; Prompt-Update } else { Show-Overview } })

# ------------------------------------------------------------ polling
function Update-Tray {
    if ((Get-AppVersion) -ne $script:Version) {
        # The worker installed a new version: restart the tray with the new code.
        $timer.Stop(); $tray.Visible = $false; $tray.Dispose()
        $mutex.ReleaseMutex(); $mutex.Dispose()
        # Through the task, so a tray that was running as admin comes back as a normal user.
        $null = & schtasks.exe /Run /TN '\VishwaRekha\Tray' 2>&1
        if ($LASTEXITCODE -ne 0) { Start-Process "$env:SystemRoot\System32\wscript.exe" -ArgumentList "`"$AppDir\Launch-Tray.vbs`"" }
        [System.Windows.Forms.Application]::Exit()
        return
    }
    $status = Read-Json $StatusFile
    if ($status) {
        $tray.Icon = $icons[$status.Overall]
        if (-not $tray.Icon) { $tray.Icon = $icons['Protected'] }
        $t = if ($status.Step) { "Vishwa Rekha: checking $($status.Step)" } else { "Vishwa Rekha: $($status.Overall)" }
        $tray.Text = $t.Substring(0, [Math]::Min(63, $t.Length))
    }
    Test-UpdateCheckDone $status
    $events = @(Read-JsonList $EventsFile | Where-Object { $_ -and [int]$_.Id -gt $script:LastSeen } | Sort-Object { [int]$_.Id })
    if ($events.Count -gt 0) {
        $script:LastSeen = [int]($events | Select-Object -Last 1).Id
        Set-Content -Path $SeenFile -Value $script:LastSeen
        if ($script:FirstRun) { $script:FirstRun = $false; return }   # don't replay history on first launch
        $important = @($events | Where-Object { $_.Level -eq 'Bad' })
        $show = if ($important.Count) { $important[-1] } else { $events[-1] }
        $title = $show.Title
        $text  = $show.Text
        if ($events.Count -gt 1) { $text = "$text`n(+$($events.Count - 1) more in Overview)" }
        $level = switch ($show.Level) { 'Bad' { 'Error' } 'Warn' { 'Warning' } default { 'Info' } }
        $script:BalloonKind = [string]$show.Level
        if (-not $text) { $text = ' ' }
        $tray.ShowBalloonTip(10000, $title, $text, $level)
    }
    $script:FirstRun = $false
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 30000
$timer.Add_Tick({ Update-Tray; Update-Overview })
$timer.Start()
Update-Tray
if (-not (Test-Path $StatusFile)) { Start-Check -Quiet }
Reduce-Memory

$ctx = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($ctx)
$tray.Visible = $false
$tray.Dispose()
