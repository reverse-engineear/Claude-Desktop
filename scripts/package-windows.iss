; Inno Setup installer template for Claude Desktop Clone (Windows).
;
; Prerequisites:
;   1. Build the portable folder first:
;        .\scripts\package-windows.ps1
;   2. Install Inno Setup 6 (https://jrsoftware.org/isinfo.php).
;   3. Compile this file:
;        ISCC.exe scripts\package-windows.iss
;
; Output: dist\claude-desktop-clone-windows-x64-setup.exe
; The resulting installer is unsigned unless you configure code signing
; (SignTool) in Inno Setup.

#ifndef MyAppVersion
#define MyAppVersion "1.0.0"
#endif
#define MyAppName "Claude Desktop Clone"
#define MyAppPublisher "Claude Desktop Clone contributors"
#define MyAppURL "https://example.invalid/claude-desktop-clone"
#define MyStageDir "..\dist\claude-desktop-clone-windows-x64"

[Setup]
AppId={{6F4B2A1C-6E2D-4C7B-9C3E-2B1D5A7F8E90}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
DefaultDirName={autopf}\Claude Desktop Clone
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\frontend\claude_desktop_clone.exe
OutputDir=..\dist
OutputBaseFilename=claude-desktop-clone-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"

[Files]
Source: "{#MyStageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\start.cmd"; WorkingDir: "{app}"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\start.cmd"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\start.cmd"; Description: "Launch {#MyAppName}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent shellexec
