# Workflows

| Workflow | Trigger | Job | What it checks / does |
|---|---|---|---|
| Checks | PR, push to main | Parse PowerShell scripts | Every `src/*.ps1` parses in Windows PowerShell 5.1 |
| | | Lint PowerShell | PSScriptAnalyzer finds no errors |
| | | Check version.txt | `src/version.txt` is `x.y.z` |
| Release | `src/version.txt` or `installer/` changes on main, or run by hand | Read version | Stops if that version is already released |
| | | Build update package | `VishwaRekha-X.Y.Z.zip` + `.sha256`, used by installed apps to self-update |
| | | Build setup EXE | `VishwaRekha-Setup-X.Y.Z.exe` with Inno Setup (`installer/VishwaRekha.iss`) |
| | | Publish GitHub release | Attaches all of the above to release `vX.Y.Z` |

No secrets needed: Release uses the built-in `GITHUB_TOKEN` with `contents: write`.

## Shipping an update

1. Change the code and bump `src/version.txt` (for example `1.1.0`).
2. Merge to main. The Release workflow creates release `v1.1.0` on its own.
3. Every installed copy picks it up within 24 hours (or at once via the tray's *Check & update now*).
