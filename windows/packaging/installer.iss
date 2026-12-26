; NovelAI Desktop Windows Installer (Inno Setup 6)
; Built automatically in GitHub Actions on windows-latest.

#ifndef AppVersion
  #define AppVersion "1.2.10"
#endif

[Setup]
AppId={{8D6B2A1E-5C3F-4B94-9E71-3F8A9C2D4E10}
AppName=NovelAI Desktop
AppVersion={#AppVersion}
AppPublisher=NovelAI Desktop
DefaultDirName={localappdata}\Programs\NovelAI Desktop
DefaultGroupName=NovelAI Desktop
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\dist-artifacts
OutputBaseFilename=NovelAI-Desktop-Windows-Setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\novel_ai_desktop.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=force

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\NovelAI Desktop"; Filename: "{app}\novel_ai_desktop.exe"; IconFilename: "{app}\novel_ai_desktop.exe"
Name: "{autodesktop}\NovelAI Desktop"; Filename: "{app}\novel_ai_desktop.exe"; IconFilename: "{app}\novel_ai_desktop.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\novel_ai_desktop.exe"; Flags: nowait runasoriginaluser; Check: IsAppUpdate
Filename: "{app}\novel_ai_desktop.exe"; Description: "{cm:LaunchProgram,NovelAI Desktop}"; Flags: nowait postinstall skipifsilent

[Code]
function IsAppUpdate(): Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:APPUPDATE|0}') = '1');
end;
