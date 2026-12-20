# Vishwa Rekha – PC Guardian

A small, self-maintaining protection app for Windows 10/11. It sits in the system tray as a shield,
keeps every layer of Windows' built-in protection switched on and up to date, and only speaks up
when something needs you: a blocked threat, protection that was turned off, or new Dell drivers.

## What protects you

PC Guardian does not ship its own virus scanner. It drives **Microsoft Defender**, the engine
already in Windows, which is updated by Microsoft several times a day and uses cloud protection to
block brand-new threats within seconds. Writing a separate engine would be heavier and much weaker.
PC Guardian's job is to make sure Defender is always fully on, fully updated and actually used.

| Area | What PC Guardian does |
|---|---|
| Virus & malware | Forces real-time, behaviour, script, archive, e-mail and USB scanning on; repairs them if turned off |
| New threats | Updates threat definitions whenever they are older than 4 hours; turns on cloud protection at High with automatic sample submission |
| Internet | Turns on Network Protection (blocks phishing, malware and scam sites in every browser and app), SmartScreen and the firewall on all networks |
| Adware / PUA | Blocks potentially unwanted apps and bundleware |
| Exploits | Turns on Attack Surface Reduction rules (credential theft, vulnerable drivers, malicious Office macros, obfuscated scripts, untrusted USB programs) |
| Clean-up | Removes active threats, quick scan daily, low-priority full scan weekly |
| Windows | Reports pending Windows security updates and checks that UAC is on |
| Dell drivers | Uses Dell Command \| Update to check every 12 hours and notifies you when driver, BIOS or firmware updates are available |

## Lightweight by design

* No service, no driver, no big UI. A scheduled task runs a short check every 2 hours and at startup as SYSTEM.
* The tray icon only reads a small status file every 30 seconds.
* Scans run at low CPU priority (30% average load cap).

## Install

1. Download this repository (Code → Download ZIP) and extract it.
2. Open the `src` folder and double-click **Install.cmd**, then accept the admin prompt.
3. On a Dell PC the installer offers to install *Dell Command | Update* through winget if it is missing.
4. Turn on **Tamper Protection** in Windows Security → Virus & threat protection → Manage settings.
   With it on, no malware can switch Defender off.

A shield appears in the tray. Left-click it for the overview; right-click for *Check & update now*,
Windows Security, Dell updates and the log folder.

Tray icon: shield = protected, yellow warning = something needs attention, red = at risk.

Uninstall with **Uninstall.cmd**. Defender settings that were switched on are left on.

## Settings

Edit `C:\ProgramData\PCGuardian\config.json` as administrator:

| Setting | Default | Meaning |
|---|---|---|
| `RansomwareProtection` | `false` | Controlled Folder Access. Strong ransomware shield, but it can block some apps from saving to Documents/Pictures until you allow them |
| `AttackSurfaceReduction` | `"Warn"` | `Off`, `Audit`, `Warn` or `Block` for the Office/script/USB rules. Credential-theft, vulnerable-driver and WMI-persistence rules are always `Block` |
| `DefinitionMaxAgeHours` | `4` | Update definitions when older than this |
| `QuickScanEveryHours` | `24` | |
| `FullScanEveryDays` | `7` | |
| `DellCheckEveryHours` | `12` | |
| `DellAutoInstall` | `false` | `true` installs Dell updates automatically (never reboots on its own) |
| `WindowsUpdateCheckHours` | `12` | |

## Files

| File | Runs as | Purpose |
|---|---|---|
| `Worker.ps1` | SYSTEM, scheduled | All checks, repairs, updates and scans; writes `status.json` and `events.json` |
| `Tray.ps1` | Signed-in user | Tray icon, notifications, overview window |
| `Launch-Tray.vbs` | Signed-in user | Starts the tray without a console window |
| `Install.ps1` / `Install.cmd` | Admin | Copies to `C:\Program Files\PCGuardian`, creates the scheduled tasks |
| `Uninstall.ps1` / `Uninstall.cmd` | Admin | Removes everything |

Logs: `C:\ProgramData\PCGuardian\worker.log`.

## Limits

* If another antivirus is installed, Defender goes into passive mode and PC Guardian reports it.
* Dell notifications need Dell Command \| Update (free from Dell). SupportAssist on its own has no command line.
* The app itself does not self-update yet; protection content (definitions, cloud intelligence) does.
