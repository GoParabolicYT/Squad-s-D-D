<#
.SYNOPSIS
  Lists (and, only when asked, removes) the private project copies that chats leave in $env:TEMP\lantern_mirrors. Each copy carries its own Godot import
  cache, 1 to 16 GB each; on 2026-12-06 about 70 of them added up to 235 GB and the disk reached 0 bytes free (writes failed with "no space left").
.DESCRIPTION
  Default is a DRY RUN: it prints every mirror of at least -MinGB with its size, how long ago its import cache was last touched and whether a running
  process still uses it. Nothing is deleted unless -Delete is given, and even then only mirrors that are idle for -MinIdleHours AND not used by any
  running process (checked again just before each removal) and not named in -Keep. A mirror is only a COPY of the project, but a chat may have left
  output in it (renders, an export build): its owner should look first, which is why the default is to only list.
.EXAMPLE
  ./tools/qa/mirror_prune.ps1                          # dry run: the table and what -Delete would free
  ./tools/qa/mirror_prune.ps1 -MinIdleHours 6          # only mirrors idle for 6 hours or more
  ./tools/qa/mirror_prune.ps1 -Delete -Keep cabin,perf # remove the idle, unused ones except these
.NOTES
  Only ever touches folders directly inside $env:TEMP\lantern_mirrors. Exit code 0.
#>
param(
  [double]$MinIdleHours = 3,
  [double]$MinGB = 0.5,
  [string[]]$Keep = @(),
  [switch]$Delete
)
$ErrorActionPreference = "Continue"
$base = Join-Path $env:TEMP "lantern_mirrors"
if (-not (Test-Path $base)) { Write-Host "No mirrors folder ($base)."; exit 0 }

function Get-InUseText {
  # The command lines of every process that could be using a mirror, with slashes unified so C:\x\y and C:/x/y compare equal.
  $cmds = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(Godot|powershell|pwsh|python|bash|timeout|robocopy|cmd)' } | ForEach-Object { $_.CommandLine }
  return (($cmds | Where-Object { $_ }) -join "`n").Replace('\', '/').ToLower()
}
function Test-InUse([string]$procText, [string]$name) {
  $key = "lantern_mirrors/" + $name.ToLower()
  return [regex]::IsMatch($procText, [regex]::Escape($key) + '(?![a-z0-9_.-])')
}

$procText = Get-InUseText
$now = Get-Date
$rows = New-Object System.Collections.Generic.List[object]
foreach ($d in (Get-ChildItem $base -Directory)) {
  $size = (Get-ChildItem $d.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
  if ($null -eq $size) { $size = 0 }
  if ($size -lt ($MinGB * 1GB)) { continue }
  # "Idle" = the newest of the import cache's own bookkeeping files: it changes on every import or run in that copy.
  $g = Join-Path $d.FullName ".godot"
  $newest = $null
  foreach ($f in @("$g\uid_cache.bin", "$g\global_script_class_cache.cfg", "$g\imported", "$g\editor", "$g\shader_cache")) {
    if (Test-Path $f) { $w = (Get-Item $f).LastWriteTime; if ($null -eq $newest -or $w -gt $newest) { $newest = $w } }
  }
  if ($null -eq $newest) { $newest = $d.LastWriteTime }
  $rows.Add([pscustomobject]@{ mirror = $d.Name; GB = [math]::Round($size / 1GB, 1); idle_h = [math]::Round(($now - $newest).TotalHours, 1); in_use = (Test-InUse $procText $d.Name); path = $d.FullName })
}
$rows | Sort-Object idle_h -Descending | Select-Object mirror, GB, idle_h, in_use | Format-Table -AutoSize | Out-String | Write-Host

$cand = @($rows | Where-Object { $_.idle_h -ge $MinIdleHours -and -not $_.in_use -and ($Keep -notcontains $_.mirror) })
$candGB = [math]::Round((($cand | Measure-Object GB -Sum).Sum), 1)
$drive = Get-PSDrive -Name ($env:TEMP.Substring(0, 1))
Write-Host ("{0} mirrors of {1} GB or more, {2} GB in all. Free space on {3}: now {4} GB." -f $rows.Count, $MinGB, [math]::Round((($rows | Measure-Object GB -Sum).Sum), 1), $drive.Name, [math]::Round($drive.Free / 1GB, 1))
Write-Host ("Idle for {0} h or more, not in use, not kept: {1} mirrors, {2} GB." -f $MinIdleHours, $cand.Count, $candGB)
if (-not $Delete) {
  Write-Host "Dry run: nothing deleted. Add -Delete to remove exactly those mirrors (each is checked again just before it goes)."
  if ($cand.Count -gt 0) { Write-Host ("Would remove: " + (($cand | ForEach-Object { $_.mirror }) -join ", ")) }
  exit 0
}
$freed = 0.0
foreach ($c in $cand) {
  if (-not $c.path.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) { continue }   # never anything outside the mirrors folder
  if (Test-InUse (Get-InUseText) $c.mirror) { Write-Host ("skipped {0}: a process started using it" -f $c.mirror); continue }
  try { Remove-Item -LiteralPath $c.path -Recurse -Force -ErrorAction Stop; $freed += $c.GB; Write-Host ("removed {0} ({1} GB)" -f $c.mirror, $c.GB) }
  catch { Write-Host ("could not remove {0}: {1}" -f $c.mirror, $_.Exception.Message) }
}
Write-Host ("Freed about {0} GB. Free space on {1} now: {2} GB." -f [math]::Round($freed, 1), $drive.Name, [math]::Round((Get-PSDrive -Name $drive.Name).Free / 1GB, 1))
exit 0
