; Lantern's own installer (Inno Setup 6, built offline; docs/adr/0007-self-hosted-no-third-party.md).
; tools/release/build.ps1 compiles it after the export and the leak check pass:
;   ISCC.exe /DAppVersion=0.1.0 /DAppVersionWin=0.1.0.0 /DBuildDir=<folder with Lantern.exe and Lantern.pck>
;            /DOutputDir=<folder outside the project> tools\installer\lantern.iss
;
; - Per user, no administrator rights: installs to %LOCALAPPDATA%\Programs\Lantern and upgrades in place.
; - Start menu folder "Lantern" (the game, both quick-start guides, the uninstaller); optional desktop shortcut.
; - Optional task: the Windows Firewall rule named exactly "Lantern" (the Connection Doctor checks that name).
;   Adding it needs administrator rights, so only that step asks Windows for permission. If the DM says no,
;   nothing else changes: Windows asks "Allow access?" the first time Lantern hosts (Lantern.exe's file
;   description is "Lantern", so that rule is named "Lantern" too), or the DM runs lantern_firewall.cmd in
;   the install folder with "Run as administrator".
; - Uninstalling removes the program only. Campaigns, characters, settings, backups and a loaded DM pack live
;   in Lantern's user folder (%APPDATA%\Lantern: project.godot use_custom_user_dir) and are kept; it says so.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef AppVersionWin
  #define AppVersionWin "0.0.0.0"
#endif
#ifndef BuildDir
  #error Pass /DBuildDir=<the export folder holding Lantern.exe and Lantern.pck> (tools/release/build.ps1 does).
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

[Setup]
AppId={{0F9979EB-6121-404D-9213-1C9185DB11BA}
AppName=Lantern
AppVersion={#AppVersion}
AppVerName=Lantern {#AppVersion}
AppPublisher=Lantern
AppComments=A 3D virtual tabletop for D&D 5e. The DM's PC hosts; friends join with a code.
VersionInfoVersion={#AppVersionWin}
VersionInfoProductName=Lantern
VersionInfoDescription=Lantern installer
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\Lantern
DefaultGroupName=Lantern
DisableProgramGroupPage=yes
DisableDirPage=auto
UsePreviousAppDir=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename=Lantern_Setup_{#AppVersion}
#ifdef Span
; Over ~2 GB (full-resolution library assets): Setup can't hold it all, so the data goes into 2 GB slices
; next to it (Lantern_Setup_<version>-1.bin, -2.bin, ...). Keep them in the same folder as the .exe.
DiskSpanning=yes
; 2.0 GB, not "max" (2.1 GB): a GitHub release file must stay under 2 GiB, and the friends' download is one.
DiskSliceSize=2000000000
Compression=lzma2/fast
SolidCompression=no
#else
Compression=lzma2/max
SolidCompression=yes
#endif
LZMANumBlockThreads=4
WizardStyle=modern
UninstallDisplayName=Lantern
UninstallDisplayIcon={app}\Lantern.exe
CloseApplications=yes
RestartApplications=no
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
ConfirmUninstall=Remove Lantern from this PC?%n%nYour campaigns, characters, settings and backups are kept (in AppData\Roaming\Lantern), so reinstalling Lantern picks them up again.

[Tasks]
Name: "desktopicon"; Description: "Put a Lantern shortcut on the desktop"; GroupDescription: "Shortcuts:"; Flags: unchecked
Name: "firewall"; Description: "Allow Lantern through Windows Firewall (the DM needs this to host; Windows asks for administrator permission once)"; GroupDescription: "Hosting:"; Flags: unchecked

[Files]
Source: "{#BuildDir}\Lantern.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BuildDir}\Lantern.pck"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BuildDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "lantern_firewall.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\docs\guides\players_quickstart.md"; DestDir: "{app}"; DestName: "Quick start for players.txt"; Flags: ignoreversion
Source: "..\..\docs\guides\dm_quickstart.md"; DestDir: "{app}"; DestName: "Quick start for the DM.txt"; Flags: ignoreversion

[Icons]
Name: "{group}\Lantern"; Filename: "{app}\Lantern.exe"; WorkingDir: "{app}"
Name: "{group}\Quick start for players"; Filename: "{app}\Quick start for players.txt"
Name: "{group}\Quick start for the DM"; Filename: "{app}\Quick start for the DM.txt"
Name: "{group}\Uninstall Lantern"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Lantern"; Filename: "{app}\Lantern.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\Lantern.exe"; Description: "Start Lantern now"; Flags: nowait postinstall skipifsilent
Filename: "{app}\Quick start for players.txt"; Description: "Read the quick start"; Flags: postinstall shellexec skipifsilent unchecked

[Code]
const
  FirewallFallback = 'The Windows Firewall rule wasn''t added, and that''s fine: the first time you host, Windows asks whether Lantern may use the network. Tick both Private and Public, then click Allow.'
    + #13#10#13#10 + 'Or add it later: open the Lantern folder, right-click lantern_firewall.cmd and choose "Run as administrator".';

// Runs lantern_firewall.cmd elevated (Windows asks for permission). True when the rule was added.
function RunFirewallScript(const Args: String): Boolean;
var
  ResultCode: Integer;
begin
  Result := ShellExec('runas', ExpandConstant('{app}\lantern_firewall.cmd'), Args, ExpandConstant('{app}'),
    SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
end;

// Is there a firewall rule named "Lantern"? (Reading the rules needs no administrator rights.)
function FirewallRuleExists(): Boolean;
var
  ResultCode: Integer;
begin
  Result := Exec(ExpandConstant('{sys}\netsh.exe'), 'advfirewall firewall show rule name=Lantern', '',
    SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('firewall') then
  begin
    WizardForm.StatusLabel.Caption := 'Adding the Windows Firewall rule "Lantern" (Windows asks for permission)...';
    if not RunFirewallScript('') then
    begin
      Log('Firewall rule not added (permission refused or netsh failed).');
      if not WizardSilent() then
        MsgBox(FirewallFallback, mbInformation, MB_OK);
    end;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if (CurUninstallStep = usUninstall) and (not UninstallSilent()) and FirewallRuleExists() then
  begin
    if MsgBox('Also remove the Windows Firewall rule "Lantern"? Windows asks for administrator permission.',
      mbConfirmation, MB_YESNO) = IDYES then
      RunFirewallScript('remove');
  end;
  if (CurUninstallStep = usPostUninstall) and (not UninstallSilent()) then
    MsgBox('Lantern was removed.' + #13#10#13#10 + 'Your campaigns, characters, settings and backups are still in '
      + ExpandConstant('{userappdata}\Lantern') + '. Reinstall Lantern to use them again, or delete that folder to remove them for good.',
      mbInformation, MB_OK);
end;
