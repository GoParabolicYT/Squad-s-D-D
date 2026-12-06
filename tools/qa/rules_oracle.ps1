<#
.SYNOPSIS
  Runs Lantern's combat rules oracle (tools/qa/rules_oracle.tscn) headless in a PRIVATE COPY of the project, so it is safe while other
  sessions are editing. The oracle re-derives the 5e rules the table relies on from the SRD tables (attack rolls, cover, advantage,
  damage, death saves, saving throws, monster stat blocks, hero proficiencies) and compares them with what the engine does.
.EXAMPLE
  ./tools/qa/rules_oracle.ps1                 # run it, print the summary, write the counts file
  ./tools/qa/rules_oracle.ps1 -Counts         # the same, for the phase gate (prints one line of counts)
.NOTES
  Output: the full run goes to $env:TEMP\lantern_oracle\oracle.txt and, copied, to docs/qa/private/rules_oracle.txt (git-ignored: it can
  name SRD monsters and the starter heroes). The committed file docs/qa/rules_oracle_counts.json holds integers only.
  Exit code 0 = no mismatch, 1 = at least one mismatch or harness failure, 2 = the oracle could not be run.
  Every ORACLE_MISMATCH line names the stream that owns the rule (battle, rules, content, character): report it there.
#>
param(
  [string]$Mirror = "",                 # a private copy to use (default: $env:TEMP\lantern_mirrors\oracle)
  [int]$TimeoutSeconds = 600,
  [int]$LockWaitMinutes = 15,           # how long to wait for another oracle run to finish before giving up (exit 2)
  [switch]$Counts,
  [switch]$SkipImport,                  # only when the private copy was imported before and only scripts changed since (an import takes 1 to 8 minutes on a busy machine)
  [string]$Godot = $env:LANTERN_GODOT
)
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Godot) { $Godot = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe" }
$GodotConsole = $Godot -replace '\.exe$', '_console.exe'
if ($Godot -like "*_console.exe") { $GodotConsole = $Godot }
if (-not (Test-Path $GodotConsole)) { Write-Error "Godot console exe not found (set LANTERN_GODOT)"; exit 2 }
if (-not $Mirror) { $Mirror = Join-Path $env:TEMP "lantern_mirrors\oracle" }

# One run at a time per machine. Several chats run this script (the phase gate row "o", the battle stream, QA), and two runs share one private copy,
# one import cache and one output file: copying and importing into the same folder at the same moment made every run crawl (05:09-05:25 on 2026-12-06,
# five runs, none finished). A second caller waits here instead; the lock is a file held open exclusively, so the OS frees it when this process
# ends for any reason (including being killed by `timeout`).
$lockPath = Join-Path $env:TEMP "lantern_oracle.lock"
$lock = $null
$lockDeadline = (Get-Date).AddMinutes($LockWaitMinutes)
$told = $false
while ($null -eq $lock) {
  try { $lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) }
  catch {
    if ((Get-Date) -gt $lockDeadline) { Write-Host "Combat rules oracle: another run still holds the lock after $LockWaitMinutes minutes; not started (exit 2)"; exit 2 }
    if (-not $told) { Write-Host "Combat rules oracle: another run is in progress; waiting for it (up to $LockWaitMinutes min)"; $told = $true }
    Start-Sleep -Seconds 3
  }
}

$outDir = Join-Path $env:TEMP "lantern_oracle"
New-Item -ItemType Directory -Force $Mirror, $outDir | Out-Null
$log = Join-Path $outDir "oracle.txt"
Remove-Item $log -ErrorAction SilentlyContinue

# Private copy, incremental. Left out: the history, the DM's campaign folder, the copy's own import cache and the big art libraries.
$skipDirs = @("$root\.git", "$root\campaign", "$root\assets\hq", "$Mirror\.godot", "$Mirror\assets\hq", "$Mirror\campaign")
if ($SkipImport) {
  # A quick re-run of a changed oracle script: leave the imported copy exactly as it is and copy only the oracle's own two files. A full sync would bring in
  # other chats' new scripts and classes that the copy has not imported (07:03 on 2026-12-06: a stale class cache hung the run for 10 minutes).
  foreach ($f in @("tools\qa\rules_oracle.gd", "tools\qa\rules_oracle.tscn")) { Copy-Item (Join-Path $root $f) (Join-Path $Mirror $f) -Force }
  $global:LASTEXITCODE = 0
}
else { robocopy $root $Mirror /MIR /XD $skipDirs /XF "*.tmp" "*_8k*" /NFL /NDL /NJH /NJS /NP | Out-Null }
if ($LASTEXITCODE -ge 8) { Write-Error "mirror copy failed (robocopy $LASTEXITCODE)"; exit 2 }
if (-not (Test-Path (Join-Path $Mirror "tools\qa\rules_oracle.tscn"))) { Write-Error "tools/qa/rules_oracle.tscn is not in the copy"; exit 2 }
# The import goes through the machine-wide limiter (tools/qa/godot_import.ps1: two imports at a time), so a run never adds to an import storm.
$limiter = Join-Path $PSScriptRoot "godot_import.ps1"
if ($SkipImport) { Write-Host "Combat rules oracle: import skipped (-SkipImport)" }
elseif (Test-Path $limiter) { & $limiter -Project $Mirror -Godot $GodotConsole 2>&1 | Out-Null }
else { & $GodotConsole --headless --path $Mirror --import 2>&1 | Out-Null }

$err = New-TemporaryFile
$p = Start-Process -FilePath $GodotConsole -ArgumentList @("--headless", "--path", "`"$Mirror`"", "res://tools/qa/rules_oracle.tscn", "--", "--profile=test-oracle") `
  -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError $err.FullName
$null = $p.Handle   # without this, PowerShell loses the exit code
$hung = $false
if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { $hung = $true; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
Get-Content $err.FullName -ErrorAction SilentlyContinue | Add-Content $log
Remove-Item $err.FullName -ErrorAction SilentlyContinue
$code = if ($hung) { 2 } else { $p.ExitCode }

$lines = @(Get-Content $log -ErrorAction SilentlyContinue)
$summary = $lines | Where-Object { $_ -like "ORACLE_SUMMARY*" } | Select-Object -First 1
$streams = @{ battle = 0; rules = 0; content = 0; character = 0 }
$streamChecks = @{ battle = 0; rules = 0; content = 0; character = 0 }
foreach ($l in $lines) {
  $m = [regex]::Match($l, '^ORACLE_STREAM (\S+) checks=(\d+) mismatches=(\d+)')
  if ($m.Success) { $streams[$m.Groups[1].Value] = [int]$m.Groups[3].Value; $streamChecks[$m.Groups[1].Value] = [int]$m.Groups[2].Value }
}
function Get-Num([string]$name) {
  if (-not $summary) { return 0 }
  $m = [regex]::Match($summary, "$name=(\d+)")
  if ($m.Success) { return [int]$m.Groups[1].Value } else { return 0 }
}
$ran = [bool]$summary
$checks = Get-Num "checks"; $mism = Get-Num "mismatches"; $notes = Get-Num "notes"; $harness = Get-Num "harness_failures"; $serr = Get-Num "script_errors"

# Private copy of the full output (names SRD monsters and the starter heroes), and the committed counts (integers only).
$priv = Join-Path $root "docs\qa\private"
New-Item -ItemType Directory -Force $priv | Out-Null
Copy-Item $log (Join-Path $priv "rules_oracle.txt") -Force -ErrorAction SilentlyContinue
$json = [ordered]@{
  generated = (Get-Date).ToString("yyyy-MM-dd HH:mm")
  ran = $(if ($ran) { 1 } else { 0 })
  checks = $checks
  mismatches = $mism
  notes = $notes
  harness_failures = $harness
  script_errors = $serr
  mismatches_by_stream = [ordered]@{ battle = $streams["battle"]; rules = $streams["rules"]; content = $streams["content"]; character = $streams["character"] }
  checks_by_stream = [ordered]@{ battle = $streamChecks["battle"]; rules = $streamChecks["rules"]; content = $streamChecks["content"]; character = $streamChecks["character"] }
} | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText((Join-Path $root "docs\qa\rules_oracle_counts.json"), ($json -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))

if (-not $ran) {
  Write-Host ("Combat rules oracle: did not finish (exit {0}{1}); see {2}" -f $code, $(if ($hung) { ", timed out" } else { "" }), $log)
  exit 2
}
Write-Host ("Combat rules oracle: {0} checks, {1} mismatches (battle {2}, rules {3}, content {4}, character {5}), {6} notes, {7} harness failures, {8} script errors" -f $checks, $mism, $streams["battle"], $streams["rules"], $streams["content"], $streams["character"], $notes, $harness, $serr)
if (-not $Counts) {
  $lines | Where-Object { $_ -like "ORACLE_MISMATCH*" -or $_ -like "ORACLE_HARNESS*" -or $_ -like "ORACLE_ERROR*" } | Select-Object -First 60 | ForEach-Object { Write-Host $_ }
}
if ($mism -gt 0 -or $harness -gt 0 -or $serr -gt 0) { exit 1 }
exit 0
