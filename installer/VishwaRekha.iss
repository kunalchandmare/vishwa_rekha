; Vishwa Rekha setup. Built by the Release workflow with Inno Setup:
;   set VR_VERSION=1.2.0 && iscc installer\VishwaRekha.iss
#define AppVersion GetEnv("VR_VERSION")
#if AppVersion == ""
  #define AppVersion "0.0.0"
#endif
#define PS "{sys}\WindowsPowerShell\v1.0\powershell.exe"

[Setup]
AppId=VishwaRekha
AppName=Vishwa Rekha
AppVersion={#AppVersion}
AppVerName=Vishwa Rekha {#AppVersion}
AppPublisher=Vishwa Rekha
AppPublisherURL=https://github.com/kunalchandmare/vishwa_rekha
AppSupportURL=https://github.com/kunalchandmare/vishwa_rekha/issues
AppUpdatesURL=https://github.com/kunalchandmare/vishwa_rekha/releases
VersionInfoVersion={#AppVersion}
VersionInfoDescription=Vishwa Rekha setup
DefaultDirName={autopf}\VishwaRekha
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
OutputBaseFilename=VishwaRekha-Setup-{#AppVersion}
SetupIconFile=..\src\vishwa-rekha.ico
UninstallDisplayIcon={app}\vishwa-rekha.ico
UninstallDisplayName=Vishwa Rekha
WizardStyle=modern
WizardSmallImageFile=setup-small.bmp,setup-small-200.bmp
Compression=lzma2/max
SolidCompression=yes
CloseApplications=no

[Files]
Source: "..\src\*"; DestDir: "{app}"; Excludes: "*.cmd"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Vishwa Rekha"; Filename: "{sys}\wscript.exe"; Parameters: """{app}\Launch-Tray.vbs"""; IconFilename: "{app}\vishwa-rekha.ico"; Comment: "Show the Vishwa Rekha shield in the tray"
Name: "{autoprograms}\Vishwa Rekha - Clean up apps"; Filename: "{#PS}"; Parameters: "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File ""{app}\AppCleanup.ps1"""; IconFilename: "{app}\vishwa-rekha.ico"

[Run]
Filename: "{#PS}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\Install.ps1"" -FromSetup"; StatusMsg: "Switching on protection and updating threat definitions..."; Flags: runhidden waituntilterminated

[UninstallRun]
Filename: "{#PS}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\Uninstall.ps1"""; Flags: runhidden waituntilterminated; RunOnceId: "RemoveVishwaRekha"
