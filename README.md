<p align="center"><img src="assets/logo.png" alt="Vishwa Rekha logo" width="640"></p>

# Vishwa Rekha (विश्व रेखा)

*Vishwa Rekha* is the protective line drawn around your PC, like the Lakshman Rekha that nothing harmful may cross.
The logo shows that line as a saffron circle around the world (विश्व), inside a shield, marked with **व**.

A small, self-maintaining protection app for Windows 10/11. It sits in the system tray as a shield,
keeps every layer of Windows' built-in protection switched on and up to date, and only speaks up
when something needs you: a blocked threat, protection that was turned off, or new Dell drivers.

## What protects you

Vishwa Rekha does not ship its own virus scanner. It drives **Microsoft Defender**, the engine
already in Windows, which is updated by Microsoft several times a day and uses cloud protection to
block brand-new threats within seconds. Writing a separate engine would be heavier and much weaker.
Vishwa Rekha's job is to make sure Defender is always fully on, fully updated and actually used.

| Area | What Vishwa Rekha does |
|---|---|
| Virus & malware | Forces real-time, behaviour, script, archive, e-mail and USB scanning on; repairs them if turned off |
| New threats | Updates threat definitions whenever they are older than 4 hours; turns on cloud protection at High with automatic sample submission |
| Internet | Turns on Network Protection (blocks phishing, malware and scam sites in every browser and app), SmartScreen and the firewall on all networks |
| Adware / PUA | Blocks potentially unwanted apps and bundleware |
| Exploits | Turns on Attack Surface Reduction rules (credential theft, vulnerable drivers, malicious Office macros, obfuscated scripts, untrusted USB programs) |
| Clean-up | Removes active threats, quick scan daily, low-priority full scan weekly |
| Windows | Reports pending Windows security updates and checks that UAC is on |
| Dell drivers | On Dell PCs only (skipped on other makes). Uses Dell Command \| Update to check every 12 hours and notifies you when driver, BIOS or firmware updates are available |

## Lightweight by design

* No service, no driver, no big UI. A scheduled task runs a short check every 2 hours and at startup as SYSTEM.
* The tray icon only reads a small status file every 30 seconds.
* Scans run at low CPU priority (30% average load cap).

## Install

1. Download **VishwaRekha-Setup-X.Y.Z.exe** from the [latest release](https://github.com/kunalchandmare/vishwa_rekha/releases/latest) and run it.
   Windows may say "Windows protected your PC" because the setup isn't code-signed yet: click *More info* → *Run anyway*.
   (Without the .exe: download the ZIP, open `src` and double-click **Install.cmd**.)
2. Accept the admin prompt.
3. On a Dell PC the installer offers to install *Dell Command | Update* through winget if it is missing.
4. Turn on **Tamper Protection** in Windows Security → Virus & threat protection → Manage settings.
   With it on, no malware can switch Defender off.

The व shield appears in the tray. Left-click it for the overview; right-click for *Check & update now*,
Windows Security, Dell updates and the log folder.

While a check runs the overview shows *Step 3 of 7* with a progress bar; **Stop check** (button or tray menu)
cancels it at once, including Windows Update, Dell and Defender scans it started.

Tray icon: plain shield = protected, yellow dot = something needs attention, red dot = at risk.

**Every check in the overview is clickable.** Click it and Vishwa Rekha fixes it:

| Check | What a click does |
|---|---|
| Protection settings, definitions, firewall, SmartScreen | Repairs them and updates threat definitions immediately |
| Tamper protection | Opens the exact Windows Security page to switch it on |
| Threats | Opens Defender's protection history |
| Windows Update | Opens Windows Update and starts checking/installing |
| User Account Control | Opens the UAC settings |
| Dell drivers | Installs Dell Command \| Update if missing, otherwise installs the available Dell updates (no forced restart) |

## Clean up apps

Right-click the tray icon → **Clean up apps...** (or the button in the overview). It only runs while open.

* **Recommended to remove (green)**: only apps whose removal has no effect on Windows, drivers or speed:
  trial/extra antivirus that clashes with Defender, driver-updater and "PC optimiser" junk, adware and
  browser hijackers, promo games and apps, Dell extras you don't need, and built-in extras like Bing News.
* **Your apps**: everything else. Tick one only if you no longer use it.
* **Keep (grey, locked)**: Windows runtimes, Edge/WebView2, drivers, Intel/Realtek/NVIDIA/AMD software,
  Dell Command | Update and other Dell hardware tools, Defender. These can't be ticked.

Click **Select recommended** or tick apps yourself, then **Uninstall selected**. Vishwa Rekha's own background task
removes them (no admin prompt), after making a restore point, with a progress bar ("Removing 2 of 5"). Apps that
only have their own uninstall window are opened for you one after another at the end. **Stop** halts after the current app.
Log: `C:\ProgramData\VishwaRekha\cleanup.log`.

## Updates to the app itself

Once a day Vishwa Rekha checks this repository's latest GitHub release. When a newer version exists,
the tray shows **"Vishwa Rekha X is available"**: click it (or the *Vishwa Rekha version* row in the
overview) and confirm, and it downloads, verifies the SHA-256 checksum and installs. The tray restarts
on the new version. Right-click → **Check for updates** checks right away.
Set `"AutoUpdate"` to `"Auto"` to install without asking, or `"Off"` to stop checking.
To ship a new version, see [.github/README.md](.github/README.md).

Uninstall from **Settings > Apps > Vishwa Rekha**, or with **Uninstall.cmd**. Defender settings that were switched on are left on.
Installing also removes the first version (PC Guardian) automatically.

## Settings

Edit `C:\ProgramData\VishwaRekha\config.json` as administrator:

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
| `AutoUpdate` | `"Ask"` | `Ask` = notify and install when you click, `Auto` = install silently, `Off` = never check |
| `UpdateCheckHours` | `24` | |
| `UpdateRepo` | `kunalchandmare/vishwa_rekha` | Where releases come from (the repository must be public) |

## Files

| File | Runs as | Purpose |
|---|---|---|
| `Worker.ps1` | SYSTEM, scheduled | All checks, repairs, updates and scans; writes `status.json` and `events.json` |
| `Tray.ps1` | Signed-in user | Tray icon, notifications, overview window |
| `AppCleanup.ps1` | Signed-in user, on demand | Clean up apps window |
| `Remove-Apps.ps1` | Admin, on demand | Uninstalls the selected desktop apps |
| `Launch-Tray.vbs` | Signed-in user | Starts the tray without a console window |
| `Install.ps1` / `Install.cmd` | Admin | Copies to `C:\Program Files\VishwaRekha`, creates the scheduled tasks |
| `Uninstall.ps1` / `Uninstall.cmd` | Admin | Removes everything |

Logs: `C:\ProgramData\VishwaRekha\worker.log`.

## Limits

* If another antivirus is installed, Defender goes into passive mode and Vishwa Rekha reports it.
* Dell notifications need Dell Command \| Update (free from Dell). SupportAssist on its own has no command line.
* Updates are verified by checksum, not by a code signature. Signing the scripts is a good next step.
