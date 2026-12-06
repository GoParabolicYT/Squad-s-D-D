<#
.SYNOPSIS
  Lantern's repeatable health check. Works on a PRIVATE COPY of the project (never touches the live .godot
  cache, never copies campaign/ or .git/), so it is safe to run while other sessions are editing.
  Runs: unit tests -> app boot (errors + leaks) -> load every script/scene/shader -> screenshot every screen
  at several window sizes with text-overflow and off-screen checks.
.EXAMPLE
  ./tools/qa/run_qa.ps1
  ./tools/qa/run_qa.ps1 -Sizes "1366x768,1920x1080,3840x2160"
.NOTES
  Output: $env:TEMP\lantern_qa\out\ (summary.txt, tests.txt, boot.txt, loadall.txt, tour.txt, shots\*.png)
  Exit code 0 = everything passed. Findings go in docs/qa/ (see docs/qa/README.md).
#>
param(
  [string]$Sizes = "1366x768,3840x2160",
  [string]$Godot = $env:LANTERN_GODOT
)
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Godot) { $Godot = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe" }
$base = Join-Path $env:TEMP "lantern_qa"
$mirror = Join-Path $base "mirror"
$out = Join-Path $base "out"
New-Item -ItemType Directory -Force $mirror, $out | Out-Null
Remove-Item "$out\*" -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force "$out\shots" | Out-Null

# Private copy: incremental, so only changed files are copied after the first run.
# Exclude by FULL path: a bare name like "campaign" would also skip the game's own core\campaign code folder
# (that made the copy fail to compile: "Could not find type CampaignSession", QA-019). Only the DM's top-level
# campaign\ folder is left out, plus the copy's own import cache.
robocopy $root $mirror /MIR /XD "$root\.git" "$root\campaign" "$mirror\.godot" /XF "*.tmp" /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { Write-Error "mirror copy failed (robocopy $LASTEXITCODE)"; exit 2 }

function Run-Godot([string[]]$GodotArgs, [string]$file) {
  $e = New-TemporaryFile
  $p = Start-Process -FilePath $Godot -ArgumentList $GodotArgs -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput "$out\$file" -RedirectStandardError $e.FullName
  Get-Content $e.FullName | Add-Content "$out\$file"; Remove-Item $e.FullName
  return $p.ExitCode
}
$summary = New-Object System.Collections.Generic.List[string]
$fail = $false

& $Godot --headless --path $mirror --import 2>&1 | Out-Null

$rc = Run-Godot @("--headless","--path","`"$mirror`"","res://tests/run_tests.tscn","--","--profile=test") "tests.txt"
$t = Get-Content "$out\tests.txt" -Raw
$line = ([regex]::Match($t, "(PASSED|FAILED)\s+\d+ passed, \d+ failed")).Value
$summary.Add("TESTS      : $line (exit $rc)"); if ($rc -ne 0) { $fail = $true }

$rc = Run-Godot @("--headless","--path","`"$mirror`"","--quit-after","180","--","--profile=test") "boot.txt"
$b = Get-Content "$out\boot.txt" -Raw
$leak = [regex]::Match($b, "\d+ ObjectDB instances were leaked").Value
$ready = [regex]::Match($b, "Ready in \d+ ms").Value
$errs = ([regex]::Matches($b, "(?m)^(SCRIPT )?ERROR:.*")).Count
$summary.Add("BOOT       : $ready ; errors=$errs ; leak='$leak'")
if ($errs -gt 0 -or $leak -or -not $ready) { $fail = $true }

$rc = Run-Godot @("--headless","--path","`"$mirror`"","res://tools/qa/load_all.tscn","--","--profile=test") "loadall.txt"
$l = Get-Content "$out\loadall.txt" -Raw
$summary.Add("LOAD ALL   : " + [regex]::Match($l, "LOADALL checked.*").Value)
if ($l -match "LOADFAIL" -or $l -notmatch "failures: 0") { $fail = $true }

$env:SHOT_DIR = "$out\shots"; $env:SHOT_SIZES = $Sizes
$rc = Run-Godot @("--path","`"$mirror`"","res://tools/qa/ui_tour.tscn","--","--profile=test") "tour.txt"
$tour = Get-Content "$out\tour.txt"
$o = ($tour | Select-String "OFFSCREEN").Count; $x = ($tour | Select-String "TEXT_OVERFLOW|BUTTON_TEXT_CLIPPED").Count
$summary.Add("UI TOUR    : $o off-screen, $x clipped-text findings; screenshots in $out\shots")
if ($o -gt 0 -or $x -gt 0) { $fail = $true }

$summary | Set-Content "$out\summary.txt"
$summary | ForEach-Object { Write-Host $_ }
if ($fail) { Write-Host "QA: FINDINGS (see $out)" -ForegroundColor Yellow; exit 1 }
Write-Host "QA: CLEAN" -ForegroundColor Green; exit 0
