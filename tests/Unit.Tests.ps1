# JSON helpers and app advice rules, in Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Assert.ps1"
. "$root\src\Common.ps1"
. "$root\src\AppInventory.ps1"

Write-Host '== JSON helpers'
$tmp = Join-Path $env:TEMP 'vr-unit'; New-Item -ItemType Directory $tmp -Force | Out-Null
'[{"Id":1,"T":"a"},{"Id":2,"T":"b"}]' | Set-Content "$tmp\two.json"
$l = Read-JsonList "$tmp\two.json"
Assert ($l.Count -eq 2) 'Read-JsonList returns 2 items for a 2-item list'
Assert ($l[1].T -eq 'b') 'Read-JsonList items keep their fields'
'{"Id":1}' | Set-Content "$tmp\one.json"
Assert ((Read-JsonList "$tmp\one.json").Count -eq 1) 'Read-JsonList wraps a single object'
Assert ((Read-JsonList "$tmp\missing.json").Count -eq 0) 'Read-JsonList of a missing file is empty'
Write-Json "$tmp\w.json" @()
Assert ((Get-Content "$tmp\w.json" -Raw).Trim() -eq '[]') 'Write-Json writes an empty list as []'
Write-Json "$tmp\w1.json" @([pscustomobject]@{ A = 1 })
Assert ((Read-JsonList "$tmp\w1.json").Count -eq 1) 'Write-Json + Read-JsonList round-trip a 1-item list'
Assert ((Read-Json "$tmp\missing.json" 'dflt') -eq 'dflt') 'Read-Json returns the default for a missing file'

Write-Host '== Removal advice'
$cases = @{
    'McAfee LiveSafe' = 'Recommended'; 'Driver Booster 11' = 'Recommended'; 'Candy Crush Saga' = 'Recommended'
    'Dell Digital Delivery' = 'Recommended'; 'CCleaner' = 'Recommended'; 'Microsoft.BingNews' = 'Recommended'
    'Intel(R) Graphics Driver' = 'Keep'; 'Microsoft Visual C++ 2015-2022 Redistributable (x64)' = 'Keep'
    'Dell Command | Update' = 'Keep'; 'Realtek Audio Driver' = 'Keep'; 'Microsoft Edge' = 'Keep'
    'Microsoft.WindowsCalculator' = 'Keep'; 'Google Chrome' = 'Yours'; 'Spotify' = 'Yours'; '7-Zip 23.01' = 'Yours'
}
foreach ($k in $cases.Keys) { Assert ((Get-Advice $k).Kind -eq $cases[$k]) "'$k' is $($cases[$k])" }

Write-Host '== Inventory of this machine'
$apps = @(Get-InstalledApps)
Assert ($apps.Count -gt 5) "found $($apps.Count) installed apps"
Assert (-not ($apps | Where-Object { -not $_.Name -or $_.Name -isnot [string] })) 'every app has a text name'
Assert (-not ($apps | Where-Object { $_.Kind -notin 'Recommended', 'Yours', 'Keep' })) 'every app has a known advice kind'
Assert (-not ($apps | Where-Object { $_.Type -eq 'Win32' -and -not $_.RegPath })) 'every desktop app has a registry path'
$apps | Group-Object Kind | ForEach-Object { Write-Host "    $($_.Name): $($_.Count)" }
Complete-Tests
