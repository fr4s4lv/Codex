; Installatore Windows di Codex (Inno Setup 6)
#define NomeApp "Codex"
#define Versione "0.1.0"

[Setup]
ChangesAssociations=yes
AppId={{3F2B9C1E-7A4D-4E61-9B2A-C0DE5A1F0001}
AppName={#NomeApp}
AppVersion={#Versione}
AppPublisher={#NomeApp}
DefaultDirName={autopf}\{#NomeApp}
DefaultGroupName={#NomeApp}
OutputDir=..\dist
OutputBaseFilename=Codex-installazione-windows
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\codex.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#NomeApp}"; Filename: "{app}\codex.exe"
Name: "{autodesktop}\{#NomeApp}"; Filename: "{app}\codex.exe"; Tasks: desktopicon

[Registry]
; i PDF si aprono con Codex (doppio clic, «Apri con» e tasto destro)
Root: HKA; Subkey: "Software\Classes\Codex.PDF"; ValueType: string; ValueName: ""; ValueData: "Documento PDF"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Codex.PDF\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\codex.exe,0"
Root: HKA; Subkey: "Software\Classes\Codex.PDF\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\codex.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\.pdf\OpenWithProgids"; ValueType: string; ValueName: "Codex.PDF"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\SystemFileAssociations\.pdf\shell\Codex"; ValueType: string; ValueName: ""; ValueData: "Apri con Codex"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\SystemFileAssociations\.pdf\shell\Codex"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\codex.exe,0"
Root: HKA; Subkey: "Software\Classes\SystemFileAssociations\.pdf\shell\Codex\command"; ValueType: string; ValueName: ""; ValueData: """{app}\codex.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\codex.exe\SupportedTypes"; ValueType: string; ValueName: ".pdf"; ValueData: ""; Flags: uninsdeletekey

[Run]
Filename: "{app}\codex.exe"; Description: "{cm:LaunchProgram,{#NomeApp}}"; Flags: nowait postinstall skipifsilent
