#define SourcePath ".."

#ifndef CHUDDER_VERSION
  #define CHUDDER_VERSION "latest"
#endif

[Setup]
AppId={{7C4E9A16-2B8D-4E51-9F3A-1D6C0B8E4A72}
AppName="Chudder"
AppVersion={#CHUDDER_VERSION}
AppPublisher="Jente"
AppPublisherURL="https://github.com/JenteJan/Chudder"
AppSupportURL="https://github.com/JenteJan/Chudder/issues"
AppUpdatesURL="https://github.com/JenteJan/Chudder/releases"
DefaultDirName={localappdata}\Programs\Chudder
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputBaseFilename=chudder_setup
Compression=lzma
SolidCompression=yes
WizardStyle=modern
; Windows is told the file types changed (the [Registry] section below).
ChangesAssociations=yes

SetupLogging=yes
UninstallLogging=yes
UninstallDisplayName="Chudder"
UninstallDisplayIcon={app}\chudder.exe
SetupIconFile="{#SourcePath}\icons\production\chudder_icon.ico"
LicenseFile="{#SourcePath}\LICENSE"
WizardImageFile={#SourcePath}\assets\windows-installer\chudder-installer-100.bmp,{#SourcePath}\assets\windows-installer\chudder-installer-125.bmp,{#SourcePath}\assets\windows-installer\chudder-installer-150.bmp

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourcePath}\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Chudder"; Filename: "{app}\chudder.exe"
Name: "{autodesktop}\Chudder"; Filename: "{app}\chudder.exe"; Tasks: desktopicon

; Chudder among the apps for video files: in "Open with" and in Settings >
; Default apps, where the user can make it the default. No type's default is
; taken (Windows leaves that to the user). HKA is the account for a per-user
; install and the machine for one for everyone. The app writes the same keys
; for a copy started from the zip (windows/runner/external_open_channel.cpp):
; keep the two alike. Everything is removed on uninstall; a type's own default
; and the other apps under it stay.
[Registry]
Root: HKA; Subkey: "Software\Classes\Chudder.Video"; ValueType: string; ValueName: ""; ValueData: "Video"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Chudder.Video"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "Video"
Root: HKA; Subkey: "Software\Classes\Chudder.Video\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\chudder.exe"",0"
Root: HKA; Subkey: "Software\Classes\Chudder.Video\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\chudder.exe"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "Chudder"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\chudder.exe"" ""%1"""
Root: HKA; Subkey: "Software\Chudder"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Chudder\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "Chudder"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Chudder\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Plays your Jellyfin library and the video files on this PC."
Root: HKA; Subkey: "Software\Chudder\Capabilities"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: """{app}\chudder.exe"",0"
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "Chudder"; ValueData: "Software\Chudder\Capabilities"; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".mkv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.mkv"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".mp4"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.mp4"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".m4v"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.m4v"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4v"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".avi"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.avi"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".mov"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.mov"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".wmv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.wmv"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".webm"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.webm"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".ts"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.ts"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".m2ts"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.m2ts"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".mts"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.mts"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mts\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mts\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mts"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".mpg"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.mpg"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpg"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".mpeg"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.mpeg"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpeg"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".flv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.flv"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".ogv"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.ogv"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".3gp"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.3gp"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "Chudder.Video"
Root: HKA; Subkey: "Software\Classes\Applications\chudder.exe\SupportedTypes"; ValueType: string; ValueName: ".divx"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\.divx"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.divx\OpenWithProgids"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.divx\OpenWithProgids"; ValueType: string; ValueName: "Chudder.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Chudder\Capabilities\FileAssociations"; ValueType: string; ValueName: ".divx"; ValueData: "Chudder.Video"

[Run]
Filename: "{app}\chudder.exe"; Description: "{cm:LaunchProgram,Chudder}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  case CurUninstallStep of
    usUninstall:
      begin
        if MsgBox('Would you like to delete the application''s data? This action cannot be undone. Synced files will remain unaffected.', mbConfirmation, MB_YESNO) = IDYES then
        begin
            if DelTree(ExpandConstant('{localappdata}\Chudder'), True, True, True) = False then
            begin
                Log(ExpandConstant('{localappdata}\Chudder could not be deleted. Skipping...'));
            end;
        end;
      end;
  end;
end;
