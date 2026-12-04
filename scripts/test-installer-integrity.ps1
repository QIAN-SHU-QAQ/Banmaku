param([string]$IsccPath = '')
$ErrorActionPreference = 'Stop'
if (-not $IsccPath) {
    $compiler = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($compiler) { $IsccPath = $compiler.Source }
    else { $IsccPath = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe' }
}
if (-not (Test-Path -LiteralPath $IsccPath)) { throw 'Inno Setup 6 compiler is required.' }
$testRoot = Join-Path $env:TEMP ('banmaku-integrity-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
$tree = Join-Path $testRoot 'files'
New-Item -ItemType Directory -Path $tree | Out-Null
$safeTree = Join-Path $tree '中文 目录'
New-Item -ItemType Directory -Path $safeTree | Out-Null
Set-Content -LiteralPath (Join-Path $safeTree '中文 文件.txt') -Value 'readable medium tree'
foreach ($name in @('unlabeled', 'medium', 'low')) {
    Set-Content -LiteralPath (Join-Path $tree $name) -Value 'installer integrity fixture'
}
foreach ($pair in @(@('medium','Medium'), @('low','Low'))) {
    & icacls (Join-Path $tree $pair[0]) /setintegritylevel $pair[1] | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not prepare $($pair[0]) fixture." }
}
$blockedTree = Join-Path $tree 'cannot-list'
New-Item -ItemType Directory -Path $blockedTree | Out-Null
Set-Content -LiteralPath (Join-Path $blockedTree 'child') -Value 'unreadable subtree fixture'
$testUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
& icacls $blockedTree /deny ($testUser + ':(RD)') | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare directory enumeration failure fixture.' }
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'banmaku-portable.iss') -Raw
$start = $source.IndexOf('[Code]') + '[Code]'.Length
$end = $source.IndexOf('function GetVolumePathName(')
if ($start -lt 6 -or $end -le $start) { throw 'Installer integrity functions were not located.' }
$code = $source.Substring($start, $end - $start)
$escapedTree = $tree.Replace("'", "''")
$harness = @'
[Setup]
AppName=Banmaku integrity regression
AppVersion=1.0
DefaultDirName={tmp}\BanmakuIntegrityTest
PrivilegesRequired=lowest
Uninstallable=no
CreateUninstallRegKey=no
OutputBaseFilename=integrity-test
[Code]
'@ + $code + @'
function InitializeSetup: Boolean;
begin
  Result := False;
  if not HasMediumIntegrity('__TREE__\unlabeled') then Exit;
  if not HasMediumIntegrity('__TREE__\medium') then Exit;
  if not ProgramTreeHasMediumIntegrity('__TREE__\中文 目录') then Exit;
  if HasMediumIntegrity('__TREE__\low') then Exit;
  if HasMediumIntegrity('__TREE__\missing') then Exit;
  if not HasMediumIntegrity('__TREE__\cannot-list') then Exit;
  if ProgramTreeHasMediumIntegrity('__TREE__\cannot-list') then Exit;
  if ProgramTreeHasMediumIntegrity('__TREE__') then Exit;
  ActivationFailed := True;
  if GetCustomSetupExitCode <> 42 then Exit;
  ActivationFailed := False;
  if GetCustomSetupExitCode <> 0 then Exit;
  Log('BANMAKU-INTEGRITY-REGRESSION-PASSED');
end;
'@
$harness = $harness.Replace('__TREE__', $escapedTree)
$scriptPath = Join-Path $testRoot 'integrity-test.iss'
$harness | Set-Content -LiteralPath $scriptPath -Encoding utf8
$logPath = Join-Path $testRoot 'test.log'
try {
    & $IsccPath ('/O' + $testRoot) $scriptPath | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Integrity harness compilation failed: $testRoot" }
    $process = Start-Process -FilePath (Join-Path $testRoot 'integrity-test.exe') -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES',('/LOG="' + $logPath + '"')) -WindowStyle Hidden -Wait -PassThru
} finally {
    & icacls $blockedTree /remove:d $testUser | Out-Null
}
if (-not ((Get-Content -LiteralPath $logPath -Raw).Contains('BANMAKU-INTEGRITY-REGRESSION-PASSED'))) {
    throw "Integrity regression failed (exit $($process.ExitCode)): $logPath"
}
Write-Output "PASS: unlabeled/Medium and Unicode paths accepted; Low, missing path, unlistable directory and mixed tree rejected; activation exit codes checked. Log: $logPath"
