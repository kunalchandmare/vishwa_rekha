<#
  PC Guardian - tray icon (runs for the signed-in user, no console window).
  Shows a shield in the notification area, pops up notifications for new
  events written by the worker, and opens a small overview on demand.
#>
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$created = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\PCGuardianTray", [ref]$created)
if (-not $created) { exit 0 }

$DataDir    = Join-Path $env:ProgramData 'PCGuardian'
$StatusFile = Join-Path $DataDir 'status.json'
$EventsFile = Join-Path $DataDir 'events.json'
$SeenFile   = Join-Path $env:LOCALAPPDATA 'PCGuardian\seen.txt'
$AppDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
New-Item -ItemType Directory (Split-Path $SeenFile) -Force | Out-Null

function Read-Json([string]$Path) {
    if (Test-Path $Path) { try { return Get-Content $Path -Raw -ErrorAction Stop | ConvertFrom-Json } catch { } }
    return $null
}

$script:LastSeen = 0
if (Test-Path $SeenFile) { [int]::TryParse((Get-Content $SeenFile -Raw).Trim(), [ref]$script:LastSeen) | Out-Null }
$script:FirstRun = -not (Test-Path $SeenFile)

$icons = @{
    'Protected' = [System.Drawing.SystemIcons]::Shield
    'Attention' = [System.Drawing.SystemIcons]::Warning
    'At risk'   = [System.Drawing.SystemIcons]::Error
}

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = [System.Drawing.SystemIcons]::Shield
$tray.Text = 'PC Guardian: starting...'
$tray.Visible = $true

function Start-Check([switch]$Quiet) {
    # The installer lets normal users start the SYSTEM task; fall back to elevation.
    $null = & schtasks.exe /Run /TN '\PCGuardian\Worker' 2>&1
    if ($LASTEXITCODE -ne 0) {
        try {
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Worker.ps1`"", '-Force')
        } catch { return }
    }
    if (-not $Quiet) { $tray.ShowBalloonTip(3000, 'PC Guardian', 'Checking your PC and updating threat definitions...', 'Info') }
}

# ------------------------------------------------------------ overview window
function Show-Overview {
    $status = Read-Json $StatusFile
    $events = @(Read-Json $EventsFile)

    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'PC Guardian'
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
    [void]$lv.Columns.Add('', 20); [void]$lv.Columns.Add('Check', 210); [void]$lv.Columns.Add('Detail', 245)
    if ($status) {
        foreach ($c in $status.Checks) {
            $mark = switch ($c.Result) { 'OK' { [char]0x2714 } 'Warn' { '!' } default { [char]0x2716 } }
            $item = New-Object System.Windows.Forms.ListViewItem([string]$mark)
            [void]$item.SubItems.Add($c.Name); [void]$item.SubItems.Add($c.Detail)
            $item.ForeColor = switch ($c.Result) { 'OK' { 'ForestGreen' } 'Warn' { 'DarkOrange' } default { 'Firebrick' } }
            $item.ToolTipText = $c.Detail
            [void]$lv.Items.Add($item)
        }
    }
    $lv.ShowItemToolTips = $true
    $f.Controls.Add($lv)

    $evLabel = New-Object System.Windows.Forms.Label
    $evLabel.Location = '12,300'; $evLabel.Size = '480,18'; $evLabel.Text = 'Recent activity'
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
    & $mk 'Windows Security' 133 { Start-Process 'windowsdefender:' }
    & $mk 'Dell updates' 254 { Open-Dell }
    & $mk 'Close' 377 { $f.Close() }

    [void]$f.ShowDialog()
    $f.Dispose()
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
[void]$menu.Items.Add('Open log folder', $null, { Start-Process explorer.exe $DataDir })
[void]$menu.Items.Add('-')
[void]$menu.Items.Add('Hide icon until next sign-in', $null, { $tray.Visible = $false; [System.Windows.Forms.Application]::Exit() })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Overview } })
$tray.Add_BalloonTipClicked({ Show-Overview })

# ------------------------------------------------------------ polling
function Update-Tray {
    $status = Read-Json $StatusFile
    if ($status) {
        $tray.Icon = $icons[$status.Overall]
        if (-not $tray.Icon) { $tray.Icon = [System.Drawing.SystemIcons]::Shield }
        $t = "PC Guardian: $($status.Overall)"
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
