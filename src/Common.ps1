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
