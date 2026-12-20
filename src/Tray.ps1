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
New-Item -ItemType Directory (Split-Path $SeenFile) -Force | Out-Null

function Read-Json([string]$Path) {
    if (Test-Path $Path) { try { return Get-Content $Path -Raw -ErrorAction Stop | ConvertFrom-Json } catch { } }
    return $null
}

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
$VersionFile = Join-Path $AppDir 'version.txt'
function Get-AppVersion { if (Test-Path $VersionFile) { (Get-Content $VersionFile -Raw).Trim() } else { '0.0.0' } }
$script:Version = Get-AppVersion

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $icons['Protected']
$tray.Text = 'Vishwa Rekha: starting...'
$tray.Visible = $true

function Start-Check([switch]$Quiet) {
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
        default        { if ($Check.Result -eq 'OK') { 'Open' } else { 'Fix now' } }
    }
}

# ------------------------------------------------------------ overview window
function Show-Overview {
    $status = Read-Json $StatusFile
    $events = @(Read-Json $EventsFile)

    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Vishwa Rekha $script:Version"
    $f.Size = New-Object System.Drawing.Size(520, 520)
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.Icon = $tray.Icon
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $head = New-Object System.Windows.Forms.Label
    $head.Location = '12,10'; $head.Size = '480,30'
    $head.Font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    if ($status) {
        $head.Text = "Status: $($status.Overall)"
        $head.ForeColor = switch ($status.Overall) { 'Protected' { 'ForestGreen' } 'Attention' { 'DarkOrange' } default { 'Firebrick' } }
    } else { $head.Text = 'Status: first check running...' }
    $f.Controls.Add($head)

    $sub = New-Object System.Windows.Forms.Label
    $sub.Location = '14,42'; $sub.Size = '480,18'; $sub.ForeColor = 'DimGray'
    if ($status) { $sub.Text = "Last check $($status.LastRun.Replace('T',' '))   |   Last scan $($status.LastQuickScan.Replace('T',' '))" }
    $f.Controls.Add($sub)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location = '12,64'; $lv.Size = '480,230'; $lv.View = 'Details'; $lv.FullRowSelect = $true
    $lv.HeaderStyle = 'None'
    [void]$lv.Columns.Add('', 20); [void]$lv.Columns.Add('Check', 185); [void]$lv.Columns.Add('Detail', 185); [void]$lv.Columns.Add('Action', 85)
    if ($status) {
        foreach ($c in $status.Checks) {
            $mark = switch ($c.Result) { 'OK' { [char]0x2714 } 'Warn' { '!' } default { [char]0x2716 } }
            $item = New-Object System.Windows.Forms.ListViewItem([string]$mark)
            [void]$item.SubItems.Add($c.Name); [void]$item.SubItems.Add($c.Detail)
            $act = $item.SubItems.Add((Get-FixLabel $c)); $act.ForeColor = 'RoyalBlue'
            $item.UseItemStyleForSubItems = $false
            $item.SubItems[1].ForeColor = $item.ForeColor; $item.SubItems[2].ForeColor = 'Black'
            $item.Tag = $c
            $item.ForeColor = switch ($c.Result) { 'OK' { 'ForestGreen' } 'Warn' { 'DarkOrange' } default { 'Firebrick' } }
            $item.ToolTipText = "$($c.Detail)`nClick to $((Get-FixLabel $c).ToLower())"
            [void]$lv.Items.Add($item)
        }
    }
    $lv.ShowItemToolTips = $true
    $lv.Activation = 'OneClick'
    $lv.HotTracking = $false
    $lv.Cursor = [System.Windows.Forms.Cursors]::Hand
    $lv.Add_ItemActivate({ $sel = $this.SelectedItems; if ($sel.Count) { $c = $sel[0].Tag; $f.Close(); Invoke-Fix $c } })
    $f.Controls.Add($lv)

    $evLabel = New-Object System.Windows.Forms.Label
    $evLabel.Location = '12,300'; $evLabel.Size = '480,18'; $evLabel.Text = 'Click any check to fix or open it.   Recent activity:'
    $f.Controls.Add($evLabel)

    $box = New-Object System.Windows.Forms.TextBox
    $box.Location = '12,320'; $box.Size = '480,110'; $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Vertical'
    $lines = @($events | Sort-Object Id -Descending | Select-Object -First 15 | ForEach-Object { "$($_.Time.Replace('T',' '))  $($_.Title)" })
    $box.Text = if ($lines.Count) { $lines -join "`r`n" } else { 'Nothing yet. All quiet.' }
    $f.Controls.Add($box)

    $mk = {
        param($text, $x, $action)
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $text; $b.Location = "$x,442"; $b.Size = '115,28'
        $b.Add_Click($action)
        $f.Controls.Add($b)
    }
    & $mk 'Check now' 12 { Start-Check; $f.Close() }
    & $mk 'Clean up apps' 133 { Open-Cleanup; $f.Close() }
    & $mk 'Dell updates' 254 { Open-Dell }
    & $mk 'Close' 377 { $f.Close() }

    [void]$f.ShowDialog()
    $f.Dispose()
}

function Open-Cleanup {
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
[void]$menu.Items.Add('Open Windows Security', $null, { Start-Process 'windowsdefender:' })
[void]$menu.Items.Add('Open Dell updates', $null, { Open-Dell })
[void]$menu.Items.Add('Clean up apps...', $null, { Open-Cleanup })
[void]$menu.Items.Add('Open log folder', $null, { Start-Process explorer.exe $DataDir })
[void]$menu.Items.Add('-')
[void]$menu.Items.Add("Version $script:Version", $null, { Start-Process 'https://github.com/kunalchandmare/vishwa_rekha/releases' })
[void]$menu.Items.Add('Hide icon until next sign-in', $null, { $tray.Visible = $false; [System.Windows.Forms.Application]::Exit() })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Overview } })
$tray.Add_BalloonTipClicked({ Show-Overview })

# ------------------------------------------------------------ polling
function Update-Tray {
    if ((Get-AppVersion) -ne $script:Version) {
        # The worker installed a new version: restart the tray with the new code.
        $timer.Stop(); $tray.Visible = $false; $tray.Dispose()
        $mutex.ReleaseMutex(); $mutex.Dispose()
        Start-Process "$env:SystemRoot\System32\wscript.exe" -ArgumentList "`"$AppDir\Launch-Tray.vbs`""
        [System.Windows.Forms.Application]::Exit()
        return
    }
    $status = Read-Json $StatusFile
    if ($status) {
        $tray.Icon = $icons[$status.Overall]
        if (-not $tray.Icon) { $tray.Icon = $icons['Protected'] }
        $t = "Vishwa Rekha: $($status.Overall)"
        $tray.Text = $t.Substring(0, [Math]::Min(63, $t.Length))
    }
    $events = @(Read-Json $EventsFile | Where-Object { $_ -and $_.Id -gt $script:LastSeen } | Sort-Object Id)
    if ($events.Count -gt 0) {
        $script:LastSeen = ($events | Select-Object -Last 1).Id
        Set-Content -Path $SeenFile -Value $script:LastSeen
        if ($script:FirstRun) { $script:FirstRun = $false; return }   # don't replay history on first launch
        $important = @($events | Where-Object { $_.Level -eq 'Bad' })
        $show = if ($important.Count) { $important[-1] } else { $events[-1] }
        $title = $show.Title
        $text  = $show.Text
        if ($events.Count -gt 1) { $text = "$text`n(+$($events.Count - 1) more in Overview)" }
        $level = switch ($show.Level) { 'Bad' { 'Error' } 'Warn' { 'Warning' } default { 'Info' } }
        if (-not $text) { $text = ' ' }
        $tray.ShowBalloonTip(10000, $title, $text, $level)
    }
    $script:FirstRun = $false
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 30000
$timer.Add_Tick({ Update-Tray })
$timer.Start()
Update-Tray
if (-not (Test-Path $StatusFile)) { Start-Check -Quiet }

$ctx = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($ctx)
$tray.Visible = $false
$tray.Dispose()
