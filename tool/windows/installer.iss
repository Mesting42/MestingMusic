[Setup]
#ifndef InstallerAppId
#define InstallerAppId "MestingMusic.Windows.Stable"
#define InstallerDisplayName "Mesting Music"
#else
#define InstallerDisplayName "Mesting Music (Upgrade Test)"
#endif
AppId={#InstallerAppId}
AppName={#InstallerDisplayName}
AppVersion={#ProductVersion}
AppPublisher=Mesting Music
DefaultDirName={localappdata}\Programs\Mesting Music
DefaultGroupName=Mesting Music
UninstallDisplayIcon={app}\mesting_music.exe
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
PrivilegesRequired=lowest
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
OutputDir={#OutputFolder}
OutputBaseFilename=Mesting-Music-{#ProductVersion}-Windows-x64-Setup

[Files]
Source: "{#BundleFolder}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#InstallerDisplayName}"; Filename: "{app}\mesting_music.exe"; WorkingDir: "{app}"; AppUserModelID: "{#InstallerAppId}"

[Run]
Filename: "{app}\mesting_music.exe"; WorkingDir: "{app}"; Description: "Launch Mesting Music"; Flags: nowait postinstall skipifsilent

Filename: "{app}\mesting_music.exe"; WorkingDir: "{app}"; Flags: nowait runasoriginaluser; Check: IsUpdateHandoff

[Code]
var
  UpdateParentExited: Boolean;
  UpdateFilesInstalled: Boolean;

function OpenProcess(DesiredAccess: LongWord; InheritHandle: Boolean;
  ProcessId: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: THandle; Milliseconds: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';

function ParentProcessId: Integer;
begin
  Result := StrToIntDef(ExpandConstant('{param:MESTINGPID|0}'), 0);
end;

function IsUpdateHandoff: Boolean;
begin
  Result := WizardSilent and (ParentProcessId > 0);
end;

function InitializeSetup: Boolean;
var
  Parent: THandle;
begin
  Result := True;
  if not IsUpdateHandoff then
    exit;

  { The client checkpoints playback before handing off. Wait for Windows to
    release its executable and DLLs before touching the installation directory. }
  Parent := OpenProcess($00100000, False, ParentProcessId);
  if Parent = 0 then
    UpdateParentExited := DLLGetLastError = 87
  else
  begin
    UpdateParentExited := WaitForSingleObject(Parent, 30000) = 0;
    CloseHandle(Parent);
  end;
  Result := UpdateParentExited;
  if not Result then
    Log('Mesting update stopped: the previous process did not exit.');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    UpdateFilesInstalled := True;
end;

procedure DeinitializeSetup;
var
  AppDir, AppExe: String;
  ResultCode: Integer;
begin
  { Inno rolls back a failed copy. Reopen the installed application so a
    failed automatic upgrade does not leave the user without their player. }
  if not UpdateParentExited or UpdateFilesInstalled then
    exit;
  AppDir := ExpandConstant('{param:DIR|}');
  AppExe := AddBackslash(AppDir) + 'mesting_music.exe';
  if (AppDir <> '') and FileExists(AppExe) then
    ExecAsOriginalUser(AppExe, '', AppDir, SW_SHOWNORMAL, ewNoWait, ResultCode);
end;
