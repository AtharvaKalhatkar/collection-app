#ifndef AppReleaseVersion
  #define AppReleaseVersion "1.0.7"
#endif

[Setup]
AppId={{B7F2D9A1-4E53-4C8E-9A41-2C8B7D6E1F01}
AppName=Purva Enterprises ERP
AppVersion={#AppReleaseVersion}
AppPublisher=Purva Enterprises
AppPublisherURL=https://purva-enterprises.kalhatkaratharva01.workers.dev/
DefaultDirName={localappdata}\Purva Enterprises ERP
DefaultGroupName=Purva Enterprises ERP
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=output
OutputBaseFilename=PurvaEnterprises_Setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\PurvaEnterprises.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Purva Enterprises ERP"; Filename: "{app}\PurvaEnterprises.exe"
Name: "{autoprograms}\Uninstall Purva Enterprises ERP"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Purva Enterprises ERP"; Filename: "{app}\PurvaEnterprises.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\PurvaEnterprises.exe"; Description: "{cm:LaunchProgram,Purva Enterprises ERP}"; Flags: nowait postinstall skipifsilent
