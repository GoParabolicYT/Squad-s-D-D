<#
.SYNOPSIS
  Multiplayer smoke test: a DM and two friends as three separate Godot processes, over real UDP with
  encryption, through the real Net service. Exit code 0 = everyone joined with the pasted invite, readied
  up, played a move each, nothing DM-only reached a player, and both heard "The DM closed the table".
.EXAMPLE
  ./tools/dev/net_smoke.ps1
#>
param(
  [string]$Godot = $env:LANTERN_GODOT,
  [int]$Port = 24990
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Godot) {
  $Godot = @((Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe")) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Godot) { Write-Error "Set LANTERN_GODOT to Godot_v4.7.2-stable_win64_console.exe." }

$work = Join-Path ([IO.Path]::GetTempPath()) ("lantern_smoke_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null
$codeFile = Join-Path $work "invite.txt"
$scene = "res://tools/dev/net_smoke.tscn"

function Start-Side([string]$name, [string[]]$extra) {
  $a = @("--headless", "--path", "`"$root`"", $scene, "--") + $extra
  $p = Start-Process -FilePath $Godot -ArgumentList $a -NoNewWindow -PassThru `
    -RedirectStandardOutput (Join-Path $work "$name.out") -RedirectStandardError (Join-Path $work "$name.err")
  $null = $p.Handle  # without this, PowerShell loses the exit code
  return $p
}

$sides = [ordered]@{}
$sides["host"] = Start-Side "host" @("--profile=smoke_host", "--role=host", "--port=$Port", "--code-file=$codeFile", "--players=2")
Start-Sleep -Milliseconds 300
$sides["sam"] = Start-Side "sam" @("--profile=smoke_sam", "--role=client", "--name=Sam", "--code-file=$codeFile")
$sides["kim"] = Start-Side "kim" @("--profile=smoke_kim", "--role=client", "--name=Kim", "--code-file=$codeFile")

$failed = $false
foreach ($name in $sides.Keys) {
  $p = $sides[$name]
  if (-not $p.WaitForExit(60000)) { $p.Kill(); $failed = $true; Write-Host "$name hung" -ForegroundColor Red }
  $text = (Get-Content (Join-Path $work "$name.out") -Raw) + (Get-Content (Join-Path $work "$name.err") -Raw)
  $lines = ($text -split "`n") | Where-Object { $_ -match "SMOKE|ERROR|leaked" }
  Write-Host "---- $name (exit $($p.ExitCode))"
  $lines | ForEach-Object { Write-Host "  $_" }
  if ($p.ExitCode -ne 0 -or $text -notmatch "SMOKE OK" -or $text -match "SCRIPT ERROR|leaked at exit") { $failed = $true }
}
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
if ($failed) { Write-Host "SMOKE TEST FAILED" -ForegroundColor Red; exit 1 }
Write-Host "SMOKE TEST PASSED: three processes, real UDP, join by pasted invite, play, clean close." -ForegroundColor Green
exit 0
