[Setup]
AppId=BanmakuPortable
AppName=Banmaku
AppVersion={#PackageVersion}
AppPublisher=Banmaku
DefaultDirName={src}\Banmaku
DisableDirPage=no
DisableProgramGroupPage=yes
DirExistsWarning=no
PrivilegesRequired=lowest
Uninstallable=no
CreateUninstallRegKey=no
UsePreviousAppDir=no
UsePreviousTasks=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=no
AppMutex=Local\BanmakuPortableRunning
SetupMutex=Local\BanmakuPortableSetup
OutputDir={#PackageOutputDir}
OutputBaseFilename=Banmaku-{#PackageVersion}-windows-x64-portable
SetupIconFile=..\windows\runner\resources\banmaku_icon.ico
Compression=lzma2/normal
SolidCompression=yes

[Languages]
Name: "zh"; MessagesFile: "compiler:Default.isl"

[Messages]
SetupAppTitle=Banmaku 便携安装包
SetupWindowTitle=Banmaku 便携安装包
ButtonBack=上一步
ButtonNext=下一步
ButtonInstall=解压
ButtonCancel=取消
ButtonFinish=完成
ButtonBrowse=浏览…
WizardSelectDir=选择安装位置
BrowseDialogTitle=选择安装位置
BrowseDialogLabel=请选择一个文件夹。
ButtonNewFolder=新建文件夹
SelectDirDesc=选择便携目录
SelectDirLabel3=程序和用户数据将保存在这个文件夹中。
SelectDirBrowseLabel=可以选择本机文件夹或 U 盘中的目录。
WizardSelectTasks=安装选项
SelectTasksDesc=选择要执行的附加任务
SelectTasksLabel2=桌面快捷方式和数据导入均为可选。
WizardReady=确认安装信息
ReadyLabel1=已准备好解压 Banmaku。
ReadyLabel2a=点击「解压」继续，或返回上一步检查设置。
ReadyLabel2b=点击「解压」继续。
ReadyMemoDir=便携目录
ReadyMemoTasks=附加任务
WizardPreparing=准备解压
PreparingDesc=正在检查目标目录。
WizardInstalling=正在解压
InstallingLabel=正在解压 Banmaku，请稍候。
FinishedHeadingLabel=Banmaku 已就绪
FinishedLabelNoIcons=可以从所选文件夹中的 app\Banmaku.exe 启动 Banmaku。
FinishedLabel=可以从所选文件夹中的 app\Banmaku.exe 启动 Banmaku。
ExitSetupTitle=退出安装
ExitSetupMessage=安装尚未完成。要退出吗？
SetupAppRunningError=Banmaku 正在运行。请关闭主窗口和播放器，然后继续安装。

[Tasks]
Name: "desktopicon"; Description: "为当前用户创建 Banmaku 桌面快捷方式"; Flags: unchecked
Name: "importlocal"; Description: "首次启动时复制已有观看记录、收藏、设置和下载"; Flags: unchecked

[Files]
Source: "{#PayloadDir}\*"; DestDir: "{code:GetStagingDirectory}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Run]
Filename: "{app}\app\Banmaku.exe"; WorkingDir: "{app}\app"; Description: "启动 Banmaku"; Flags: postinstall nowait skipifsilent

[Code]
type
  TNativeFindData = record
    Attributes: Cardinal;
    OtherFields: array[0..39] of Byte;
    FileName: array[0..259] of Char;
    AlternateName: array[0..13] of Char;
  end;
  TAclSizeInformation = record
    AceCount, AclBytesInUse, AclBytesFree: Cardinal;
  end;

var
  StagingDirectory: String;
  ActivationFailed: Boolean;

function GetNamedSecurityInfo(Name: String; ObjectType, SecurityInfo: Cardinal;
  Owner, Group, Dacl: Cardinal; var Sacl, Descriptor: Cardinal): Cardinal;
  external 'GetNamedSecurityInfoW@advapi32.dll stdcall';
function GetAclInformation(Acl: Cardinal; var Info: TAclSizeInformation;
  Length, InfoClass: Cardinal): Boolean;
  external 'GetAclInformation@advapi32.dll stdcall';
function GetAce(Acl, Index: Cardinal; var Ace: Cardinal): Boolean;
  external 'GetAce@advapi32.dll stdcall';
function IsValidSid(Sid: Cardinal): Boolean;
  external 'IsValidSid@advapi32.dll stdcall';
function GetSidSubAuthority(Sid, Index: Cardinal): Cardinal;
  external 'GetSidSubAuthority@advapi32.dll stdcall';
procedure ReadByte(var Value: Byte; Address, Length: Cardinal);
  external 'RtlMoveMemory@kernel32.dll stdcall';
procedure ReadCardinal(var Value: Cardinal; Address, Length: Cardinal);
  external 'RtlMoveMemory@kernel32.dll stdcall';
function LocalFree(Address: Cardinal): Cardinal;
  external 'LocalFree@kernel32.dll stdcall';
function NativeFindFirst(Name: String; var Data: TNativeFindData): Cardinal;
  external 'FindFirstFileW@kernel32.dll stdcall';
function NativeFindNext(Handle: Cardinal; var Data: TNativeFindData): Boolean;
  external 'FindNextFileW@kernel32.dll stdcall';
function NativeFindClose(Handle: Cardinal): Boolean;
  external 'FindClose@kernel32.dll stdcall';

{ Setup is a 32-bit process. Query only LABEL_SECURITY_INFORMATION, which
  requires READ_CONTROL rather than permission to write an integrity label.
  Windows treats an absent label as Medium. Unknown or Low labels fail closed. }
function HasMediumIntegrity(const Path: String): Boolean;
var
  Sacl, Descriptor, Ace, Index, Level, RidAddress: Cardinal;
  Info: TAclSizeInformation;
  AceType: Byte;
begin
  Result := False;
  Sacl := 0;
  Descriptor := 0;
  if GetNamedSecurityInfo(Path, 1, $10, 0, 0, 0, Sacl, Descriptor) <> 0 then Exit;
  try
    Result := True;
    if Sacl = 0 then Exit;
    if not GetAclInformation(Sacl, Info, SizeOf(Info), 2) then
    begin
      Result := False;
      Exit;
    end;
    for Index := 0 to Integer(Info.AceCount) - 1 do
    begin
      if not GetAce(Sacl, Index, Ace) then
      begin
        Result := False;
        Exit;
      end;
      ReadByte(AceType, Ace, 1);
      if AceType = $11 then
      begin
        if not IsValidSid(Ace + 8) then
        begin
          Result := False;
          Exit;
        end;
        RidAddress := GetSidSubAuthority(Ace + 8, 0);
        ReadCardinal(Level, RidAddress, 4);
        if Level < $2000 then
        begin
          Result := False;
          Exit;
        end;
      end;
    end;
  finally
    if Descriptor <> 0 then LocalFree(Descriptor);
  end;
end;

function ProgramTreeHasMediumIntegrity(const Directory: String): Boolean;
var
  Data: TNativeFindData;
  Handle, Attributes: Cardinal;
  Path, Name: String;
  Index: Integer;
begin
  Result := HasMediumIntegrity(Directory);
  if not Result then Exit;
  Handle := NativeFindFirst(Directory + '\*', Data);
  if Handle = $FFFFFFFF then
  begin
    { An empty, readable directory is acceptable; access/enumeration errors are not. }
    Result := DLLGetLastError = 2;
    Exit;
  end;
  try
    repeat
      { WIN32_FIND_DATAW: attributes at offset 0, UTF-16 filename at offset 44.
        Keep filename characters as UTF-16; older Inno Chr truncates to a byte. }
      Attributes := Data.Attributes;
      Name := '';
      for Index := 0 to 259 do
      begin
        if Data.FileName[Index] = #0 then Break;
        Name := Name + Data.FileName[Index];
      end;
      if (Name <> '.') and (Name <> '..') then
      begin
        Path := Directory + '\' + Name;
        if (Attributes and $400) <> 0 then Result := False
        else if (Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
          Result := ProgramTreeHasMediumIntegrity(Path)
        else Result := HasMediumIntegrity(Path);
        if not Result then Exit;
      end;
      if not NativeFindNext(Handle, Data) then
      begin
        Result := DLLGetLastError = 18; { ERROR_NO_MORE_FILES }
        Exit;
      end;
    until False;
  finally
    NativeFindClose(Handle);
  end;
end;

function GetCustomSetupExitCode: Integer;
begin
  if ActivationFailed then Result := 42 else Result := 0;
end;

function GetVolumePathName(
  FileName, VolumePathName: String; BufferLength: Cardinal): Boolean;
  external 'GetVolumePathNameW@kernel32.dll stdcall';

function GetVolumeInformation(VolumePathName: String; VolumeName: Integer;
  VolumeNameSize: Cardinal; SerialNumber, MaximumComponentLength, Flags: Integer;
  FileSystemName: String; FileSystemNameSize: Cardinal): Boolean;
  external 'GetVolumeInformationW@kernel32.dll stdcall';

function GetStagingDirectory(Param: String): String;
begin
  Result := StagingDirectory;
end;

function ExistingProgram(const Directory: String): String;
begin
  Result := Directory + '\Banmaku.exe';
  if not FileExists(Result) then
    Result := Directory + '\nova_play.exe';
end;

function IsBanmakuProgram(const Directory: String): Boolean;
begin
  Result := FileExists(Directory + '\portable.ini') and
    FileExists(ExistingProgram(Directory));
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo,
  MemoTypeInfo, MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  Root, ExistingDir, InstalledVersion: String;
begin
  Root := WizardDirValue;
  ExistingDir := Root + '\app';
  if not IsBanmakuProgram(ExistingDir) then
    ExistingDir := Root + '\app.previous';
  if IsBanmakuProgram(ExistingDir) then
  begin
    if not GetVersionNumbersString(ExistingProgram(ExistingDir), InstalledVersion) then
      InstalledVersion := '未知';
    Result := '升级 Banmaku' + NewLine +
      Space + '已安装版本 ' + InstalledVersion + NewLine +
      Space + 'UserData 中的观看记录、收藏、设置和下载会保留。' + NewLine;
  end
  else
    Result := '全新安装 Banmaku' + NewLine;
  Result := Result +
    Space + '目标版本 {#PackageVersion}' + NewLine +
    Space + '目标目录 ' + Root + NewLine;
  if MemoTasksInfo <> '' then
    Result := Result + NewLine + MemoTasksInfo;
end;

procedure NormalizeProgramIntegrity(const Directory: String);
var
  VolumePath, FileSystemName: String;
  ExitCode: Integer;
begin
  SetLength(VolumePath, 32768);
  SetLength(FileSystemName, 32);
  if not GetVolumePathName(Directory, VolumePath, Length(VolumePath)) or
     not GetVolumeInformation(VolumePath, 0, 0, 0, 0, 0,
       FileSystemName, Length(FileSystemName)) then
  begin
    Log('无法读取目标文件系统类型，跳过 NTFS 完整性标签设置。');
    Exit;
  end;
  { U 盘上的 FAT 和 exFAT 没有 NTFS 完整性标签。 }
  if Pos('NTFS' + #0, FileSystemName) <> 1 then Exit;

  if ProgramTreeHasMediumIntegrity(Directory) then
  begin
    Log('已确认程序目录无低完整性标签，无需修改权限。');
    Exit;
  end;

  if not Exec(ExpandConstant('{sys}\icacls.exe'),
     '"' + Directory + '" /setintegritylevel Medium /T /Q', '', SW_HIDE,
     ewWaitUntilTerminated, ExitCode) or (ExitCode <> 0) or
     not ProgramTreeHasMediumIntegrity(Directory) then
    RaiseException('无法设置新程序文件的 Windows 完整性标签。请选择可写目录后重试，或检查文件夹权限。');
end;

procedure InstallDesktopShortcut(const ProgramDirectory: String);
var
  ShortcutPath, ProgramPath, CreatedShortcut, ExistingTarget: String;
  Shell, ExistingShortcut: Variant;
begin
  ShortcutPath := ExpandConstant('{userdesktop}\Banmaku.lnk');
  ProgramPath := ProgramDirectory + '\Banmaku.exe';
  try
    if FileExists(ShortcutPath) then
    begin
      Shell := CreateOleObject('WScript.Shell');
      ExistingShortcut := Shell.CreateShortcut(ShortcutPath);
      ExistingTarget := ExistingShortcut.TargetPath;
      if CompareText(ExistingTarget, ProgramDirectory + '\nova_play.exe') = 0 then
      begin
        ExistingShortcut.TargetPath := ProgramPath;
        ExistingShortcut.WorkingDirectory := ProgramDirectory;
        ExistingShortcut.IconLocation := ProgramPath + ',0';
        ExistingShortcut.Save;
        Log('已更新旧版 Banmaku 桌面快捷方式：' + ShortcutPath);
      end
      else if (CompareText(ExistingTarget, ProgramPath) <> 0) and
        WizardIsTaskSelected('desktopicon') then
      begin
        SuppressibleMsgBox('桌面已有名为 Banmaku 的快捷方式，安装器已保留原快捷方式。可从安装目录启动当前版本。',
          mbInformation, MB_OK, IDOK);
      end;
      Exit;
    end;
    if not WizardIsTaskSelected('desktopicon') then Exit;
    CreatedShortcut := CreateShellLink(ShortcutPath, 'Banmaku', ProgramPath,
      '', ProgramDirectory, ProgramPath, 0, SW_SHOWNORMAL);
    Log('已创建桌面快捷方式：' + CreatedShortcut);
  except
    Log('处理桌面快捷方式失败：' + GetExceptionMessage);
    if WizardIsTaskSelected('desktopicon') then
      SuppressibleMsgBox('Banmaku 已解压。处理桌面快捷方式失败，可从安装目录启动。',
        mbInformation, MB_OK, IDOK);
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Root, Current, Previous, Candidate: String;
  Attempt: Integer;
begin
  Root := ExpandConstant('{app}');
  Current := Root + '\app';
  Previous := Root + '\app.previous';
  if (FileExists(Current) or (DirExists(Current) and not IsBanmakuProgram(Current))) or
     (FileExists(Previous) or (DirExists(Previous) and not IsBanmakuProgram(Previous))) then
  begin
    Result := '所选目录含有其他程序。请选择新的 Banmaku 文件夹。';
    Exit;
  end;
  if DirExists(Root + '\UserData') and not (DirExists(Current) or DirExists(Previous)) then
  begin
    Result := '所选目录中已有 UserData。请选择新的 Banmaku 文件夹。';
    Exit;
  end;
  if not ForceDirectories(Root) then
  begin
    Result := '无法创建目标目录。请选择有写权限的目录。';
    Exit;
  end;
  for Attempt := 1 to 8 do
  begin
    Candidate := Root + '\.banmaku-stage-' + IntToStr(Random(1000000000));
    if CreateDir(Candidate) then
    begin
      StagingDirectory := Candidate;
      Result := '';
      Exit;
    end;
  end;
  Result := '无法创建解压目录。请检查剩余磁盘空间和文件夹权限。';
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Root, Current, Previous, Data: String;
  BackedUp: Boolean;
begin
  if CurStep <> ssPostInstall then Exit;
  ActivationFailed := True;

  Root := ExpandConstant('{app}');
  Current := Root + '\app';
  Previous := Root + '\app.previous';
  Data := Root + '\UserData';

  if not (FileExists(StagingDirectory + '\Banmaku.exe') and
          FileExists(StagingDirectory + '\flutter_windows.dll') and
          FileExists(StagingDirectory + '\data\app.so') and
          SaveStringToFile(StagingDirectory + '\portable.ini', '[Banmaku]' + #13#10, False)) then
    RaiseException('解压的程序文件不完整，请重新下载安装包。原有程序仍可使用。');
  if CheckForMutexes('Local\BanmakuPortableRunning') then
    RaiseException('请关闭 Banmaku 和所有播放器窗口，再次运行安装包。');

  NormalizeProgramIntegrity(StagingDirectory);

  BackedUp := False;
  if DirExists(Current) then
  begin
    if DirExists(Previous) and not DelTree(Previous, True, True, True) then
      RaiseException('无法移除上一次升级的程序备份。现有程序仍可使用。');
    if not RenameFile(Current, Previous) then
      RaiseException('无法备份当前程序。请关闭 Banmaku 后再次运行安装包。');
    BackedUp := True;
  end;

  if not RenameFile(StagingDirectory, Current) then
  begin
    if BackedUp and not RenameFile(Previous, Current) then
      RaiseException('升级中断。可以启动上一版程序：' + ExistingProgram(Previous));
    RaiseException('无法启用新程序。请再次运行安装包重试。');
  end;
  StagingDirectory := '';

  if WizardIsTaskSelected('importlocal') and not FileExists(Data + '\shared_preferences.json') then
  begin
    if not (ForceDirectories(Data) and
            SaveStringToFile(Data + '\import-local-profile', '', False)) then
      SuppressibleMsgBox('Banmaku 已解压。无法设置旧数据导入任务。',
        mbInformation, MB_OK, IDOK);
  end;
  InstallDesktopShortcut(Current);
  ActivationFailed := False;
end;

procedure DeinitializeSetup;
begin
  if (StagingDirectory <> '') and DirExists(StagingDirectory) then
    DelTree(StagingDirectory, True, True, True);
end;
