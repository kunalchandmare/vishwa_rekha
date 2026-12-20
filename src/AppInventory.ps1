<#
  Vishwa Rekha - installed-app inventory and removal advice (dot-sourced by
  AppCleanup.ps1 and the tests). No UI here.
#>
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
                PerUser = $root -like 'HKCU:*'; RegPath = $k.PSPath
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
                SizeMB = $null; Uninstall = $null; Quiet = $null; Msi = $false; ProductCode = $null; PerUser = $true; RegPath = $null
                Kind = $adv.Kind; Reason = $adv.Reason; Package = $a.PackageFullName
            })
        }
    } catch { }
    return $list | Sort-Object @{ e = { @{ Recommended = 0; Yours = 1; Keep = 2 }[$_.Kind] } }, Name
}

