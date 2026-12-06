<#
.SYNOPSIS
  Proves a built installer works: installs it silently into a temporary folder, boots the installed game
  headless to the main menu, checks a table scene uses the imported walk/run clips, then uninstalls it and
  checks the user's data was kept.
.DESCRIPTION
  The game runs with "-- --profile=smoke_install", so Lantern's own files go to a throw-away profile
  (%APPDATA%\Lantern\profiles\smoke_install), which is removed at the end once it has been seen to survive the
  uninstall. Refuses to run when Lantern is already installed for this user, so a real install is never touched.
.PARAMETER Installer
  The Lantern_Setup_<version>.exe to test. Default: the newest one in Documents\Lantern Builds.
.PARAMETER Frames
  Frames the game runs before quitting (--quit-after). Default 300.
.PARAMETER DmPack
  Optional .lanterndm file: the installed game loads it into a throw-away profile (as the DM's "Load DM
  campaign pack…" does) and every model in it must load and have visible meshes (tools/release/dm_pack_probe.gd).
  Counts only are printed; the profile is deleted afterwards.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\release\smoke_install.ps1
#>
param(
  [string]$Installer = "",
  [int]$Frames = 300,
  [string]$Godot = $env:LANTERN_GODOT,
  [string]$DmPack = ""
)
$ErrorActionPreference = "Stop"
if (-not $Godot) { $Godot = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe" }
$appId = "{0F9979EB-6121-404D-9213-1C9185DB11BA}_is1"  # tools/installer/lantern.iss AppId
$uninstallKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$appId"
$profileName = "smoke_install"
$profileDir = Join-Path $env:APPDATA "Lantern\profiles\$profileName"
$problems = New-Object System.Collections.Generic.List[string]

function Fail([string]$Text) {
  Write-Host "SMOKE TEST FAILED: $Text" -ForegroundColor Red
  exit 1
}

# Runs a program with its output captured through files; returns @(exit code, output).
function Invoke-Captured([string]$Exe, [string]$ArgLine, [int]$TimeoutSec = 300) {
  $out = New-TemporaryFile
  $err = New-TemporaryFile
  try {
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru `
      -RedirectStandardOutput $out.FullName -RedirectStandardError $err.FullName
    $null = $p.Handle  # Windows PowerShell 5.1 only keeps the exit code if the handle was read while it ran
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
      $p.Kill()
      return @(-1, "(timed out after $TimeoutSec s)")
    }
    return @($p.ExitCode, ((Get-Content $out.FullName -Raw) + "`n" + (Get-Content $err.FullName -Raw)))
  } finally {
    Remove-Item $out.FullName, $err.FullName -ErrorAction SilentlyContinue
  }
}

if (-not $Installer) {
  $docs = [Environment]::GetFolderPath("MyDocuments")
  $Installer = Get-ChildItem (Join-Path $docs "Lantern Builds") -Filter "Lantern_Setup_*.exe" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Installer -or -not (Test-Path $Installer)) { Fail "no installer found; run tools\release\build.ps1 first." }
if (-not (Test-Path $Godot)) { Fail "Godot 4.7.2 not found at $Godot (needed to open the table demo from the installed pack). Set LANTERN_GODOT." }
if (Test-Path $uninstallKey) { Fail "Lantern is already installed for this user; uninstall it first (this test never touches a real install)." }

# A big game comes with slice files next to the exe (Lantern_Setup_<version>-1.bin, ...): count them too.
$slices = @(Get-ChildItem (Split-Path -Parent $Installer) -Filter "$([IO.Path]::GetFileNameWithoutExtension($Installer))-*.bin" -ErrorAction SilentlyContinue)
$size = (Get-Item $Installer).Length + ($slices | Measure-Object -Property Length -Sum).Sum
Write-Host ("Installer: {0} with {1} slice file(s) ({2:N1} MB in all)" -f $Installer, $slices.Count, ($size / 1MB))
$work = Join-Path $env:TEMP "lantern_smoke_install"
$dir = Join-Path $work "Lantern"
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work | Out-Null

# ---------------------------------------------------------------------------------------------- install
$log = Join-Path $work "install.log"
$p = Start-Process -FilePath $Installer -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /TASKS=`"`" /DIR=`"$dir`" /LOG=`"$log`"" -Wait -PassThru
if ($p.ExitCode -ne 0) { Fail "the installer exited with $($p.ExitCode) (log: $log)." }
foreach ($f in @("Lantern.exe", "Lantern.pck", "unins000.exe", "lantern_firewall.cmd", "Quick start for players.txt", "Quick start for the DM.txt")) {
  if (-not (Test-Path (Join-Path $dir $f))) { $problems.Add("installed folder lacks $f") }
}
if (-not (Test-Path $uninstallKey)) { $problems.Add("no Apps & features entry") }
Write-Host "Installed into $dir"

# ---------------------------------------------------------------------------------------------- boot
$exe = Join-Path $dir "Lantern.exe"
$boot = Invoke-Captured $exe "--headless --quit-after $Frames -- --profile=$profileName"
$bootErrors = @(($boot[1] -split "`n") | Where-Object { $_ -match '^\s*(ERROR|SCRIPT ERROR|USER ERROR):' })
# Objects still alive when the game quits are a tidy-up warning, not a broken build (07:40: cycle 4's only line).
$bootLeaks = @(($boot[1] -split "`n") | Where-Object { $_ -match 'leaked at exit' })
$ready = [regex]::Match($boot[1], 'Ready in \d+ ms[^\r\n]*')
if ($boot[0] -ne 0) { $problems.Add("the game exited with $($boot[0])") }
if (-not $ready.Success) { $problems.Add("the game never reached the main menu (no 'Ready in' line)") }
if ($bootErrors.Count -gt 0) { $problems.Add("the game logged $($bootErrors.Count) error(s) while booting") }
Write-Host ("Boot: exit {0}, {1}, {2} error line(s)" -f $boot[0], $(if ($ready.Success) { $ready.Value.Trim() } else { "no Ready line" }), $bootErrors.Count)
$bootErrors | Select-Object -First 15 | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
$bootLeaks | ForEach-Object { Write-Host "  warning (not blocking): $($_.Trim())" }
Set-Content -Path (Join-Path $work "boot.log") -Value $boot[1] -Encoding utf8

# ---------------------------------------------------------------------------------------------- DM pack
# A release exe can't run other scenes or scripts, so the installed Lantern.pck runs in the stock Godot 4.7.2
# binary instead (--main-pack): the same game files. The probe loads the DM pack exactly as the DM's button
# does, into a throw-away profile, and loads every model in it; it prints counts only. The profile (a copy of
# the DM's data) is deleted right after.
$pck = Join-Path $dir "Lantern.pck"
if ($DmPack) {
  $probeProfile = "dm_pack_probe"
  $probeDir = Join-Path $env:APPDATA "Lantern\profiles\$probeProfile"
  if (Test-Path $probeDir) { Remove-Item -Recurse -Force $probeDir }
  $probe = Invoke-Captured $Godot "--headless --main-pack `"$pck`" -s `"$(Join-Path $PSScriptRoot 'dm_pack_probe.gd')`" -- --profile=$probeProfile `"--pack=$DmPack`"" 900
  if (Test-Path $probeDir) { Remove-Item -Recurse -Force $probeDir }
  $probeLines = @(($probe[1] -split "`n") | Where-Object { $_ -match '^(PROBE:|Pack loaded)' } | ForEach-Object { $_.Trim() })
  $probeLines | ForEach-Object { Write-Host "  $_" }
  if ($probe[0] -ne 0 -or -not ($probeLines -match '^PROBE: PASS')) { $problems.Add("the DM pack's models didn't all load in the installed build") }
}

# ---------------------------------------------------------------------------------------------- minis animate
# The table demo with the party's minis, from the installed pack the same way. It needs a real renderer (the
# demo paints its map first), so a small window shows for about half a minute.
$table = Invoke-Captured $Godot "--main-pack `"$pck`" --windowed --resolution 640x360 --quit-after 900 res://game/table/demo/table_demo.tscn -- --profile=$profileName"
Set-Content -Path (Join-Path $work "table.log") -Value $table[1] -Encoding utf8
$clipLines = @(($table[1] -split "`n") | Where-Object { $_ -match '^\[table\] (Idle|Walk|Run) for ' } | ForEach-Object { $_.Trim() })
$clipLines | ForEach-Object { Write-Host "  $_" }
$walk = @($clipLines | Where-Object { $_ -match '^\[table\] Walk for .*\.fbx' -and $_ -notmatch 'procedurally' })
$procedural = @($clipLines | Where-Object { $_ -match 'procedurally' })
if ($walk.Count -eq 0) { $problems.Add("no '[table] Walk for ...' line naming a real clip (table log: $(Join-Path $work 'table.log'))") }
if ($procedural.Count -gt 0) { $problems.Add("$($procedural.Count) set(s) step procedurally") }

# ---------------------------------------------------------------------------------------------- uninstall
$uninst = Join-Path $dir "unins000.exe"
Start-Process -FilePath $uninst -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART" -Wait | Out-Null
$deadline = (Get-Date).AddSeconds(90)
while (((Test-Path $uninst) -or (Test-Path $uninstallKey)) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
if (Test-Path $exe) { $problems.Add("Lantern.exe is still there after uninstalling") }
if (Test-Path $uninstallKey) { $problems.Add("the Apps & features entry is still there after uninstalling") }
$startMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Lantern"
if (Test-Path $startMenu) { $problems.Add("the Start menu folder is still there after uninstalling") }
if (Test-Path $profileDir) {
  Write-Host "Uninstalled; the user's data was kept ($profileDir)."
  Remove-Item -Recurse -Force $profileDir
} else {
  $problems.Add("the user's data folder was not kept")
}
if ($problems.Count -gt 0) {
  $problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
  Fail "$($problems.Count) problem(s). Logs: $work"
}
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
Write-Host ("SMOKE TEST PASSED: installed, booted to the main menu ({0}), minis use real clips, uninstalled, data kept. Installer {1:N1} MB." -f $ready.Value.Trim(), ($size / 1MB)) -ForegroundColor Green
exit 0
