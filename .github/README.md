# Workflows

| Workflow | Trigger | Job | What it checks / does |
|---|---|---|---|
| Checks | PR, push to main | Parse PowerShell scripts | Every `src/*.ps1` parses in Windows PowerShell 5.1 |
| | | Lint PowerShell | PSScriptAnalyzer finds no errors |
| | | Check version.txt | `src/version.txt` is `x.y.z` |
| Release | Tag `vX.Y.Z` | Package and publish release | Tag matches `version.txt`; builds `VishwaRekha-X.Y.Z.zip` + `.sha256` and publishes the GitHub release that installed apps update from |

No secrets needed: Release uses the built-in `GITHUB_TOKEN` with `contents: write`.

## Shipping an update

1. Change the code and bump `src/version.txt` (for example `1.1.0`).
2. Merge to main, then push a tag: `git tag v1.1.0 && git push origin v1.1.0`.
3. Every installed copy picks it up within 24 hours (or at once via the tray's *Check & update now*).
