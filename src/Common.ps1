<#
  Vishwa Rekha - helpers shared by every script (dot-sourced).
  Windows PowerShell 5.1's ConvertFrom-Json returns a JSON list as ONE object
  instead of its items; these helpers always hand back the items.
#>
function Read-Json([string]$Path, $Default = $null) {
    if (-not (Test-Path $Path)) { return $Default }
    try {
        $text = Get-Content -Path $Path -Raw -ErrorAction Stop
        if (-not $text -or -not $text.Trim()) { return $Default }
        $obj = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        return $obj          # 'return' of a variable unrolls a list into its items
    } catch { return $Default }
}

# Always returns an array (possibly empty) of the items in a JSON list file.
function Read-JsonList([string]$Path) {
    $items = New-Object System.Collections.ArrayList
    foreach ($i in @(Read-Json $Path)) {
        if ($i -is [System.Array]) { foreach ($j in $i) { [void]$items.Add($j) } }
        elseif ($null -ne $i) { [void]$items.Add($i) }
    }
    return ,($items.ToArray())
}

function Write-Json([string]$Path, $Object) {
    $tmp = "$Path.tmp"
    if ($Object -is [System.Array] -and $Object.Count -eq 0) { $json = '[]' }      # 5.1 writes nothing for an empty list
    else { $json = ConvertTo-Json -InputObject $Object -Depth 6 }
    Set-Content -Path $tmp -Value $json -Encoding UTF8
    Move-Item -Path $tmp -Destination $Path -Force
}

# ------------------------------------------------------------ windows
# A PowerShell started hidden passes "hidden/minimized" on to the FIRST window it
# shows. Hiding the console first uses up that flag, so our forms open normally.
if (-not ('VR.Win' -as [type])) {
    Add-Type -Namespace VR -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
'@
}
function Hide-Console { try { $h = [VR.Win]::GetConsoleWindow(); if ($h -ne [IntPtr]::Zero) { [void][VR.Win]::ShowWindow($h, 0) } } catch { } }

# Restore (if minimized) and bring a window to the front.
function Show-Front($Form) {
    try {
        $Form.WindowState = 'Normal'
        if (-not $Form.Visible) { $Form.Show() }
        [void][VR.Win]::ShowWindow($Form.Handle, 9)
        $Form.TopMost = $true; $Form.Activate(); $Form.TopMost = $false
        [void][VR.Win]::SetForegroundWindow($Form.Handle)
    } catch { }
}

# Bring an already open window of ours to the front by its title.
# Returns $true only if the user can really see it afterwards. Invisible leftovers
# (older versions could start hidden and never close) are skipped.
# [NullString]::Value: PowerShell passes a plain $null as "", which matches no window.
function Show-ExistingWindow([string]$Title) {
    $h = [IntPtr]::Zero
    while ($true) {
        $h = [VR.Win]::FindWindowEx([IntPtr]::Zero, $h, [NullString]::Value, $Title)
        if ($h -eq [IntPtr]::Zero) { return $false }
        if (-not [VR.Win]::IsWindowVisible($h)) { continue }
        if ([VR.Win]::IsIconic($h)) {
            [void][VR.Win]::ShowWindow($h, 9)
            if ([VR.Win]::IsIconic($h)) { continue }      # runs as admin and we don't: Windows blocks us
        }
        [void][VR.Win]::SetForegroundWindow($h)
        return $true
    }
}

# Closes tray and Clean up windows left running by any version (needs admin rights).
function Stop-UserWindows([string]$Product = 'VishwaRekha') {
    $pattern = [regex]::Escape("\$Product\") + '(AppCleanup|Tray)\.ps1'
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match $pattern -and $_.ProcessId -ne $PID } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
