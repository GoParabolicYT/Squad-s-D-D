<#
.SYNOPSIS
  Runs `Godot --headless --import` for a private project copy, but only -Slots imports at a time on the whole machine.
.DESCRIPTION
  Why: on 2026-12-06 around 05:40 six imports ran at once (five private copies plus the live project), one of them for 17 minutes at about 1500 CPU
  seconds, while ten headless test processes also started and the disk fell from 19 GB to 8 GB free within minutes. Every import rewrites a multi-gigabyte
  .godot cache, so the more of them run together, the slower each one gets and the sooner the disk fills. Waiting for a free slot is faster overall.
  A slot is an exclusive file held open by this process; the OS frees it however the process ends (finished, killed, crashed).
.EXAMPLE
  ./tools/qa/godot_import.ps1 -Project "$env:TEMP\lantern_mirrors\mychat"
.NOTES
  Exit code is Godot's, or 2 when no slot became free within -WaitMinutes, or when Godot cannot be found.
#>
param(
  [Parameter(Mandatory = $true)][string]$Project,
  [int]$Slots = 2,
  [int]$WaitMinutes = 30,
  [switch]$AllowLive,                  # only for a deliberate import of a folder outside %TEMP% (the live project is NEVER imported by a helper: it rewrites the shared .godot cache)
  [string]$Godot = $env:LANTERN_GODOT
)
if (-not $Godot) { $Godot = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe" }
$console = $Godot -replace '\.exe$', '_console.exe'
if ($Godot -like "*_console.exe") { $console = $Godot }
if (-not (Test-Path $console)) { Write-Host "Godot console exe not found (set LANTERN_GODOT)"; exit 2 }
if (-not (Test-Path $Project)) { Write-Host "project folder not found: $Project"; exit 2 }

$dir = Join-Path $env:TEMP "lantern_import_slots"
New-Item -ItemType Directory -Force $dir | Out-Null

# Who asked: one line per request in a log, with the chain of parent processes, so "who imported the live folder at 05:18?" has an answer next time.
function Get-CallerChain {
  $byId = @{}
  foreach ($p in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) { $byId[[int]$p.ProcessId] = $p }
  $id = [int]$PID
  $parts = @()
  for ($i = 0; $i -lt 6 -and $byId.ContainsKey($id); $i++) {
    $p = $byId[$id]
    $cl = ("$($p.CommandLine)" -replace '\s+', ' ')
    $parts += ("{0}[{1}] {2}" -f $p.Name, $p.ProcessId, $cl.Substring(0, [Math]::Min(110, $cl.Length)))
    $id = [int]$p.ParentProcessId
  }
  return ($parts -join "  <-  ")
}
$resolved = (Resolve-Path $Project).Path
$log = Join-Path $dir "requests.log"
Add-Content $log ("{0} project={1} chain={2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $resolved, (Get-CallerChain))
# A private copy lives under %TEMP%. Anything else is the live project (or another real folder): importing it rewrites the cache every chat shares.
if (-not $AllowLive -and -not $resolved.StartsWith($env:TEMP, [System.StringComparison]::OrdinalIgnoreCase)) {
  Add-Content $log ("{0} REFUSED (outside %TEMP%): {1}" -f (Get-Date -Format "HH:mm:ss"), $resolved)
  Write-Host "import: refused. $resolved is not a private copy under $env:TEMP; importing the live project rewrites the .godot cache all chats share. Make a copy, or pass -AllowLive if you really mean it."
  exit 2
}
$deadline = (Get-Date).AddMinutes($WaitMinutes)
$slot = $null
$told = $false
while ($null -eq $slot) {
  for ($i = 1; $i -le $Slots -and $null -eq $slot; $i++) {
    try { $slot = [System.IO.File]::Open((Join-Path $dir "slot$i.lock"), [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) } catch { $slot = $null }
  }
  if ($null -eq $slot) {
    if ((Get-Date) -gt $deadline) { Write-Host "import: no free slot after $WaitMinutes minutes ($Slots at a time); not started"; exit 2 }
    if (-not $told) { Write-Host "import: $Slots imports are already running on this machine; waiting for a free slot"; $told = $true }
    Start-Sleep -Seconds 5
  }
}
Write-Host ("import: started {0} for {1}" -f (Get-Date -Format "HH:mm:ss"), $Project)
& $console --headless --path $Project --import
$code = $LASTEXITCODE
Write-Host ("import: finished {0}, exit {1}" -f (Get-Date -Format "HH:mm:ss"), $code)
exit $code
