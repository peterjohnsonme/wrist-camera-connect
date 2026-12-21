; Inno Setup script for the Windows installer. scripts\build-windows-app.ps1 -Installer
; compiles it after building dist\Wrist Camera Connect\, passing the version and folders:
;   ISCC /DAppVersion=0.2.2 /DSourceDir=<app folder> /DOutputDir=<dist> installer.iss
;
; Installs for the current user by default (no admin prompt), into
; %LOCALAPPDATA%\Programs\Wrist Camera Connect; the setup offers all users too.
; Photos in Pictures\Wrist Camera Connect are never touched, by install or uninstall.

#ifndef AppVersion
  #error Pass /DAppVersion=x.y.z
#endif
#ifndef SourceDir
  #error Pass /DSourceDir=<the built app folder>
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

#define AppName "Wrist Camera Connect"
#define AppExe "Wrist Camera Connect.exe"

[Setup]
; Never change AppId: Windows uses it to recognise upgrades and to uninstall.
AppId={{865FDA64-6107-41B5-B324-76BD2A66EBD0}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Peter Johnson
AppPublisherURL=https://github.com/peterjohnsonme/wrist-camera-connect
AppSupportURL=https://github.com/peterjohnsonme/wrist-camera-connect/issues
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\{#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\{#AppExe}
SetupIconFile=..\..\assets\AppIcon.ico
OutputDir={#OutputDir}
OutputBaseFilename=WristCameraConnect-{#AppVersion}-windows-x64-setup
Compression=lzma2/max
SolidCompression=yes

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
