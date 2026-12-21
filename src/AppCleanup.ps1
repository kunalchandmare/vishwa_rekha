<#
  Vishwa Rekha - Clean up apps.
  Lists installed apps, recommends the ones that are safe to remove (trialware,
  adware, junk "optimisers", promo games), locks anything Windows or your
  hardware needs, and uninstalls a bulk selection with a single admin prompt.
  Runs only while the window is open, so it costs nothing in the background.
#>
param([string]$SelfTest)      # tests: JSON file { "Select": [names], "Result": path }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $AppDir 'Common.ps1')
Hide-Console
$Title = 'Vishwa Rekha - Clean up apps'

$created = $false
$single = New-Object System.Threading.Mutex($true, 'Local\VishwaRekhaCleanup', [ref]$created)

# Self-test mode answers the dialogs itself (Yes to confirm, No to opening uninstall windows)
$script:Test = if ($SelfTest) { Read-Json $SelfTest } else { $null }
function Ask([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information', [string]$TestAnswer = 'OK') {
    if ($script:Test) { UiLog "SELFTEST dialog -> $TestAnswer : $($Text -replace '\s+', ' ')"; return $TestAnswer }
    return [string][System.Windows.Forms.MessageBox]::Show($form, $Text, 'Vishwa Rekha', $Buttons, $Icon)
}
$UiLog = Join-Path $env:LOCALAPPDATA 'VishwaRekha\cleanup-window.log'
New-Item -ItemType Directory (Split-Path $UiLog) -Force -ErrorAction SilentlyContinue | Out-Null
function UiLog($m) { try { Add-Content $UiLog ("{0}  {1}" -f (Get-Date -Format s), $m) } catch { } }
if (-not $created) {
    # Already open (or just opening): bring that window to the front. If nothing visible
    # turns up, the lock belongs to an invisible leftover, so open a window anyway.
    for ($i = 0; $i -lt 15; $i++) {
        if (Show-ExistingWindow $Title) { UiLog 'Already open: brought to the front'; exit 0 }
        Start-Sleep -Milliseconds 200
    }
    UiLog 'Ignoring an invisible leftover window'
}
UiLog 'Window opened'
[System.Windows.Forms.Application]::SetUnhandledExceptionMode('CatchException')
[System.Windows.Forms.Application]::add_ThreadException({ param($s, $e)
    UiLog "ERROR: $($e.Exception)"
    if (-not $script:Test) { [void][System.Windows.Forms.MessageBox]::Show("Something went wrong:`n$($e.Exception.Message)`n`nDetails: $UiLog", 'Vishwa Rekha') }
})

# ------------------------------------------------------------ window
$form = New-Object System.Windows.Forms.Form
$form.Text = $Title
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
    foreach ($c in $bar.Controls) { if ($c.Text -ne 'Stop') { $c.Enabled = -not $Busy } }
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
    $script:LoadedCount = $apps.Count
    if ($script:Test -and -not $script:TestStarted) {
        $script:TestStarted = $true
        foreach ($i in $lv.Items) { if ($i.Tag.Name -in @($script:Test.Select)) { $i.Checked = $true } }
        UiLog "SELFTEST selected $($lv.CheckedItems.Count)"
        Start-Removal
    }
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
# The apps are removed by Vishwa Rekha's own SYSTEM task (\VishwaRekha\CleanupNow),
# so there is no admin prompt. Progress comes back through results.txt.
$script:Work = $null
$script:ResultFile = $null
$script:Total = 0
$script:Started = $null
$script:Proc = $null          # only used by the elevated fallback
$script:Running = $false
$script:Stopping = $false
$script:Interactive = $false      # an app's own uninstall window is open
$script:StopInteractive = $false
$watch = New-Object System.Windows.Forms.Timer
$watch.Interval = 600
$watch.Add_Tick({
    $lines = @()
    if ($script:ResultFile -and (Test-Path $script:ResultFile)) { $lines = @(Get-Content $script:ResultFile -ErrorAction SilentlyContinue) }
    $done = @($lines | Where-Object { $_ -match '^(OK|FAILED|INTERACTIVE)\t' }).Count
    $cur  = $lines | Where-Object { $_ -match '^(START|STEP)\t' } | Select-Object -Last 1
    if ($cur -and -not $script:Stopping) {
        $parts = $cur -split "`t"
        $txt = if ($parts[0] -eq 'STEP') { $parts[1] } else { "Removing $([Math]::Min($done + 1, $script:Total)) of $($script:Total): $($parts[1])..." }
        Set-Progress $txt $done $script:Total
    } elseif (-not $cur -and ((Get-Date) - $script:Started).TotalSeconds -gt 45) {
        $watch.Stop(); $script:Running = $false
        UiLog 'Helper did not start within 45 s'
        Finish-Removal "The clean-up helper did not start. Reinstall Vishwa Rekha (run the setup again), then try again."
        return
    }
    $ended = ($lines -match '^DONE\t').Count -gt 0
    if ($script:Proc -and $script:Proc.HasExited) { $ended = $true }
    if ($ended) { $watch.Stop(); $script:Running = $false; Finish-Removal }
})

function Start-Removal {
    $sel = @($lv.CheckedItems | ForEach-Object { $_.Tag } | Where-Object { $_.Kind -ne 'Keep' })
    if (-not $sel.Count) { return }
    $names = ($sel | Select-Object -First 15 | ForEach-Object { " - $($_.Name)" }) -join "`n"
    if ($sel.Count -gt 15) { $names += "`n ... and $($sel.Count - 15) more" }
    $ok = Ask "Uninstall these $($sel.Count) app(s)?`n`n$names`n`nA restore point is created first." 'YesNo' 'Question' 'Yes'
    if ($ok -ne 'Yes') { return }

    $base = Join-Path $env:ProgramData 'VishwaRekha\requests'
    $useTask = (Test-Path $base)
    if (-not $useTask) { $base = $env:TEMP }
    $script:Work = Join-Path $base ("cleanup-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $script:Work -Force | Out-Null
    $script:ResultFile = Join-Path $script:Work 'results.txt'
    New-Item -ItemType File $script:ResultFile -Force | Out-Null
    Write-Json (Join-Path $script:Work 'queue.json') @($sel)
    $script:Total = $sel.Count; $script:Stopping = $false
    $script:Started = Get-Date
    UiLog "Queued $($sel.Count) app(s) in $($script:Work)"

    Set-Busy $true
    $btnStop.Enabled = $true
    Set-Progress 'Starting...' 0 $script:Total
    $null = & schtasks.exe /Run /TN '\VishwaRekha\CleanupNow' 2>&1
    if ($useTask -and $LASTEXITCODE -eq 0) { UiLog 'CleanupNow task started' }
    else {
        UiLog "CleanupNow task unavailable (code $LASTEXITCODE), asking for admin rights"
        Set-Progress 'Waiting for you to accept the admin prompt...' 0 $script:Total
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AppDir\Remove-Apps.ps1`" -Queue `"$($script:Work)\queue.json`" -Results `"$($script:ResultFile)`""
            $psi.Verb = 'runas'; $psi.UseShellExecute = $true
            $psi.ErrorDialog = $true; $psi.ErrorDialogParentHandle = $form.Handle    # keeps the prompt in front
            $script:Proc = [System.Diagnostics.Process]::Start($psi)
        } catch {
            UiLog "Admin prompt declined: $($_.Exception.Message)"
            Set-Busy $false; $btnStop.Enabled = $false
            Set-Progress 'Cancelled: the admin prompt was declined.' 0 0
            return
        }
    }
    $script:Running = $true
    $watch.Start()
}

# Apps without a silent uninstaller: run their own uninstaller here, one at a time.
function Invoke-Interactive($items) {
    $i = 0; $okNames = @(); $failNames = @()
    $script:StopInteractive = $false; $script:Interactive = $true; $btnStop.Enabled = $true
    foreach ($it in $items) {
        if ($script:StopInteractive) { $failNames += "$($it.Name) (skipped)"; continue }
        $i++
        Set-Progress "Opening the uninstaller of $($it.Name) ($i of $($items.Count)). Finish it, or click Stop to end the clean-up." ($i - 1) $items.Count
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $p = Get-ItemProperty -LiteralPath $it.RegPath -ErrorAction Stop
            $cmd = [Environment]::ExpandEnvironmentVariables([string]$p.UninstallString).Trim()
            if ($cmd.StartsWith('"')) { $e = $cmd.IndexOf('"', 1); $exe = $cmd.Substring(1, $e - 1); $arg = $cmd.Substring($e + 1).Trim() }
            else { $m = [regex]::Match($cmd, '^(.+?\.exe)(\s+.*)?$', 'IgnoreCase'); $exe = $m.Groups[1].Value; $arg = $m.Groups[2].Value.Trim() }
            UiLog "Interactive uninstall: $cmd"
            $proc = if ($arg) { Start-Process $exe -ArgumentList $arg -PassThru } else { Start-Process $exe -PassThru }
            # Done as soon as the app is gone, even if its uninstaller still shows a last page.
            # After it closes, wait up to 3 minutes: many hand off to a copy of themselves.
            $gone = $false; $closedAt = $null
            while (-not $script:StopInteractive) {
                if (-not (Test-Path -LiteralPath $it.RegPath)) { $gone = $true; break }
                if (-not $closedAt -and $proc.HasExited) { $closedAt = Get-Date }
                if ($closedAt) {
                    $left = 180 - [int]((Get-Date) - $closedAt).TotalSeconds
                    if ($left -le 0) { break }
                    Set-Progress "Checking that $($it.Name) is gone (up to $left s). Finish its window if it is still open, or click Stop." ($i - 1) $items.Count
                }
                Start-Sleep -Milliseconds 200; [System.Windows.Forms.Application]::DoEvents()
            }
            UiLog "Interactive result: gone=$gone closed=$([bool]$closedAt) stopped=$($script:StopInteractive)"
            if ($gone) { $okNames += $it.Name } else { $failNames += "$($it.Name) (still installed: its uninstaller was cancelled, is still open, or needs a restart)" }
        } catch { $failNames += "$($it.Name) ($($_.Exception.Message))"; UiLog "Interactive failed: $($_.Exception.Message)" }
    }
    $script:Interactive = $false; $btnStop.Enabled = $false
    return @{ Ok = $okNames; Failed = $failNames }
}

function Finish-Removal([string]$ErrorText) {
    $lines = @(Get-Content $script:ResultFile -ErrorAction SilentlyContinue)
    UiLog ("Results: " + (($lines | Where-Object { $_ -match '^(OK|FAILED|INTERACTIVE|STOPPED)' }) -join ' | '))
    $okList = @($lines | Where-Object { $_ -match '^OK\t' } | ForEach-Object { ($_ -split "`t")[1] })
    $failed = @($lines | Where-Object { $_ -match '^FAILED\t' } | ForEach-Object { $p = $_ -split "`t"; "$($p[1]) ($($p[2]))" })
    $inter  = @($lines | Where-Object { $_ -match '^INTERACTIVE\t' } | ForEach-Object { $p = $_ -split "`t"; [pscustomobject]@{ Name = $p[1]; RegPath = $p[2] } })
    $stopped = $script:Stopping -or ($lines -match '^STOPPED').Count -gt 0

    if ($inter.Count -and -not $stopped -and -not $ErrorText) {
        $q = Ask ("$($inter.Count) app(s) can only be removed with their own uninstall window:`n - " + (($inter | ForEach-Object { $_.Name }) -join "`n - ") + "`n`nOpen them now, one after another?") 'YesNo' 'Question' 'No'
        if ($q -eq 'Yes') { $r = Invoke-Interactive $inter; $okList += $r.Ok; $failed += $r.Failed }
        else { $failed += @($inter | ForEach-Object { "$($_.Name) (skipped)" }) }
    }
    elseif ($inter.Count) { $failed += @($inter | ForEach-Object { "$($_.Name) (needs its own uninstall window)" }) }

    if ($ErrorText) { $msg = $ErrorText }
    else {
        $msg = "$($okList.Count) of $($script:Total) app(s) removed."
        if ($stopped) { $msg += "`nStopped by you before the rest." }
        if ($failed.Count) { $msg += "`n`nNot removed:`n - " + ($failed -join "`n - ") }
        if ($lines -match '^REBOOT') { $msg += "`n`nRestart your PC to finish." }
    }
    Set-Busy $false; $btnStop.Enabled = $false
    Set-Progress "Done: $($okList.Count) removed, $($failed.Count) not removed." 0 0
    [void](Ask $msg)
    if ($script:Test) { Save-TestResult $lines; $form.Close(); return }
    Load-List
}

$btnStop = New-Button 'Stop' 70 {
    if ($script:Interactive) { $script:StopInteractive = $true; UiLog 'Stop requested (own uninstaller)'; return }
    if ($script:Running -and $script:Work) {
        New-Item -ItemType File (Join-Path $script:Work 'stop') -Force | Out-Null
        Set-Progress 'Stopping...' -1; $script:Stopping = $true; $btnStop.Enabled = $false
        UiLog 'Stop requested'
    }
}
$btnStop.Enabled = $false

function Save-TestResult($lines) {
    Write-Json $script:Test.Result ([pscustomobject]@{
        WindowState = [string]$script:StateAtShow; Visible = $script:VisibleAtShow
        Loaded = $script:LoadedCount; Results = [string[]]@($lines | ForEach-Object { [string]$_ })   # plain strings: 5.1 would serialise Get-Content extras
    })
}
$script:StateAtShow = ''; $script:VisibleAtShow = $false; $script:LoadedCount = 0; $script:TestStarted = $false

$form.Add_Shown({
    Show-Front $form
    $script:StateAtShow = $form.WindowState; $script:VisibleAtShow = $form.Visible
    UiLog "Shown: state=$($form.WindowState) visible=$($form.Visible)"
    Load-List
})
$form.Add_FormClosing({ param($s, $e)
    if ($script:Running -or $script:Interactive) {
        [void](Ask 'Apps are still being removed. Click Stop or wait until it finishes.')
        $e.Cancel = $true
    }
})
[void]$form.ShowDialog()
