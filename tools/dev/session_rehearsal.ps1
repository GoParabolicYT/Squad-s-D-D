<#
.SYNOPSIS
  Session rehearsal: a DM and six friends as seven separate Godot processes over real UDP, playing the
  prototype flow end to end (tools/dev/session_rehearsal.gd). Exit code 0 = every seat reported OK, with no
  script errors and no leaks at exit.

  Flow: host "Our campaign" → join by pasted invite → seated by name → ready → set the scene (player actions
  refused on the host) → reveal → a declaration ruled "Roll for it" (hidden DC), rolled, resolved → a group
  Perception check → one friend's line drops (the DM pilots their hero) and they reconnect to the same seat →
  the DM closes the table.
.EXAMPLE
  ./tools/dev/session_rehearsal.ps1            # run it in a private copy (tools/dev/mirror_test.sh) when others work
#>
param(
  [string]$Godot = $env:LANTERN_GODOT
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Godot) {
  $Godot = @((Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe")) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Godot) { Write-Error "Set LANTERN_GODOT to Godot_v4.7.2-stable_win64_console.exe." }

$work = Join-Path ([IO.Path]::GetTempPath()) ("lantern_rehearsal_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null
$codeFile = Join-Path $work "invite.txt"
$scene = "res://tools/dev/session_rehearsal.tscn"

function Start-Seat([string]$name, [string[]]$extra) {
  $a = @("--headless", "--path", "`"$root`"", $scene, "--") + $extra
  $p = Start-Process -FilePath $Godot -ArgumentList $a -NoNewWindow -PassThru `
    -RedirectStandardOutput (Join-Path $work "$name.out") -RedirectStandardError (Join-Path $work "$name.err")
  $null = $p.Handle  # without this, PowerShell loses the exit code
  return $p
}

$seats = [ordered]@{}
$seats["dm"] = Start-Seat "dm" @("--profile=test-rehearsal-dm", "--role=dm", "--code-file=$codeFile")
Start-Sleep -Milliseconds 400
foreach ($who in @("Sam", "Kim", "Lee", "Ash", "Ren", "Mo")) {
  $seats[$who] = Start-Seat $who @("--profile=test-rehearsal-$($who.ToLower())", "--role=player", "--name=$who", "--code-file=$codeFile")
}

$failed = $false
foreach ($name in $seats.Keys) {
  $p = $seats[$name]
  if (-not $p.WaitForExit(200000)) { $p.Kill(); $failed = $true; Write-Host "$name hung" -ForegroundColor Red }
  $text = (Get-Content (Join-Path $work "$name.out") -Raw) + (Get-Content (Join-Path $work "$name.err") -Raw)
  Write-Host "---- $name (exit $($p.ExitCode))"
  ($text -split "`n") | Where-Object { $_ -match "REHEARSAL|SCRIPT ERROR|leaked at exit" } | ForEach-Object { Write-Host "  $_" }
  if ($p.ExitCode -ne 0 -or $text -notmatch "REHEARSAL OK" -or $text -match "SCRIPT ERROR|leaked at exit") { $failed = $true }
}
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
if ($failed) { Write-Host "REHEARSAL FAILED" -ForegroundColor Red; exit 1 }
Write-Host "REHEARSAL PASSED: seven processes (a DM and six friends) played the prototype flow end to end." -ForegroundColor Green
exit 0
