# Tiny assertion helpers for the integration tests (Windows PowerShell 5.1).
$script:Failures = 0
function Assert([bool]$Condition, [string]$Message) {
    if ($Condition) { Write-Host "  PASS  $Message" -ForegroundColor Green }
    else { Write-Host "::error::FAIL  $Message"; $script:Failures++ }
}
function Complete-Tests { if ($script:Failures) { Write-Host "$script:Failures check(s) failed"; exit 1 } else { Write-Host 'All checks passed'; exit 0 } }
