[Setup]
AppId=VitalyArt.AulaF75Max
AppName=Aula F75 Max Driver
AppVersion={#Version}
DefaultDirName={autopf}\Aula F75 Max Driver
DefaultGroupName=Aula F75 Max Driver
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
UsePreviousPrivileges=yes
MinVersion=10.0.17763
#if Arch == "x64"
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
#else
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#endif
OutputDir=dist
OutputBaseFilename=AulaF75MaxDriver-v{#Version}-Windows-{#Arch}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=App\icon.ico
UninstallDisplayIcon={app}\Aula.exe
CloseApplications=yes
[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
[Files]
Source: "publish\{#Arch}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "current-user.flag"; DestDir: "{app}"; Check: not IsAdminInstallMode
[Icons]
Name: "{autoprograms}\Aula F75 Max Driver"; Filename: "{app}\Aula.exe"
[Run]
Filename: "{app}\Aula.exe"; Description: "{cm:LaunchProgram,Aula F75 Max Driver}"; Flags: postinstall nowait skipifsilent runasoriginaluser
[UninstallDelete]
Type: files; Name: "{app}\current-user.flag"

