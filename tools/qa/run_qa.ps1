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
  Output: $env:TEMP\lantern_qa\out\ (summary.txt, tests.txt, boot.txt, loadall.txt, tour.txt, floating.txt, floating_table.txt, asset_quality.txt, shots\*.png)
  Exit code 0 = everything passed. Findings go in docs/qa/ (see docs/qa/README.md).
#>
param(
  [string]$Sizes = "1366x768,3840x2160",
  [string]$UiScales = "1.0",            # interface sizes for the UI tour, e.g. "1.0,1.5" (phase 12 glitch sweep: 1080p, 1440p and 4K at 100 % and 150 %)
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

# Quiet windows (docs/qa/quiet_windows.json): while one is on (or about to start), no windowed Godot may start, because a window shares
# the GPU with the performance soak and spoils its frame times. The windowed parts below (UI tour, table floating scan) are skipped then.
function Get-QuietWindowEnd {
  $f = Join-Path $root "docs\qa\quiet_windows.json"
  if (-not (Test-Path $f)) { return $null }
  try { $ws = (Get-Content $f -Raw | ConvertFrom-Json).windows } catch { return $null }
  $now = Get-Date
  foreach ($w in @($ws)) {
    $a = [datetimeoffset]::Parse($w.from).LocalDateTime
    $b = [datetimeoffset]::Parse($w.to).LocalDateTime
    if ($now -ge $a.AddMinutes(-5) -and $now -lt $b) { return $b }
  }
  return $null
}
$quietEnd = Get-QuietWindowEnd

& $Godot --headless --path $mirror --import 2>&1 | Out-Null

$rc = Run-Godot @("--headless","--path","`"$mirror`"","res://tests/run_tests.tscn","--","--profile=test-qa") "tests.txt"
$t = Get-Content "$out\tests.txt" -Raw
$line = ([regex]::Match($t, "(PASSED|FAILED)\s+\d+ passed, \d+ failed")).Value
$summary.Add("TESTS      : $line (exit $rc)"); if ($rc -ne 0) { $fail = $true }

$rc = Run-Godot @("--headless","--path","`"$mirror`"","--quit-after","180","--","--profile=test-qa") "boot.txt"
$b = Get-Content "$out\boot.txt" -Raw
$leak = [regex]::Match($b, "\d+ ObjectDB instances were leaked").Value
$ready = [regex]::Match($b, "Ready in \d+ ms").Value
$errs = ([regex]::Matches($b, "(?m)^(SCRIPT )?ERROR:.*")).Count
$summary.Add("BOOT       : $ready ; errors=$errs ; leak='$leak'")
if ($errs -gt 0 -or $leak -or -not $ready) { $fail = $true }

$rc = Run-Godot @("--headless","--path","`"$mirror`"","res://tools/qa/load_all.tscn","--","--profile=test-qa") "loadall.txt"
$l = Get-Content "$out\loadall.txt" -Raw
$summary.Add("LOAD ALL   : " + [regex]::Match($l, "LOADALL checked.*").Value)
if ($l -match "LOADFAIL" -or $l -notmatch "failures: 0") { $fail = $true }

if ($quietEnd) {
  $summary.Add("UI TOUR    : SKIPPED (quiet window until $($quietEnd.ToString('HH:mm')), docs/qa/quiet_windows.json): run it again after the window")
} else {
  $env:SHOT_DIR = "$out\shots"; $env:SHOT_SIZES = $Sizes; $env:SHOT_UI_SCALES = $UiScales
  $rc = Run-Godot @("--path","`"$mirror`"","res://tools/qa/ui_tour.tscn","--","--profile=test-qa") "tour.txt"
  $tour = Get-Content "$out\tour.txt"
  $o = ($tour | Select-String "OFFSCREEN").Count; $x = ($tour | Select-String "TEXT_OVERFLOW|BUTTON_TEXT_CLIPPED").Count
  $summary.Add("UI TOUR    : $o off-screen, $x clipped-text findings; screenshots in $out\shots")
  if ($o -gt 0 -or $x -gt 0) { $fail = $true }
}

# Owner rule 8 (docs/data/grounding_rules.json): nothing solid floats. Scans the menu, the showcase and the table,
# dice-board and world demos for objects with no support; a node with meta "floats" is an allowed exception.
$env:AUDIT_OUT = "$out\floating"; $env:AUDIT_FRAMES = "240"
$env:AUDIT_TARGETS = "menu,showcase,res://game/dice/board_demo.tscn,res://world/demo/world_demo.tscn"
$rc = Run-Godot @("--headless","--path","`"$mirror`"","res://tools/qa/floating_audit.tscn","--","--profile=test-qa") "floating.txt"
# The table demo waits for a render (its DungeonPainter never finishes under --headless, so a headless scan sees 0 meshes),
# so it is scanned in a window, like the UI tour above.
$needScans = 5
if ($quietEnd) {
  Set-Content "$out\floating_table.txt" "SKIPPED: quiet window until $($quietEnd.ToString('HH:mm')) (docs/qa/quiet_windows.json)"
  $needScans = 4   # the windowed table scan is the fifth
} else {
  $env:AUDIT_TARGETS = "res://game/table/demo/table_demo.tscn"
  $rc = Run-Godot @("--path","`"$mirror`"","--resolution","1280x720","res://tools/qa/floating_audit.tscn","--","--profile=test-qa") "floating_table.txt"
}
$fl = @(Get-Content "$out\floating.txt") + @(Get-Content "$out\floating_table.txt")
$nf = ($fl | Select-String "^(FLOATING|FEET) ").Count
$ne = ($fl | Select-String "^EMPTY ").Count   # a target that built no meshes was NOT checked: that is a finding, never a pass
$nscan = ($fl | Select-String "^AUDIT (menu|showcase|res://)").Count
$skipNote = if ($quietEnd) { "; the windowed table scan was SKIPPED for the quiet window, so the table demo is NOT covered this run" } else { "" }
$summary.Add("FLOATING   : $nf unsupported object(s), $ne empty (unchecked) scene(s), $nscan scene(s) scanned (rule 8, docs/data/grounding_rules.json; details in floating.txt and floating_table.txt)$skipNote")
if ($nf -gt 0 -or $ne -gt 0 -or $nscan -lt $needScans) { $fail = $true }

# Owner rule 9 (docs/data/asset_quality.json): only the highest-quality assets. Reads files only; --online asks the
# public Poly Haven API for the largest size of each Poly Haven asset (the asset id is all that is sent).
# assets/hq/manifest.json is generated first from the per-folder sidecars (assets/hq/<source>/<id>/asset.json), so no two
# helpers ever edit one file; entries already in the manifest are kept.
& python -I (Join-Path $root "tools\qa\hq_manifest_merge.py") $root 2>&1 | Out-Null
$aq = & python -I (Join-Path $root "tools\qa\asset_quality_check.py") $root "$out\asset_quality.json" --online 2>&1
$aq | Set-Content "$out\asset_quality.txt"
$aqRows = ($aq | Select-String '^(PASS|WARN|FAIL|SKIP) g\d' | ForEach-Object { ($_.Line -split ' ',3)[0..1] -join ' ' }) -join "; "
$summary.Add("ASSET QUALITY: $aqRows (rule 9; details in asset_quality.txt)")
if ($aq | Select-String '^FAIL g\d') { $fail = $true }

$summary | Set-Content "$out\summary.txt"
$summary | ForEach-Object { Write-Host $_ }
if ($fail) { Write-Host "QA: FINDINGS (see $out)" -ForegroundColor Yellow; exit 1 }
Write-Host "QA: CLEAN" -ForegroundColor Green; exit 0
