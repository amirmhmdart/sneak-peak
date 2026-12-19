#define ProductName "Sneak Peak"
#define ProductVersion "0.4.1"

[Setup]
AppId={{63DAE199-2207-47C1-9A8B-F440EA760C26}
AppName={#ProductName}
AppVersion={#ProductVersion}
AppPublisher=Sneak Peak
AppSupportURL=https://github.com/amirmhmdart/sneak-peak/issues
AppUpdatesURL=https://github.com/amirmhmdart/sneak-peak/releases
DefaultDirName={localappdata}\Programs\Sneak Peak
DisableDirPage=no
DisableProgramGroupPage=yes
DefaultGroupName=Sneak Peak
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.22000
UninstallDisplayName=Sneak Peak
UninstallDisplayIcon={app}\SneakPeak.exe
SetupIconFile=..\release\installed-app\SneakPeak.ico
OutputDir=..\release
OutputBaseFilename=SneakPeak-Setup-{#ProductVersion}
WizardStyle=modern dynamic
Compression=lzma2
SolidCompression=yes
ChangesAssociations=yes
CloseApplications=no
RestartApplications=no

[Tasks]
Name: "explorer"; Description: "Show PSD, PSB, PDF and compatible AI thumbnails in File Explorer"
Name: "desktop"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "..\release\installed-app\SneakPeak.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\release\installed-app\SneakPeak.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\release\installed-app\SneakPeakWindow.xaml"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\release\installed-app\*.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\release\installed-app\PsdComposite.cs"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\release\installed-app\ExplorerPreview.png"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\release\installed-app\shell\v10\SneakPeekNativeOverlay-0.4.1.dll"; DestDir: "{app}\shell\v10"; Flags: ignoreversion; Check: ProviderNeedsRepair

[Icons]
Name: "{autoprograms}\Sneak Peak"; Filename: "{app}\SneakPeak.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\Sneak Peak"; Filename: "{app}\SneakPeak.exe"; WorkingDir: "{app}"; Tasks: desktop

[Run]
Filename: "{app}\SneakPeak.exe"; Parameters: "--enable-explorer"; Tasks: explorer; Flags: waituntilterminated
Filename: "{app}\SneakPeak.exe"; Description: "Launch Sneak Peak"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{app}\SneakPeak.exe"; Parameters: "--disable-explorer"; Flags: waituntilterminated; RunOnceId: "RemoveExplorerIntegration"

[Code]
const
  InstalledKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{63DAE199-2207-47C1-9A8B-F440EA760C26}_is1';
  StartupKey = 'Software\Microsoft\Windows\CurrentVersion\Run';

var
  MaintenancePage: TInputOptionWizardPage;
  InstalledDir, InstalledVersion, UninstallProgram: String;
  LeavingForUninstall, ResetRequested: Boolean;

function ProviderNeedsRepair: Boolean;
var
  Provider: String;
begin
  Provider := ExpandConstant('{app}\shell\v10\SneakPeekNativeOverlay-0.4.1.dll');
  Result := True;
  if FileExists(Provider) then
  begin
    try
      Result := CompareText(GetSHA256OfFile(Provider), '{#ProviderHash}') <> 0;
    except
      Log('Could not verify the existing thumbnail provider.');
    end;
  end;
end;

procedure InitializeWizard;
var
  Entry: String;
begin
  if not RegQueryStringValue(HKCU, InstalledKey, 'InstallLocation', InstalledDir) then
    Exit;
  InstalledDir := RemoveBackslashUnlessRoot(InstalledDir);
  if (InstalledDir = '') or not DirExists(InstalledDir) then
    Exit;
  if not RegQueryStringValue(HKCU, InstalledKey, 'DisplayVersion', InstalledVersion) then
    InstalledVersion := 'unknown version';
  if RegQueryStringValue(HKCU, InstalledKey, 'UninstallString', Entry) then
  begin
    Entry := RemoveQuotes(Entry);
    if (CompareText(ExtractFileDir(Entry), InstalledDir) = 0) and
       (Pos('unins', Lowercase(ExtractFileName(Entry))) = 1) and
       (CompareText(ExtractFileExt(Entry), '.exe') = 0) and FileExists(Entry) then
      UninstallProgram := Entry;
  end;
  MaintenancePage := CreateInputOptionPage(wpWelcome, 'Manage Sneak Peak',
    'Installed version: ' + InstalledVersion, 'Choose an action for the installed copy.', True, False);
  MaintenancePage.Add('Update or reinstall and keep my settings');
  MaintenancePage.Add('Repair the application and Explorer integration');
  MaintenancePage.Add('Reset preferences and reinstall');
  if UninstallProgram <> '' then
    MaintenancePage.Add('Uninstall the installed copy');
  MaintenancePage.SelectedValueIndex := 0;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (MaintenancePage <> nil) and (PageID = wpSelectDir) and not WizardSilent;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  ResultCode: Integer;
begin
  Result := True;
  if (MaintenancePage = nil) or (CurPageID <> MaintenancePage.ID) or WizardSilent then
    Exit;
  ResetRequested := MaintenancePage.SelectedValueIndex = 2;
  WizardForm.DirEdit.Text := InstalledDir;
  if MaintenancePage.SelectedValueIndex = 1 then
    WizardSelectTasks('explorer');
  if MaintenancePage.SelectedValueIndex = 3 then
  begin
    Result := False;
    if FindWindowByWindowName('Sneak Peak') <> 0 then
      MsgBox('Close Sneak Peak, then choose Uninstall again.', mbInformation, MB_OK)
    else if Exec(UninstallProgram, '', InstalledDir, SW_SHOW, ewNoWait, ResultCode) then
    begin
      LeavingForUninstall := True;
      WizardForm.Close;
    end
    else
      MsgBox('Could not open the uninstaller: ' + SysErrorMessage(ResultCode), mbError, MB_OK);
  end;
end;

procedure CancelButtonClick(CurPageID: Integer; var Cancel, Confirm: Boolean);
begin
  if LeavingForUninstall then
    Confirm := False;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if (MaintenancePage <> nil) and (FindWindowByWindowName('Sneak Peak') <> 0) then
    Result := 'Sneak Peak is still open. Close its window, then click Next to retry.';
end;

procedure RemoveStartupEntry;
var
  Command: String;
begin
  if RegQueryStringValue(HKCU, StartupKey, 'Sneak Peak', Command) and
     (CompareText(Command, '"' + ExpandConstant('{app}\SneakPeak.exe') + '" --startup') = 0) then
    RegDeleteValue(HKCU, StartupKey, 'Sneak Peak');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and ResetRequested then
  begin
    DeleteFile(ExpandConstant('{localappdata}\Sneak Peak\preferences.json'));
    DeleteFile(ExpandConstant('{localappdata}\Sneak Peak\last-folder.txt'));
    RemoveStartupEntry;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RemoveStartupEntry;
end;
