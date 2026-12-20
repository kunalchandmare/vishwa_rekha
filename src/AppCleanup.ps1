<#
  Vishwa Rekha - Clean up apps.
  Lists installed apps, recommends the ones that are safe to remove (trialware,
  adware, junk "optimisers", promo games), protects anything Windows or your
  hardware needs, and uninstalls a bulk selection with a single admin prompt.
  Runs only when opened from the tray, so it costs nothing in the background.
#>
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# ------------------------------------------------------------ rules
# Safe to remove: removing these never affects Windows, drivers or performance
# (most of them improve it). Each entry: name pattern => reason.
$Recommend = [ordered]@{
    'McAfee|Norton|Avast|AVG |AVG$|Avira|Kaspersky|Bitdefender|Total ?AV|TotalAV|Segurazo|ByteFence|Shield Antivirus' = 'Extra antivirus/trial. Slows the PC and clashes with Defender, which already protects you'
    'Driver ?Booster|Driver ?Easy|DriverPack|Driver Support|Driver Updater|DriverFix|Driver Genius'                     = 'Driver "updater" junk. Dell Command | Update does this safely'
    'Advanced ?SystemCare|PC Cleaner|PC Optimizer|Reimage|Restoro|Fortect|Outbyte|PC Accelerate|SlimCleaner|WinZip System Utilities|Glary Utilities|Wise Care|CCleaner|Iolo|System Mechanic|OneSafe|Reg ?Clean|RegCure' = '"PC cleaner/optimiser". Not needed on Windows 10/11, often nags or bundles adware'
    'WildTangent|Candy ?Crush|Bubble Witch|Farm Heroes|March of Empires|Hidden City|Royal Revolt|Asphalt|Legend of Solgard|Disney Magic Kingdoms|Township|Gardenscapes|Homescapes|Fishdom|June''s Journey|Spades|Hearts Deluxe' = 'Pre-installed promotional game'
    'Booking\.com|Amazon(?! Web)|TikTok|Disney\+|Netflix Trial|ExpressVPN|Dropbox (Promotion|Offer)|Adobe Offers|Evernote Trial|Hulu|Picsart|Clipchamp Trial' = 'Pre-installed promotional app'
    'OneLaunch|Wave Browser|Shift Browser|WebNavigator|Web Companion|Ask Toolbar|Babylon|Conduit|Yahoo.*Toolbar|Bing Bar|Search Protect|Hola|Akamai NetSession|Chromium$' = 'Adware / browser hijacker'
    'Dell Digital Delivery|Dell Customer Connect|Dell Product Registration|Dell Mobile Connect|Dell Getting Started|Dell Update$' = 'Dell extra you do not need (Dell Command | Update covers drivers)'
    'WinZip(?! System)|WinRAR.*Trial' = 'Trial software'
    'Microsoft\.?(BingNews|BingWeather|GetHelp|Getstarted|MicrosoftOfficeHub|SolitaireCollection|WindowsFeedbackHub|ZuneVideo|MixedReality\.Portal|SkypeApp|3DBuilder|Microsoft3DViewer|Print3D|Messaging|OneConnect|BingSports|BingFinance)' = 'Built-in extra app. Safe to remove, can be reinstalled from the Store'
}

# Never offered for removal: Windows, runtimes, drivers, security, Dell tools that matter.
$Protect = 'Microsoft Visual C\+\+|\.NET|Windows (SDK|Driver|Software Development|App Runtime|Subsystem)|Microsoft Edge|WebView2|Microsoft Update Health|Windows PC Health|' +
           'Intel|Realtek|NVIDIA|AMD |AMD$|Radeon|Qualcomm|Killer|Synaptics|ELAN|Alps|Cirrus|Conexant|Waves|MaxxAudio|Broadcom|MediaTek|Rivet|Thunderbolt|' +
           'Driver|Chipset|Firmware|BIOS|Bluetooth|Wireless|Wi-?Fi|Graphics|Audio|Touchpad|Fingerprint|Camera|' +
           'Dell Command|Dell SupportAssist OS Recovery|Dell Power Manager|Dell Optimizer|Dell Pair|Dell Peripheral|Dell Trusted Device|Dell Encryption|Dell Security|' +
           'Microsoft Defender|Windows Defender|Vishwa Rekha|Microsoft\.(WindowsStore|StorePurchaseApp|DesktopAppInstaller|VCLibs|UI\.Xaml|NET|WindowsTerminal|SecHealthUI|Windows\.Photos|WindowsCalculator|WindowsNotepad|Paint|ScreenSketch|HEIFImageExtension|HEVCVideoExtension|VP9VideoExtensions|WebMediaExtensions|WebpImageExtension|RawImageExtension|AV1VideoExtension)'

function Get-Advice([string]$Name) {
    if ($Name -match $Protect -and $Name -notmatch 'Driver ?Booster|Driver ?Easy|DriverPack|Driver Support|Driver Updater|DriverFix|Driver Genius') {
        return @{ Kind = 'Keep'; Reason = 'Needed by Windows or your hardware' }
    }
    foreach ($k in $Recommend.Keys) { if ($Name -match $k) { return @{ Kind = 'Recommended'; Reason = $Recommend[$k] } } }
    return @{ Kind = 'Yours'; Reason = 'Your app. Remove only if you no longer use it' }
}

# ------------------------------------------------------------ inventory
function Get-InstalledApps {
    $list = New-Object System.Collections.ArrayList
    $roots = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
             'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
             'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    $seen = @{}
    foreach ($root in $roots) {
        foreach ($k in (Get-ChildItem $root -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
            if (-not $p.DisplayName -or -not $p.UninstallString) { continue }
            if ($p.SystemComponent -eq 1 -or $p.ParentKeyName -or $p.ReleaseType -match 'Update|Hotfix') { continue }
            $key = "$($p.DisplayName)|$($p.DisplayVersion)"
            if ($seen[$key]) { continue }; $seen[$key] = $true
            $adv = Get-Advice $p.DisplayName
            [void]$list.Add([pscustomobject]@{
                Type = 'Win32'; Name = [string]$p.DisplayName; Publisher = [string]$p.Publisher
                SizeMB = if ($p.EstimatedSize) { [math]::Round($p.EstimatedSize / 1024) } else { $null }
                Uninstall = [string]$p.UninstallString; Quiet = [string]$p.QuietUninstallString
                Msi = ($p.WindowsInstaller -eq 1); ProductCode = $k.PSChildName
                PerUser = $root -like 'HKCU:*'
                Kind = $adv.Kind; Reason = $adv.Reason; Package = $null
            })
        }
    }
    try {
        foreach ($a in (Get-AppxPackage -ErrorAction Stop | Where-Object { -not $_.IsFramework -and -not $_.NonRemovable -and $_.SignatureKind -eq 'Store' })) {
            $adv = Get-Advice $a.Name
            if ($adv.Kind -eq 'Yours') { $adv = @{ Kind = 'Yours'; Reason = 'Store app. Remove only if you no longer use it' } }
            [void]$list.Add([pscustomobject]@{
                Type = 'Store'; Name = ($a.Name -replace '^[^.]+\.', '' ); Publisher = ($a.Publisher -replace '^CN=([^,]+).*', '$1')
                SizeMB = $null; Uninstall = $null; Quiet = $null; Msi = $false; ProductCode = $null; PerUser = $true
                Kind = $adv.Kind; Reason = $adv.Reason; Package = $a.PackageFullName
            })
        }
    } catch { }
    return $list | Sort-Object @{ e = { @{ Recommended = 0; Yours = 1; Keep = 2 }[$_.Kind] } }, Name
}

# ------------------------------------------------------------ window
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Vishwa Rekha - Clean up apps'
$form.Size = New-Object System.Drawing.Size(860, 600)
$form.MinimumSize = New-Object System.Drawing.Size(700, 400)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$ico = Join-Path $AppDir 'vishwa-rekha.ico'
if (Test-Path $ico) { $form.Icon = New-Object System.Drawing.Icon($ico) }

$info = New-Object System.Windows.Forms.Label
$info.Dock = 'Top'; $info.Height = 40; $info.Padding = '10,6,10,0'
$info.Text = "Green = safe to remove (no effect on Windows or speed, usually makes it faster). Grey = needed by Windows or your hardware, locked.`nTick the apps to remove, then click Uninstall selected. A restore point is made first."
$form.Controls.Add($info)

$lv = New-Object System.Windows.Forms.ListView
$lv.Dock = 'Fill'; $lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.ShowGroups = $true
[void]$lv.Columns.Add('App', 260); [void]$lv.Columns.Add('Publisher', 150); [void]$lv.Columns.Add('Size', 60, 'Right'); [void]$lv.Columns.Add('Advice', 340)
$gRec  = New-Object System.Windows.Forms.ListViewGroup('Recommended to remove (safe)')
$gYour = New-Object System.Windows.Forms.ListViewGroup('Your apps')
$gKeep = New-Object System.Windows.Forms.ListViewGroup('Keep (needed by Windows or hardware)')
[void]$lv.Groups.AddRange(@($gRec, $gYour, $gKeep))
$form.Controls.Add($lv)
$lv.BringToFront()

$bar = New-Object System.Windows.Forms.FlowLayoutPanel
$bar.Dock = 'Bottom'; $bar.Height = 44; $bar.Padding = '8,6,8,6'; $bar.FlowDirection = 'LeftToRight'
$form.Controls.Add($bar)
function New-Button([string]$Text, [int]$Width, [scriptblock]$Click) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Width = $Width; $b.Height = 30; $b.Add_Click($Click); $bar.Controls.Add($b); return $b
}
$status = New-Object System.Windows.Forms.Label
$status.AutoSize = $false; $status.Width = 230; $status.Height = 30; $status.TextAlign = 'MiddleLeft'

$script:Loading = $false
function Load-List {
    $script:Loading = $true
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($a in Get-InstalledApps) {
        $it = New-Object System.Windows.Forms.ListViewItem($a.Name)
        [void]$it.SubItems.Add($a.Publisher)
        [void]$it.SubItems.Add($(if ($a.SizeMB) { "$($a.SizeMB) MB" } else { '' }))
        [void]$it.SubItems.Add($a.Reason)
        $it.Tag = $a; $it.ToolTipText = $a.Reason
        switch ($a.Kind) {
            'Recommended' { $it.Group = $gRec; $it.ForeColor = 'ForestGreen' }
            'Keep'        { $it.Group = $gKeep; $it.ForeColor = 'Gray' }
            default       { $it.Group = $gYour }
        }
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate(); $lv.ShowItemToolTips = $true
    $script:Loading = $false
    Update-Count
}
function Update-Count { $n = $lv.CheckedItems.Count; $btnGo.Text = "Uninstall selected ($n)"; $btnGo.Enabled = ($n -gt 0) }

$lv.Add_ItemCheck({ param($s, $e) if ($s.Items[$e.Index].Tag.Kind -eq 'Keep') { $e.NewValue = $e.CurrentValue } })
$lv.Add_ItemChecked({ if (-not $script:Loading) { Update-Count } })

[void](New-Button 'Select recommended' 140 { foreach ($i in $lv.Items) { if ($i.Tag.Kind -eq 'Recommended') { $i.Checked = $true } } })
[void](New-Button 'Clear' 70 { foreach ($i in $lv.CheckedItems) { $i.Checked = $false } })
$btnGo = New-Button 'Uninstall selected (0)' 160 { Start-Removal }
[void](New-Button 'Refresh' 70 { Load-List })
$bar.Controls.Add($status)

# ------------------------------------------------------------ removal
$script:Proc = $null
$script:ResultFile = $null
$watch = New-Object System.Windows.Forms.Timer
$watch.Interval = 1500
$watch.Add_Tick({
    if ($script:ResultFile -and (Test-Path $script:ResultFile)) {
        $done = @(Get-Content $script:ResultFile -ErrorAction SilentlyContinue).Count
        $status.Text = "Removing... $done done"
    }
    if ($script:Proc -and $script:Proc.HasExited) {
        $watch.Stop(); $script:Proc = $null
        Finish-Removal
    }
})

function Start-Removal {
    $sel = @($lv.CheckedItems | ForEach-Object { $_.Tag })
    if (-not $sel.Count) { return }
    $names = ($sel | Select-Object -First 15 | ForEach-Object { " - $($_.Name)" }) -join "`n"
    if ($sel.Count -gt 15) { $names += "`n ... and $($sel.Count - 15) more" }
    $ok = [System.Windows.Forms.MessageBox]::Show("Uninstall these $($sel.Count) app(s)?`n`n$names`n`nA restore point is created first. Some apps may show their own uninstall window.",
          'Vishwa Rekha', 'YesNo', 'Question')
    if ($ok -ne 'Yes') { return }

    $btnGo.Enabled = $false; $lv.Enabled = $false
    $work = Join-Path $env:TEMP ("VishwaRekha-cleanup-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $work -Force | Out-Null
    $script:ResultFile = Join-Path $work 'results.txt'

    # Store apps and per-user apps are removed as you, everything else in one elevated run.
    foreach ($a in @($sel | Where-Object { $_.Type -eq 'Store' })) {
        try { Remove-AppxPackage -Package $a.Package -ErrorAction Stop; Add-Content $script:ResultFile "OK`t$($a.Name)" }
        catch { Add-Content $script:ResultFile "FAILED`t$($a.Name)`t$($_.Exception.Message)" }
    }
    $win32 = @($sel | Where-Object { $_.Type -eq 'Win32' })
    if (-not $win32.Count) { Finish-Removal; return }
    $queue = Join-Path $work 'queue.json'
    $win32 | ConvertTo-Json -Depth 3 | Set-Content $queue -Encoding UTF8
    try {
        $script:Proc = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$AppDir\Remove-Apps.ps1`"",
            '-Queue', "`"$queue`"", '-Results', "`"$($script:ResultFile)`"")
        $status.Text = 'Removing...'
        $watch.Start()
    } catch {
        $status.Text = 'Cancelled (admin prompt declined)'
        $btnGo.Enabled = $true; $lv.Enabled = $true
    }
}

function Finish-Removal {
    $lines = @(Get-Content $script:ResultFile -ErrorAction SilentlyContinue)
    $ok = @($lines | Where-Object { $_ -like 'OK*' }).Count
    $failed = @($lines | Where-Object { $_ -like 'FAILED*' } | ForEach-Object { ($_ -split "`t")[1] })
    $msg = "$ok app(s) removed."
    if ($failed.Count) { $msg += "`n`nCould not remove:`n - " + ($failed -join "`n - ") + "`n`nYou can remove these in Settings > Apps." }
    if ($lines -match 'REBOOT') { $msg += "`n`nRestart your PC to finish." }
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Vishwa Rekha', 'OK', 'Information')
    $status.Text = "$ok removed, $($failed.Count) failed"
    $lv.Enabled = $true
    Load-List
}

$form.Add_Shown({ $form.Refresh(); Load-List })
[void]$form.ShowDialog()
