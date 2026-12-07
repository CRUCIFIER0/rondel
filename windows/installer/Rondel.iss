; Rondel for Windows installer (Inno Setup 6).
; Built by .github/workflows/windows.yml after package.ps1 has produced windows\dist\Rondel\.
;   iscc windows\installer\Rondel.iss          -> windows\dist\Rondel-Setup.exe
; Installs for the current user only, so no administrator prompt is needed.

#define AppVersion GetEnv("RONDEL_VERSION")
#if AppVersion == ""
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{6F3B1C52-8E0A-4C1B-9B57-52D0B1E3A9C4}
AppName=Rondel
AppVersion={#AppVersion}
AppPublisher=Rondel
DefaultDirName={localappdata}\Programs\Rondel
DefaultGroupName=Rondel
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
OutputDir=..\dist
OutputBaseFilename=Rondel-Setup
SetupIconFile=..\src\Rondel.App\Assets\Rondel.ico
UninstallDisplayIcon={app}\Rondel.exe
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: "startup"; Description: "Start Rondel when I sign in"; Flags: checkedonce
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "..\dist\Rondel\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Rondel"; Filename: "{app}\Rondel.exe"
Name: "{userdesktop}\Rondel"; Filename: "{app}\Rondel.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Rondel"; \
  ValueData: """{app}\Rondel.exe"""; Flags: uninsdeletevalue; Tasks: startup

[Run]
Filename: "{app}\Rondel.exe"; Description: "Open Rondel"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "taskkill.exe"; Parameters: "/IM Rondel.exe /F"; Flags: runhidden; RunOnceId: "StopRondel"
