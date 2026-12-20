<#
  Vishwa Rekha - Clean up apps.
  Lists installed apps, recommends the ones that are safe to remove (trialware,
  adware, junk "optimisers", promo games), locks anything Windows or your
  hardware needs, and uninstalls a bulk selection with a single admin prompt.
  Runs only while the window is open, so it costs nothing in the background.
#>
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$created = $false
$single = New-Object System.Threading.Mutex($true, 'Local\VishwaRekhaCleanup', [ref]$created)
if (-not $created) { exit 0 }      # already open

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $AppDir 'Common.ps1')

# ------------------------------------------------------------ window
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Vishwa Rekha - Clean up apps'
$form.Size = New-Object System.Drawing.Size(880, 620)
$form.MinimumSize = New-Object System.Drawing.Size(720, 420)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$ico = Join-Path $AppDir 'vishwa-rekha.ico'
if (Test-Path $ico) { $form.Icon = New-Object System.Drawing.Icon($ico) }

$info = New-Object System.Windows.Forms.Label
$info.Dock = 'Top'; $info.Height = 42; $info.Padding = '10,6,10,0'
$info.Text = "Green = safe to remove: no effect on Windows, drivers or speed (usually makes the PC faster). Grey = needed by Windows or your hardware, locked.`nTick the apps to remove, then click Uninstall selected. One admin prompt covers all of them and a restore point is made first."

$lv = New-Object System.Windows.Forms.ListView
$lv.Dock = 'Fill'; $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.ShowGroups = $true; $lv.ShowItemToolTips = $true
[void]$lv.Columns.Add('App', 270); [void]$lv.Columns.Add('Publisher', 150); [void]$lv.Columns.Add('Size', 65, 'Right'); [void]$lv.Columns.Add('Advice', 345)
$gRec  = New-Object System.Windows.Forms.ListViewGroup('Recommended to remove (safe)')
$gYour = New-Object System.Windows.Forms.ListViewGroup('Your apps (remove only if you no longer use them)')
$gKeep = New-Object System.Windows.Forms.ListViewGroup('Keep (needed by Windows or hardware)')
[void]$lv.Groups.AddRange(@($gRec, $gYour, $gKeep))

# Progress area: text + bar, always visible at the bottom
$progPanel = New-Object System.Windows.Forms.Panel
$progPanel.Dock = 'Bottom'; $progPanel.Height = 46; $progPanel.Padding = '10,4,10,4'
$progText = New-Object System.Windows.Forms.Label
$progText.Dock = 'Top'; $progText.Height = 18; $progText.Text = 'Loading installed apps...'
$progBar = New-Object System.Windows.Forms.ProgressBar
$progBar.Dock = 'Bottom'; $progBar.Height = 16; $progBar.Style = 'Marquee'; $progBar.MarqueeAnimationSpeed = 30
$progPanel.Controls.AddRange(@($progText, $progBar))

$bar = New-Object System.Windows.Forms.FlowLayoutPanel
$bar.Dock = 'Bottom'; $bar.Height = 44; $bar.Padding = '8,6,8,6'; $bar.FlowDirection = 'LeftToRight'
function New-Button([string]$Text, [int]$Width, [scriptblock]$Click) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Width = $Width; $b.Height = 30; $b.Add_Click($Click); $bar.Controls.Add($b); return $b
}

$form.Controls.Add($lv)
$form.Controls.Add($info)
$form.Controls.Add($bar)
$form.Controls.Add($progPanel)
$lv.BringToFront()

function Set-Progress([string]$Text, [int]$Value = -1, [int]$Max = 0) {
    $progText.Text = $Text
    if ($Value -lt 0) { $progBar.Style = 'Marquee'; $progBar.Visible = $true }
    elseif ($Max -gt 0) { $progBar.Style = 'Continuous'; $progBar.Maximum = $Max; $progBar.Value = [Math]::Min($Value, $Max); $progBar.Visible = $true }
    else { $progBar.Visible = $false }
}
function Set-Busy([bool]$Busy) {
    $script:Busy = $Busy
    $lv.Enabled = -not $Busy
    foreach ($c in $bar.Controls) { $c.Enabled = -not $Busy }
    $form.UseWaitCursor = $Busy
    if (-not $Busy) { Update-Count }
}

# ------------------------------------------------------------ loading (in the background, window stays responsive)
$script:Busy = $false
$script:Loading = $false
$script:LoadJob = $null
$loadTimer = New-Object System.Windows.Forms.Timer
$loadTimer.Interval = 300
$loadTimer.Add_Tick({
    $j = $script:LoadJob
    if (-not $j -or -not $j.Handle.IsCompleted) { return }
    $loadTimer.Stop()
    $apps = @()
    try { $apps = @($j.PS.EndInvoke($j.Handle)) } catch { }
    $err = if ($j.PS.Streams.Error.Count) { $j.PS.Streams.Error[0].ToString() } else { '' }
    $j.PS.Dispose(); $script:LoadJob = $null
    Fill-List $apps
    Set-Busy $false
    if (-not $apps.Count) { Set-Progress "Could not read installed apps. $err" 0 0 }
})

function Load-List {
    Set-Busy $true
    Set-Progress 'Loading installed apps...'
    $ps = [powershell]::Create()
    [void]$ps.AddScript(". '$((Join-Path $AppDir 'AppInventory.ps1').Replace("'", "''"))'; Get-InstalledApps")
    $script:LoadJob = [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke() }
    $loadTimer.Start()
}

function Fill-List($apps) {
    $script:Loading = $true
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($a in $apps) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$a.Name)
        [void]$it.SubItems.Add([string]$a.Publisher)
        [void]$it.SubItems.Add($(if ($a.SizeMB) { "$($a.SizeMB) MB" } else { '' }))
        [void]$it.SubItems.Add([string]$a.Reason)
        $it.Tag = $a; $it.ToolTipText = [string]$a.Reason
        switch ($a.Kind) {
            'Recommended' { $it.Group = $gRec; $it.ForeColor = 'ForestGreen' }
            'Keep'        { $it.Group = $gKeep; $it.ForeColor = 'Gray' }
            default       { $it.Group = $gYour }
        }
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $script:Loading = $false
    $rec = @($apps | Where-Object { $_.Kind -eq 'Recommended' }).Count
    Set-Progress "$($apps.Count) apps found, $rec recommended to remove." 0 0
}

function Update-Count {
    $n = $lv.CheckedItems.Count
    $btnGo.Text = "Uninstall selected ($n)"; $btnGo.Enabled = ($n -gt 0 -and -not $script:Busy)
}

$lv.Add_ItemCheck({ param($s, $e) $t = $s.Items[$e.Index].Tag; if ($t -and $t.Kind -eq 'Keep') { $e.NewValue = $e.CurrentValue } })
$lv.Add_ItemChecked({ if (-not $script:Loading) { Update-Count } })

[void](New-Button 'Select recommended' 140 {
    $script:Loading = $true
    foreach ($i in $lv.Items) { if ($i.Tag.Kind -eq 'Recommended') { $i.Checked = $true } }
    $script:Loading = $false; Update-Count
})
[void](New-Button 'Clear' 70 { $script:Loading = $true; foreach ($i in @($lv.CheckedItems)) { $i.Checked = $false }; $script:Loading = $false; Update-Count })
$btnGo = New-Button 'Uninstall selected (0)' 170 { Start-Removal }
[void](New-Button 'Refresh' 80 { Load-List })
[void](New-Button 'Open log' 80 { $log = Join-Path $env:ProgramData 'VishwaRekha\cleanup.log'; if (Test-Path $log) { Start-Process notepad.exe $log } })

# ------------------------------------------------------------ removal
$script:Proc = $null
$script:ResultFile = $null
$script:Total = 0
$watch = New-Object System.Windows.Forms.Timer
$watch.Interval = 700
$watch.Add_Tick({
    $lines = @()
    if ($script:ResultFile -and (Test-Path $script:ResultFile)) { $lines = @(Get-Content $script:ResultFile -ErrorAction SilentlyContinue) }
    $done = @($lines | Where-Object { $_ -match '^(OK|FAILED)\t' }).Count
    $cur  = $lines | Where-Object { $_ -match '^(START|STEP)\t' } | Select-Object -Last 1
    if ($cur) {
        $parts = $cur -split "`t"
        $txt = if ($parts[0] -eq 'STEP') { $parts[1] } else { "Removing $([Math]::Min($done + 1, $script:Total)) of $($script:Total): $($parts[1])..." }
        Set-Progress $txt $done $script:Total
    }
    if ($script:Proc -and $script:Proc.HasExited) {
        $watch.Stop(); $script:Proc = $null
        Finish-Removal
    }
})

function Start-Removal {
    $sel = @($lv.CheckedItems | ForEach-Object { $_.Tag } | Where-Object { $_.Kind -ne 'Keep' })
    if (-not $sel.Count) { return }
    $names = ($sel | Select-Object -First 15 | ForEach-Object { " - $($_.Name)" }) -join "`n"
    if ($sel.Count -gt 15) { $names += "`n ... and $($sel.Count - 15) more" }
    $ok = [System.Windows.Forms.MessageBox]::Show("Uninstall these $($sel.Count) app(s)?`n`n$names`n`nA restore point is created first. A few apps may still show their own uninstall window; finish it to continue.",
          'Vishwa Rekha', 'YesNo', 'Question')
    if ($ok -ne 'Yes') { return }

    # A folder both this window and the elevated helper can use
    $base = Join-Path $env:ProgramData 'VishwaRekha\requests'
    if (-not (Test-Path $base)) { $base = $env:TEMP }
    $work = Join-Path $base ("cleanup-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $work -Force | Out-Null
    $script:ResultFile = Join-Path $work 'results.txt'
    New-Item -ItemType File $script:ResultFile -Force | Out-Null
    $queue = Join-Path $work 'queue.json'
    Write-Json $queue @($sel)
    $script:Total = $sel.Count

    Set-Busy $true
    Set-Progress 'Waiting for you to accept the admin prompt...' 0 $script:Total
    try {
        $script:Proc = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Remove-Apps.ps1`"",
            '-Queue', "`"$queue`"", '-Results', "`"$($script:ResultFile)`"")
        $watch.Start()
    } catch {
        Set-Busy $false
        Set-Progress 'Cancelled: the admin prompt was declined.' 0 0
    }
}

function Finish-Removal {
    $lines = @(Get-Content $script:ResultFile -ErrorAction SilentlyContinue)
    $ok = @($lines | Where-Object { $_ -match '^OK\t' }).Count
    $failed = @($lines | Where-Object { $_ -match '^FAILED\t' } | ForEach-Object { $p = $_ -split "`t"; "$($p[1]) ($($p[2]))" })
    if (-not ($lines | Where-Object { $_ -match '^(OK|FAILED)\t' })) {
        $msg = "The uninstall helper stopped before removing anything.`nClick 'Open log' for details."
    } else {
        $msg = "$ok of $($script:Total) app(s) removed."
        if ($failed.Count) { $msg += "`n`nNot removed:`n - " + ($failed -join "`n - ") + "`n`nYou can try these again, or remove them in Settings > Apps." }
        if ($lines -match '^REBOOT') { $msg += "`n`nRestart your PC to finish." }
    }
    Set-Busy $false
    Set-Progress "Done: $ok removed, $($failed.Count) not removed." 0 0
    try { Remove-Item (Split-Path $script:ResultFile) -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Vishwa Rekha', 'OK', 'Information')
    Load-List
}

$form.Add_Shown({ Load-List })
$form.Add_FormClosing({ param($s, $e)
    if ($script:Proc -and -not $script:Proc.HasExited) {
        [void][System.Windows.Forms.MessageBox]::Show('Apps are still being removed. Please wait until it finishes.', 'Vishwa Rekha')
        $e.Cancel = $true
    }
})
[void]$form.ShowDialog()
