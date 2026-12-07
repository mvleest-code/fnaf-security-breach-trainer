; Installer voor de FNAF Security Breach trainer.
; Bouwen: .\scripts\build.ps1  (zet UE4SS + ModMenu klaar in build\stage en roept ISCC aan)

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef Stage
  #define Stage "..\build\stage"
#endif

#define AppName "FNAF Security Breach Trainer"
#define GameExe "fnaf9\Binaries\Win64\fnaf9-Win64-Shipping.exe"
#define Win64 "{app}\fnaf9\Binaries\Win64"
#define ModDir "{app}\fnaf9\Binaries\Win64\ue4ss\Mods\FnafSBTrainer"

[Setup]
AppId={{A48C2753-F158-40B1-8F0E-4BB698D12EF8}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=mvleest-code
AppPublisherURL=https://github.com/mvleest-code/fnaf-security-breach-trainer
AppSupportURL=https://github.com/mvleest-code/fnaf-security-breach-trainer/issues
VersionInfoVersion={#AppVersion}
DefaultDirName={code:GetDefaultGameDir}
AppendDefaultDirName=no
DirExistsWarning=no
UsePreviousAppDir=yes
DisableProgramGroupPage=yes
UninstallFilesDir={#Win64}\ue4ss\FnafSBTrainer-uninstall
UninstallDisplayName={#AppName}
OutputBaseFilename=FnafSBTrainer-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
; Voor games buiten Program Files: setup.exe /CURRENTUSER installeert zonder adminrechten.
PrivilegesRequiredOverridesAllowed=commandline
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
ShowLanguageDialog=auto

[Languages]
Name: "nl"; MessagesFile: "compiler:Languages\Dutch.isl"; InfoBeforeFile: "info-nl.txt"
Name: "en"; MessagesFile: "compiler:Default.isl"; InfoBeforeFile: "info-en.txt"

[CustomMessages]
nl.SelectGameDir=Kies de installatiemap van Five Nights at Freddy's: Security Breach (de map "Quarters" in je Steam-bibliotheek). De installer heeft hem automatisch gezocht.
en.SelectGameDir=Select the Five Nights at Freddy's: Security Breach install folder (the "Quarters" folder in your Steam library). The installer tried to find it automatically.
nl.NotGameDir=In deze map staat FNAF Security Breach niet.%n%nKies de map "Quarters" (daarin staat fnaf9\Binaries\Win64\fnaf9-Win64-Shipping.exe).%n%nTip: Steam > rechtsklik op de game > Beheren > Lokale bestanden doorbladeren.
en.NotGameDir=FNAF Security Breach was not found in this folder.%n%nSelect the "Quarters" folder (it contains fnaf9\Binaries\Win64\fnaf9-Win64-Shipping.exe).%n%nTip: Steam > right-click the game > Manage > Browse local files.
nl.Done=Start de game via Steam, laad een save en druk op Insert om het menu te openen.
en.Done=Start the game from Steam, load a save and press Insert to open the menu.

[InstallDelete]
; Oude trainerscripts opruimen bij een update (instellingen in %LOCALAPPDATA% blijven bewaard).
Type: filesandordirs; Name: "{#ModDir}\Scripts"

[Files]
; UE4SS v4.0.0 en ModMenu v1.4.0 (beide MIT). Stonden ze er al voordat deze installer
; ze plaatste (een andere mod gebruikt ze), dan laat de uninstaller ze staan.
#define Ue4ssFiles 'Source: "' + Stage + '\ue4ss\*"; DestDir: "' + Win64 + '"; Excludes: "\ue4ss\UE4SS-settings.ini,\ue4ss\Mods\mods.txt"; Flags: recursesubdirs createallsubdirs ignoreversion'
#define Ue4ssSettings 'Source: "' + Stage + '\ue4ss\ue4ss\UE4SS-settings.ini"; DestDir: "' + Win64 + '\ue4ss"; Flags: onlyifdoesntexist'
#define Ue4ssModList 'Source: "' + Stage + '\ue4ss\ue4ss\Mods\mods.txt"; DestDir: "' + Win64 + '\ue4ss\Mods"; Flags: onlyifdoesntexist'
#define ModMenuFiles 'Source: "' + Stage + '\modmenu\shared\*"; DestDir: "' + Win64 + '\ue4ss\Mods\shared"; Flags: recursesubdirs createallsubdirs ignoreversion'
{#Ue4ssFiles}; Check: not Ue4ssForeign
{#Ue4ssFiles} uninsneveruninstall; Check: Ue4ssForeign
; Bestaande UE4SS-instellingen en modlijst van de speler nooit overschrijven.
{#Ue4ssSettings}; Check: not Ue4ssForeign
{#Ue4ssSettings} uninsneveruninstall; Check: Ue4ssForeign
{#Ue4ssModList}; Check: not Ue4ssForeign
{#Ue4ssModList} uninsneveruninstall; Check: Ue4ssForeign
{#ModMenuFiles}; Check: not ModMenuForeign
{#ModMenuFiles} uninsneveruninstall; Check: ModMenuForeign
; De trainer zelf
Source: "{#Stage}\trainer\FnafSBTrainer\*"; DestDir: "{#ModDir}"; Flags: recursesubdirs createallsubdirs ignoreversion
; Modelpakket (MP5, mondingsvuur, schotgeluid, iconen) als pak-mod van de game
Source: "{#Stage}\paks\FnafSBTrainer_P.pak"; DestDir: "{app}\fnaf9\Content\Paks\~mods"; Flags: ignoreversion

[UninstallDelete]
Type: files; Name: "{#Win64}\ue4ss\FnafSBTrainer-uninstall\owns-*.txt"

[Code]
var
  Ue4ssForeignFlag, ModMenuForeignFlag: Boolean;

function Win64Dir(): String;
begin
  Result := ExpandConstant('{app}\fnaf9\Binaries\Win64');
end;

function MarkerFile(Name: String): String;
begin
  Result := Win64Dir() + '\ue4ss\FnafSBTrainer-uninstall\owns-' + Name + '.txt';
end;

function Ue4ssForeign(): Boolean;
begin
  Result := Ue4ssForeignFlag;
end;

function ModMenuForeign(): Boolean;
begin
  Result := ModMenuForeignFlag;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
  begin
    { Al aanwezig en niet door een eerdere versie van deze installer geplaatst? }
    Ue4ssForeignFlag := FileExists(Win64Dir() + '\ue4ss\UE4SS.dll') and not FileExists(MarkerFile('ue4ss'));
    ModMenuForeignFlag := FileExists(Win64Dir() + '\ue4ss\Mods\shared\ModMenu\ModMenu.lua') and not FileExists(MarkerFile('modmenu'));
  end;
  if CurStep = ssPostInstall then
  begin
    if not Ue4ssForeignFlag then SaveStringToFile(MarkerFile('ue4ss'), 'UE4SS is door deze installer geplaatst.', False);
    if not ModMenuForeignFlag then SaveStringToFile(MarkerFile('modmenu'), 'ModMenu is door deze installer geplaatst.', False);
  end;
end;

function IsGameDir(Dir: String): Boolean;
begin
  Result := (Dir <> '') and FileExists(AddBackslash(Dir) + '{#GameExe}');
end;

function SteamRoot(): String;
begin
  Result := '';
  if not RegQueryStringValue(HKCU, 'Software\Valve\Steam', 'SteamPath', Result) then
    if not RegQueryStringValue(HKLM, 'SOFTWARE\WOW6432Node\Valve\Steam', 'InstallPath', Result) then
      Result := '';
  StringChangeEx(Result, '/', '\', True);
end;

function FindGameDir(): String;
var
  Root, Line, Lib: String;
  Lines: TArrayOfString;
  I, P: Integer;
begin
  Result := '';
  Root := SteamRoot();
  if Root = '' then Exit;

  if IsGameDir(AddBackslash(Root) + 'steamapps\common\Quarters') then
  begin
    Result := AddBackslash(Root) + 'steamapps\common\Quarters';
    Exit;
  end;

  if not LoadStringsFromFile(AddBackslash(Root) + 'steamapps\libraryfolders.vdf', Lines) then Exit;
  for I := 0 to GetArrayLength(Lines) - 1 do
  begin
    Line := Trim(Lines[I]);
    P := Pos('"path"', Line);
    if P = 1 then
    begin
      Lib := Trim(Copy(Line, 7, Length(Line)));
      if (Length(Lib) > 2) and (Lib[1] = '"') then
      begin
        Lib := Copy(Lib, 2, Length(Lib) - 2);
        StringChangeEx(Lib, '\\', '\', True);
        Lib := AddBackslash(Lib) + 'steamapps\common\Quarters';
        if IsGameDir(Lib) then
        begin
          Result := Lib;
          Exit;
        end;
      end;
    end;
  end;
end;

function GetDefaultGameDir(Param: String): String;
begin
  Result := FindGameDir();
  if Result = '' then
    Result := ExpandConstant('{commonpf32}\Steam\steamapps\common\Quarters');
end;

procedure InitializeWizard();
begin
  WizardForm.SelectDirLabel.Caption := CustomMessage('SelectGameDir');
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = wpSelectDir) and not IsGameDir(WizardDirValue()) then
  begin
    MsgBox(CustomMessage('NotGameDir'), mbError, MB_OK);
    Result := False;
  end;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpFinished then
    WizardForm.FinishedLabel.Caption := WizardForm.FinishedLabel.Caption + #13#10#13#10 + CustomMessage('Done');
end;
