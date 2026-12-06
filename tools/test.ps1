<#
.SYNOPSIS
  Runs Lantern's test suite headless, then boots the real app for a few seconds. Exit code 0 = all good.
.EXAMPLE
  ./tools/test.ps1
  ./tools/test.ps1 -Filter test_ids
.NOTES
  Finds Godot from -Godot, then $env:LANTERN_GODOT, then the team's usual install folder, then PATH.
  Use the *_console.exe build so output reaches this window.

  Both runs also fail when Godot reports objects or resources leaked at exit. Godot 4.7.2 has an engine
  bug that leaks whole groups of scripts (docs/adr/0006-no-self-type-checks.md), and a leak warning has to
  stay meaningful, so any leak stops the build here.
#>
param(
  [string]$Godot = $env:LANTERN_GODOT,
  [string]$Filter = ""
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

if (-not $Godot) {
  $candidates = @(
    (Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe"),
    (Get-Command godot -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source)
  )
  $Godot = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
if (-not $Godot) {
  Write-Error "Couldn't find Godot 4.7.2. Set LANTERN_GODOT to the path of Godot_v4.7.2-stable_win64_console.exe."
}

# Runs Godot, shows its output, and returns @(exit code, all output as one string).
function Invoke-Godot([string[]]$GodotArgs) {
  $out = New-TemporaryFile
  $err = New-TemporaryFile
  try {
    $p = Start-Process -FilePath $Godot -ArgumentList $GodotArgs -NoNewWindow -Wait -PassThru `
      -RedirectStandardOutput $out.FullName -RedirectStandardError $err.FullName
    $text = (Get-Content $out.FullName -Raw) + "`n" + (Get-Content $err.FullName -Raw)
    Write-Host $text
    return @($p.ExitCode, $text)
  } finally {
    Remove-Item $out.FullName, $err.FullName -ErrorAction SilentlyContinue
  }
}

$leak = "leaked at exit|resources still in use at exit"

# Refresh imports and the class list first, so new scripts and assets are known.
& $Godot --headless --path "$root" --import 2>&1 | Out-Null

$runArgs = @("--headless", "--path", "`"$root`"", "res://tests/run_tests.tscn", "--", "--profile=test")
if ($Filter) { $runArgs += "--filter=$Filter" }
$tests = Invoke-Godot $runArgs
if ($tests[0] -ne 0) { exit $tests[0] }
if ($tests[1] -match $leak) {
  Write-Host "FAILED: the test run leaked at exit. See docs/adr/0006-no-self-type-checks.md." -ForegroundColor Red
  exit 1
}
if ($Filter) { exit 0 }

Write-Host "Booting the app for 180 frames..."
$boot = Invoke-Godot @("--headless", "--path", "`"$root`"", "--quit-after", "180", "--", "--profile=test")
if ($boot[1] -match "ERROR|SCRIPT ERROR|$leak") {
  Write-Host "FAILED: the app logged errors or leaked while starting and closing (output above)." -ForegroundColor Red
  exit 1
}
if ($boot[1] -notmatch "Ready in \d+ ms") {
  Write-Host "FAILED: the app never reached the main menu." -ForegroundColor Red
  exit 1
}
Write-Host "App boot: OK ($([regex]::Match($boot[1], 'Ready in \d+ ms').Value))" -ForegroundColor Green
exit 0
