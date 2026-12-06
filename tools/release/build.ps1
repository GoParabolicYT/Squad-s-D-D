<#
.SYNOPSIS
  Builds Lantern's Windows installer, and refuses to if the build would carry anything a player must not get.
.DESCRIPTION
  1. Copies the project into a private mirror (tools/dev/mirror_test.sh release_build --with=assets,world,showcase;
     it never copies campaign/), imports it there and runs the release tests in it.
  2. Removes world/reference/ (the DM's map art) and any campaign/ from the mirror, as a second guard behind
     the export filter.
  3. Exports the "Windows Desktop" preset (export_presets.cfg) into a staging folder outside the project. The
     exe's file and product version come from project.godot's application/config/version, the value
     AppInfo.version() shows in the game.
  4. Lists every file inside the exported Lantern.pck (tools/release/pck_check.gd + core/release/) and fails on
     campaign/, world/reference/, tests/, tools/, docs/, raw .fbx/.blend files, imported files whose source
     was left out, broken remaps, or Mixamo clips that didn't ship as imported animations.
  5. Compiles tools/installer/lantern.iss into <OutDir>\Lantern_Setup_<version>.exe. A game over ~2 GB gets
     2 GB slices next to it (Lantern_Setup_<version>-1.bin, ...), which ship together with the .exe.
  Before each big step it checks the disk has room, and stops with a plain message instead of filling it.
  Never run Godot on the shared project folder: everything here happens in the mirror.
  Afterwards, tools\release\smoke_install.ps1 installs the result into a temporary folder, boots it, checks
  the minis' clips and uninstalls it again.
.PARAMETER OutDir
  Where the installer goes. Default: Documents\Lantern Builds (outside the project).
.PARAMETER Godot
  The Godot 4.7.2 console exe. Default: $env:LANTERN_GODOT, else Desktop\Game Design\_Godot\ under your profile.
.PARAMETER Tests
  Tests run in the mirror before exporting: "test_release" (default), "all", or any filter text.
.PARAMETER SkipInstaller
  Stop after the leak check.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\release\build.ps1
#>
param(
  [string]$OutDir = "",
  [string]$Godot = $env:LANTERN_GODOT,
  [string]$Tests = "test_release",
  [switch]$SkipInstaller,
  # The private mirror's name (tools/dev/mirror_test.sh <name>): the 30-minute publish cycle uses its own,
  # "publish", so it never collides with a hand-run build in "release_build".
  [string]$MirrorName = "release_build",
  # Skip step 1 (mirror copy + tests): the caller (tools/release/publish_cycle.sh) just synced the mirror
  # named -MirrorName and ran its own gate tests in it.
  [switch]$NoTests
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$started = Get-Date

function Fail([string]$Text) {
  Write-Host "BUILD FAILED: $Text" -ForegroundColor Red
  exit 1
}

function Step([string]$Text) {
  Write-Host ""
  Write-Host "== $Text" -ForegroundColor Cyan
}

# Stops the build before it fills the disk (other people's work shares it): needs `Bytes` free where `Path` is.
function Need-Space([string]$Path, [double]$Bytes, [string]$What) {
  $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path)))
  if ($drive.AvailableFreeSpace -lt $Bytes) {
    Fail ("{0} needs about {1:N1} GB free on {2}, and only {3:N1} GB is free. Free some space (old mirrors in {4}, old builds) and run again." -f `
      $What, ($Bytes / 1GB), $drive.Name, ($drive.AvailableFreeSpace / 1GB), $mirrors)
  }
}

function Folder-Bytes([string]$Path) {
  if (-not (Test-Path $Path)) { return 0 }
  $sum = (Get-ChildItem $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
  if ($sum) { return [double]$sum } else { return 0 }
}

# Quotes one argument for Start-Process (Windows PowerShell 5.1 joins them with spaces as they are).
function Quote([string]$Arg) {
  if ($Arg -match '[\s"]') { return '"' + ($Arg -replace '"', '\"') + '"' }
  return $Arg
}

# Runs a program, shows its output, and returns @(exit code, all output). Output goes through files, so
# stderr lines never become PowerShell errors.
function Invoke-Tool([string]$Exe, [string[]]$ToolArgs, [string]$LogFile = "") {
  $out = New-TemporaryFile
  $err = New-TemporaryFile
  try {
    $p = Start-Process -FilePath $Exe -ArgumentList (($ToolArgs | ForEach-Object { Quote $_ }) -join " ") -NoNewWindow -Wait -PassThru `
      -RedirectStandardOutput $out.FullName -RedirectStandardError $err.FullName
    $text = (Get-Content $out.FullName -Raw) + "`n" + (Get-Content $err.FullName -Raw)
    if ($LogFile) { Set-Content -Path $LogFile -Value $text -Encoding utf8 }
    return @($p.ExitCode, $text)
  } finally {
    Remove-Item $out.FullName, $err.FullName -ErrorAction SilentlyContinue
  }
}

# ---------------------------------------------------------------------------------------------- tools
if (-not $Godot) {
  $Godot = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe"
}
if (-not (Test-Path $Godot)) { Fail "Godot 4.7.2 not found at $Godot. Set LANTERN_GODOT to Godot_v4.7.2-stable_win64_console.exe." }
$env:LANTERN_GODOT = $Godot

# Git Bash runs the mirror script. Not plain "bash": on Windows that can be WSL's.
$bash = $null
$git = Get-Command git -ErrorAction SilentlyContinue
$bashCandidates = @(
  $(if ($git) { Join-Path (Split-Path -Parent (Split-Path -Parent $git.Source)) "bin\bash.exe" }),
  (Join-Path $env:ProgramFiles "Git\bin\bash.exe"),
  (Join-Path $env:LOCALAPPDATA "Programs\Git\bin\bash.exe")
)
$bash = $bashCandidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $bash) { Fail "Git Bash (bash.exe from Git for Windows) wasn't found; the private mirror needs it." }

$iscc = @(
  (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
  (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
  (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $iscc -and -not $SkipInstaller) { Fail "Inno Setup 6 (ISCC.exe) wasn't found." }

# ---------------------------------------------------------------------------------------------- version
$projectText = Get-Content (Join-Path $root "project.godot") -Raw
$m = [regex]::Match($projectText, '(?m)^config/version="([^"]*)"')
if (-not $m.Success) { Fail "project.godot has no application/config/version." }
$version = $m.Groups[1].Value
if ($version -notmatch '^\d+(\.\d+){0,3}$') { Fail "The version '$version' in project.godot isn't plain numbers like 0.1.0." }
$parts = @($version.Split(".")); while ($parts.Count -lt 4) { $parts += "0" }
$winVersion = $parts -join "."

if (-not $OutDir) {
  $docs = [Environment]::GetFolderPath("MyDocuments")
  if (-not $docs) { $docs = Join-Path $env:USERPROFILE "Documents" }
  $OutDir = Join-Path $docs "Lantern Builds"
}
$OutDir = [IO.Path]::GetFullPath($OutDir)
if ($OutDir.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Fail "Choose an output folder outside the project: $OutDir" }

$mirrors = if ($env:LANTERN_MIRRORS) { $env:LANTERN_MIRRORS } else { Join-Path $env:TEMP "lantern_mirrors" }
$env:LANTERN_MIRRORS = $mirrors -replace '\\', '/'
$mirror = Join-Path $mirrors $MirrorName
$stageRoot = Join-Path $mirrors ($(if ($MirrorName -eq "release_build") { "release_stage" } else { "$($MirrorName)_stage" }))
$stage = Join-Path $stageRoot "Lantern"
Write-Host "Lantern $version (Windows file version $winVersion)"
Write-Host "Mirror: $mirror"

# ---------------------------------------------------------------------------------------------- 1. mirror + tests
Step "1/5 Private mirror and tests ($Tests)"
# The mirror holds a copy of assets/ and its imported versions. Full-resolution library textures (assets/hq/)
# grow when Godot compresses them for the GPU: a 4K JPEG of a few MB becomes a 21 MB BPTC texture, an 8K one
# about 85 MB. The estimate below allows for 8K.
if ($NoTests) {
  if (-not (Test-Path (Join-Path $mirror ".godot\imported"))) { Fail "-NoTests needs a synced, imported mirror at $mirror." }
  Write-Host "Skipped: the caller synced $mirror and ran its gate tests."
} else {
if (-not (Test-Path (Join-Path $mirror ".godot\imported"))) {
  $hqBytes = Folder-Bytes (Join-Path $root "assets\hq")
  $otherBytes = (Folder-Bytes (Join-Path $root "assets")) - $hqBytes
  Need-Space $mirrors ($hqBytes * 12 + $otherBytes * 3 + 2GB) "A fresh mirror"
}
$mirrorArgs = @("$($root -replace '\\', '/')/tools/dev/mirror_test.sh", $MirrorName, "--with=assets,world,showcase")
if ($Tests -and $Tests -ne "all") { $mirrorArgs += "--filter=$Tests" }
$p = Start-Process -FilePath $bash -ArgumentList (($mirrorArgs | ForEach-Object { Quote $_ }) -join " ") -NoNewWindow -Wait -PassThru
if ($p.ExitCode -ne 0) { Fail "the tests in the mirror failed (exit $($p.ExitCode)); see above." }
}

# ---------------------------------------------------------------------------------------------- 2. second guard
Step "2/5 Private folders out of the mirror"
foreach ($private in @("campaign", "world\reference")) {
  $dir = Join-Path $mirror $private
  if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
  if (Test-Path $dir) { Fail "couldn't remove $private from the mirror." }
}
Write-Host "campaign/ and world/reference/ are not in the mirror."
$presets = Join-Path $mirror "export_presets.cfg"
if (-not (Test-Path $presets)) { Fail "export_presets.cfg is missing from the mirror." }
$cfg = Get-Content $presets -Raw
$cfg = $cfg -replace 'application/file_version="[^"]*"', "application/file_version=`"$winVersion`""
$cfg = $cfg -replace 'application/product_version="[^"]*"', "application/product_version=`"$winVersion`""
[IO.File]::WriteAllText($presets, $cfg, (New-Object Text.UTF8Encoding($false)))

# ---------------------------------------------------------------------------------------------- 3. export
Step "3/5 Export (Windows Desktop, release template)"
if (Test-Path $stageRoot) { Remove-Item -Recurse -Force $stageRoot }
# The pack is about the size of the mirror's imported files plus the data; the installer about as big again.
$packGuess = (Folder-Bytes (Join-Path $mirror ".godot\imported")) + 600MB
Write-Host ("Expected game size: about {0:N1} GB" -f ($packGuess / 1GB))
Need-Space $mirrors (2 * $packGuess + 2GB) "The export and the installer together"
New-Item -ItemType Directory -Force $stage | Out-Null
$exportLog = Join-Path $stageRoot "export.log"
$export = Invoke-Tool $Godot @("--headless", "--path", $mirror, "--export-release", "Windows Desktop", (Join-Path $stage "Lantern.exe")) $exportLog
$exportErrors = @(($export[1] -split "`n") | Where-Object { $_ -match '^\s*(ERROR|SCRIPT ERROR):' })
if ($export[0] -ne 0 -or -not (Test-Path (Join-Path $stage "Lantern.exe")) -or -not (Test-Path (Join-Path $stage "Lantern.pck"))) {
  Write-Host $export[1]
  Fail "the export didn't finish (exit $($export[0])). Log: $exportLog"
}
if ($exportErrors.Count -gt 0) {
  $exportErrors | Select-Object -First 20 | ForEach-Object { Write-Host $_ -ForegroundColor Yellow }
  Fail "the export logged $($exportErrors.Count) error(s). Log: $exportLog"
}
Get-ChildItem $stage | ForEach-Object { Write-Host ("  {0,-24} {1,10:N1} MB" -f $_.Name, ($_.Length / 1MB)) }

# ---------------------------------------------------------------------------------------------- 4. leak check
Step "4/5 Leak check: every file in Lantern.pck"
$listFile = Join-Path $stageRoot "pck_files.txt"
$check = Invoke-Tool $Godot @("--headless", "--path", $mirror, "--script", "res://tools/release/pck_check.gd", "--",
  "--pck=$(Join-Path $stage 'Lantern.pck')", "--require-dir=res://showcase/mixamo_local/", "--require-tree=res://assets/hq/", "--list=$listFile")
$checkLines = @(($check[1] -split "`n") | Where-Object { $_ -match '^(Pack:|  |PCK CHECK:)' })
$checkLines | ForEach-Object { Write-Host $_ }
$verdict = [regex]::Match($check[1], 'PCK CHECK: PASS files=(\d+) forbidden=0 required=(\d+)')
if ($check[0] -ne 0 -or -not $verdict.Success) { Fail "the leak check didn't pass. Nothing was packaged." }
$pckFiles = [int]$verdict.Groups[1].Value
# The stage folder itself: only the game's own files.
$extra = @(Get-ChildItem $stage -File | Where-Object { $_.Name -notmatch '^(Lantern\.exe|Lantern\.pck|[^\\/]+\.dll)$' })
if ($extra.Count -gt 0) { Fail "unexpected files next to the game: $($extra.Name -join ', ')" }
Write-Host "Leak check passed: $pckFiles files, none forbidden." -ForegroundColor Green

if ($SkipInstaller) {
  Write-Host "Stopped before the installer (-SkipInstaller). Export: $stage"
  exit 0
}

# ---------------------------------------------------------------------------------------------- 5. installer
Step "5/5 Installer (Inno Setup)"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$stageBytes = (Get-ChildItem $stage -File | Measure-Object -Property Length -Sum).Sum
Need-Space $OutDir ($stageBytes + 1GB) "the installer"
Get-ChildItem $OutDir -Filter "Lantern_Setup_$version*" -ErrorAction SilentlyContinue | Remove-Item -Force
$iss = Join-Path $root "tools\installer\lantern.iss"
$isccArgs = @("/Q", "/DAppVersion=$version", "/DAppVersionWin=$winVersion", "/DBuildDir=$stage", "/DOutputDir=$OutDir")
if ($stageBytes -gt 1900MB) {
  $isccArgs += "/DSpan=1"  # Setup can't hold more than ~2 GB: the data goes into slices next to it
  Write-Host ("The game is {0:N1} GB, so the installer comes with 2 GB slices (Lantern_Setup_{1}-1.bin, ...): ship them together." -f ($stageBytes / 1GB), $version) -ForegroundColor Yellow
}
$setup = Invoke-Tool $iscc ($isccArgs + $iss) (Join-Path $stageRoot "iscc.log")
$installer = Join-Path $OutDir "Lantern_Setup_$version.exe"
if ($setup[0] -ne 0 -or -not (Test-Path $installer)) {
  Write-Host $setup[1]
  Fail "Inno Setup couldn't build the installer (exit $($setup[0]))."
}
$outputs = @(Get-ChildItem $OutDir -Filter "Lantern_Setup_$version*")
$size = ($outputs | Measure-Object -Property Length -Sum).Sum
$minutes = [math]::Round(((Get-Date) - $started).TotalMinutes, 1)
Write-Host ""
Write-Host "Installer: $installer" -ForegroundColor Green
if ($outputs.Count -gt 1) { Write-Host ("  with {0} slice file(s): {1}" -f ($outputs.Count - 1), (($outputs | Where-Object { $_.Extension -eq ".bin" }).Name -join ", ")) -ForegroundColor Green }
Write-Host ("Size: {0:N1} MB | Pack: {1} files, leak check passed | {2} min" -f ($size / 1MB), $pckFiles, $minutes) -ForegroundColor Green
exit 0
