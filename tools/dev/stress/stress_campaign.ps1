<#
.SYNOPSIS
  The full-party stress campaign: a DM and six friends as separate Godot processes over real UDP (ENet +
  DTLS), every friend behind a bad line (tools/dev/stress/udp_proxy.gd: 150-300 ms, 2-5 % loss, jitter, one
  slow link), playing a compressed four-hour session with drops, a late join, a save and resume, a second
  window with the same identity and a hostile client (tools/dev/stress/stress_seat.gd). Prints a pass/fail
  table with the measured numbers; exit code 0 = every row passed.

  Run it in a private copy, never in the shared project folder:
    tools/dev/mirror_test.sh net --filter=net_stress      # syncs and imports the mirror (and runs the unit tests)
    powershell -File <mirror>/tools/dev/stress/stress_campaign.ps1
.PARAMETER Godot
  Godot 4.7.2 console exe (default: $env:LANTERN_GODOT, else the usual place under your user profile).
.PARAMETER Keep
  Keep the work folder (logs, samples, report.json) even when everything passed.
#>
param(
  [string]$Godot = $env:LANTERN_GODOT,
  [switch]$Keep
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
if (-not $Godot) {
  $Godot = @((Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe")) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Godot) { Write-Error "Set LANTERN_GODOT to Godot_v4.7.2-stable_win64_console.exe." }
$cfg = Get-Content (Join-Path $PSScriptRoot "data\stress.json") -Raw | ConvertFrom-Json

$work = Join-Path ([IO.Path]::GetTempPath()) ("lantern_stress_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null
# Each seat is its own person: a test profile of its own (a second window shares its friend's profile).
$profiles = Join-Path $env:APPDATA "Lantern\profiles"
if (Test-Path $profiles) { Get-ChildItem $profiles -Directory -Filter "test-stress-*" | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }

function Start-Seat([string]$name, [string]$scene, [string[]]$extra) {
  $a = @("--headless", "--path", "`"$root`"", $scene, "--") + $extra
  $p = Start-Process -FilePath $Godot -ArgumentList $a -NoNewWindow -PassThru `
    -RedirectStandardOutput (Join-Path $work "$name.out") -RedirectStandardError (Join-Path $work "$name.err")
  $null = $p.Handle  # without this, PowerShell loses the exit code
  return $p
}

$seatScene = "res://tools/dev/stress/stress_seat.tscn"
$procs = [ordered]@{}
$procs["proxy"] = Start-Seat "proxy" "res://tools/dev/stress/udp_proxy.tscn" @("--profile=test-stress-proxy", "--dir=$work")
$until = (Get-Date).AddSeconds(60)
while (-not (Test-Path (Join-Path $work "proxy_ports.json"))) {
  if ((Get-Date) -gt $until -or $procs["proxy"].HasExited) { Write-Error "The UDP proxy didn't start (see $work\proxy.out)." }
  Start-Sleep -Milliseconds 200
}
$procs["DM"] = Start-Seat "DM" $seatScene @("--profile=test-stress-dm", "--role=dm", "--dir=$work")
Start-Sleep -Milliseconds 500
foreach ($who in $cfg.players.PSObject.Properties.Name) {
  $procs[$who] = Start-Seat $who $seatScene @("--profile=test-stress-$($who.ToLower())", "--role=player", "--name=$who", "--dir=$work")
}
$dupOf = [string]$cfg.duplicate_of
$procs["Sam2"] = Start-Seat "Sam2" $seatScene @("--profile=test-stress-$($dupOf.ToLower())", "--role=player", "--name=$dupOf", "--as=Sam2", "--dup=1", "--dir=$work")
$procs["Zed"] = Start-Seat "Zed" $seatScene @("--profile=test-stress-zed", "--role=hostile", "--name=Zed", "--dir=$work")

# Sample every process: CPU time and memory, every 2 s, until all have exited.
$total = 0; foreach ($p in $cfg.phases_s.PSObject.Properties) { $total += [int]$p.Value }
$deadline = (Get-Date).AddSeconds($total + 240)
$samples = New-Object System.Collections.Generic.List[string]
$samples.Add("t_s,who,cpu_ms,working_set_mb,private_mb")
$first = @{}; $last = @{}; $peak = @{}
# The console exe is a small wrapper: the engine runs in its child process, which is what we measure.
$engine = @{}
$t0 = Get-Date
while ($true) {
  $alive = 0
  foreach ($name in $procs.Keys) {
    $p = $procs[$name]
    if ($p.HasExited) { continue }
    $alive++
    if (-not $engine.ContainsKey($name)) {
      $kid = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($null -ne $kid) { try { $engine[$name] = Get-Process -Id $kid.ProcessId -ErrorAction Stop } catch { } }
      if (-not $engine.ContainsKey($name)) { continue }
    }
    $e = $engine[$name]
    try {
      $e.Refresh()
      if ($e.HasExited) { continue }
      $row = @{ cpu = [math]::Round($e.TotalProcessorTime.TotalMilliseconds); ws = [math]::Round($e.WorkingSet64 / 1MB, 1); pm = [math]::Round($e.PrivateMemorySize64 / 1MB, 1); t = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1) }
      $samples.Add("$($row.t),$name,$($row.cpu),$($row.ws),$($row.pm)")
      if (-not $first.ContainsKey($name) -and $row.t -gt 90) { $first[$name] = $row }
      $last[$name] = $row
      if (-not $peak.ContainsKey($name) -or $row.pm -gt $peak[$name]) { $peak[$name] = $row.pm }
    } catch { }
  }
  if ($alive -eq 0) { break }
  if ((Get-Date) -gt $deadline) {
    foreach ($name in $procs.Keys) {
      if (-not $procs[$name].HasExited) {
        if ($engine.ContainsKey($name)) { try { $engine[$name].Kill() } catch { } }
        $procs[$name].Kill(); Write-Host "$name hung: killed" -ForegroundColor Red
      }
    }
    break
  }
  Start-Sleep -Seconds 2
}
$samples | Set-Content (Join-Path $work "samples.csv")

# ------------------------------------------------------------------------------------------------ read the logs
$results = @{}; $scriptErrors = @{}; $leaks = @{}; $exit = @{}; $proxy = $null
foreach ($name in $procs.Keys) {
  $text = ""
  foreach ($ext in @("out", "err")) { $f = Join-Path $work "$name.$ext"; if (Test-Path $f) { $text += (Get-Content $f -Raw) + "`n" } }
  $exit[$name] = $procs[$name].ExitCode
  $scriptErrors[$name] = ([regex]::Matches($text, "SCRIPT ERROR")).Count
  $leaks[$name] = ([regex]::Matches($text, "leaked at exit")).Count
  foreach ($line in ($text -split "`n")) {
    if ($line -match "^STRESS RESULT \S+ (\{.*\})\s*$") { $results[$name] = $Matches[1] | ConvertFrom-Json }
    if ($line -match "^STRESS PROXY final (\{.*\})\s*$") { $proxy = $Matches[1] | ConvertFrom-Json }
  }
}

$rows = New-Object System.Collections.Generic.List[object]
function Row([string]$area, [string]$test, [bool]$ok, [string]$measured) { $rows.Add([pscustomobject]@{ Area = $area; Test = $test; Result = $(if ($ok) { "PASS" } else { "FAIL" }); Measured = $measured }) }
function M($r, [string]$key, $default = 0) { if ($null -ne $r -and $null -ne $r.metrics.$key) { return $r.metrics.$key } return $default }
function C($r, [string]$key) { if ($null -ne $r -and $null -ne $r.checks.$key) { return $r.checks.$key } return $null }

$lim = $cfg.limits
$dm = $results["DM"]
$friends = @($cfg.players.PSObject.Properties.Name)
$events = [int](M $dm "host_events")
$dmCpu = if ($last.ContainsKey("DM")) { $last["DM"].cpu } else { 0 }
$netMs = [double](M $dm "net_ms_total")
$perEvent = if ($events -gt 0) { $netMs / $events } else { 0 }
$procPerEvent = if ($events -gt 0) { $dmCpu / $events } else { 0 }

# 1. Long soak
$allOk = $true; $notes = @()
foreach ($name in $procs.Keys) {
  $r = $results[$name]
  $good = ($null -ne $r) -and $r.ok -and $exit[$name] -eq 0 -and $scriptErrors[$name] -eq 0
  if ($name -eq "proxy") { $good = $exit[$name] -eq 0 }
  if (-not $good) { $allOk = $false; $notes += "$name(exit $($exit[$name]), script errors $($scriptErrors[$name]))" }
}
Row "Soak" "every process played to the end" $allOk $(if ($allOk) { "$($procs.Count) processes, $events events, $([math]::Round((M $dm 'seconds'), 0)) s" } else { $notes -join "; " })
Row "Soak" "host CPU per event (Net time)" ($perEvent -le [double]$lim.host_cpu_ms_per_event_max) ("{0:N3} ms/event in Net; whole DM process {1:N2} ms/event ({2} s CPU)" -f $perEvent, $procPerEvent, [math]::Round($dmCpu / 1000))
$growth = 0.0; $gnote = @()
foreach ($name in @("DM") + $friends) {
  if ($first.ContainsKey($name) -and $last.ContainsKey($name)) {
    $g = $last[$name].pm - $first[$name].pm
    if ($g -gt $growth) { $growth = $g }
    $gnote += "$name {0:+0.0;-0.0} MB" -f $g
  }
}
Row "Soak" "memory growth after warm-up (private bytes)" ($growth -le [double]$lim.memory_growth_mb_max) ($gnote -join ", ")
$dmMem = "static {0} -> {1} MB, objects {2} -> {3}" -f (M $dm "mem_first").static_mb, (M $dm "mem_last").static_mb, (M $dm "mem_first").objects, (M $dm "mem_last").objects
Row "Soak" "DM heap and objects (Godot)" $true $dmMem
$leakTotal = 0; foreach ($v in $leaks.Values) { $leakTotal += $v }
Row "Soak" "no ObjectDB leaks at exit" ($leakTotal -eq 0) "$leakTotal processes reported leaks"
$bps = @()
foreach ($who in $friends) {
  $r = $results[$who]; $secs = [double](M $r "seconds" 1)
  $wire = if ($null -ne $proxy -and $null -ne $proxy.$who) { [double]$proxy.$who.down_bytes / [math]::Max(1, $secs) } else { 0 }
  $bps += "{0} {1:N1} KB/s wire, {2:N1} KB/s JSON" -f $who, ($wire / 1024), ([double](M $r "chars_in") / [math]::Max(1, $secs) / 1024)
}
Row "Soak" "bytes per second per friend (DM -> friend)" $true ($bps -join "; ")

# 2. Bad networks
$desyncs = 0; $checksRun = 0; $leaksSeen = 0; $fr = @()
foreach ($who in $friends + @("Sam2")) { $r = $results[$who]; $desyncs += [int](M $r "desyncs"); $checksRun += [int](M $r "desync_checks"); $leaksSeen += [int](M $r "firewall_leaks") }
$hostMax = [double](M $dm "net_ms_max"); $hostP99 = [double](M $dm "net_ms_p99"); $gap = [int](M $dm "frame_gap_ms_max")
Row "Bad networks" "no desync over 150-300 ms, 2-5 % loss, jitter, a 24 KB/s link" ($desyncs -eq 0 -and $checksRun -gt 0) "$checksRun replica checks, $desyncs mismatches"
Row "Bad networks" "the host never freezes" ($hostMax -le [double]$lim.host_net_ms_max -and $gap -le [double]$lim.frame_gap_ms_max) ("Net per frame p99 {0:N1} ms, max {1:N1} ms; longest DM frame gap {2} ms" -f $hostP99, $hostMax, $gap)
$rtts = @(); foreach ($who in $friends) { $r = $results[$who]; $rtts += "$who p50 $(M $r 'rtt_ms_p50') / p95 $(M $r 'rtt_ms_p95') ms" }
Row "Bad networks" "command round trip (click -> applied)" $true ($rtts -join "; ")
$slow = $results["Lee"]
if ($null -ne $proxy) { Row "Bad networks" "slow link (Lee, 24 KB/s)" ([int](M $slow "desyncs") -eq 0 -and $slow.ok) ("queue drops {0}, longest queue {1} ms, round trip p95 {2} ms" -f $proxy.Lee.queue_drops, $proxy.Lee.max_queue_ms, (M $slow "rtt_ms_p95")) }

# 3. Churn
foreach ($who in $friends) {
  $r = $results[$who]
  if ($null -eq $r) { continue }
  foreach ($prop in $r.checks.PSObject.Properties) {
    if ($prop.Name -match "^churn_|_survived$|_after_reconnect$|^reconnects$|^longest_stall$") { Row "Churn" "$who $($prop.Name)" $prop.Value.ok $prop.Value.detail }
  }
}
$late = $results[[string]$cfg.late_joiner]
$lc = C $late "late_join_catch_up"
Row "Churn" "late join after the long first half" ($null -ne $lc -and $lc.ok) $(if ($null -ne $lc) { "$($lc.detail); DM snapshot then $(M $dm 'dm_snapshot_chars_late_join') chars ($(M $dm 'history_events_late_join') events of history), a player's $(M $dm 'player_snapshot_chars_late_join') chars" } else { "no result" })
foreach ($k in @("save_resume", "resume_state_intact", "duplicate_identity")) { $c = C $dm $k; Row "Churn" $k ($null -ne $c -and $c.ok) $(if ($null -ne $c) { $c.detail } else { "not reached" }) }
$piloted = @(); foreach ($prop in $dm.metrics.PSObject.Properties) { if ($prop.Name -like "dm_piloted_*") { $piloted += $prop.Name.Substring(11) } }
Row "Churn" "the DM pilots a dropped friend's hero" ($piloted.Count -gt 0) ("heroes piloted: " + ($piloted -join ", "))

# 4. Desync and firewall
Row "Desync" "every friend's replica matches the host's projection" ($desyncs -eq 0 -and $checksRun -gt 0) "$checksRun checks; DM replica self-checks $(M $dm 'dm_self_checks'), mismatches $(M $dm 'dm_desyncs')"
Row "Firewall" "no DM-only data reaches a player" ($leaksSeen -eq 0) "$leaksSeen markers seen across $($friends.Count + 1) friends' windows"

# 5. Limits
$z = $results["Zed"]
Row "Limits" "malformed, invalid UTF-8, oversized, deeply nested and fuzzed packets" ($null -ne $z -and $z.ok -and [int](M $dm "limits_host_errors") -eq 0) ("host engine errors {0}, net max {1} ms in that phase, refused {2}, problems {3}" -f (M $dm "limits_host_errors"), (M $dm "limits_net_ms_max"), (M $dm "limits_refused"), (M $dm "limits_problems"))
Row "Limits" "flood guard hangs up on a flooding client" ([bool](M $z "flood_disconnected" $false)) ("sent {0}, dropped by the host {1}" -f (M $z "flood_sent"), (M $dm "limits_dropped"))
Row "Limits" "event log growth" $true ("{0} events in the session; DM snapshot {1} chars at the end ({2} events of history), a player's {3} chars" -f $events, (M $dm "dm_snapshot_chars_end"), (M $dm "history_events_end"), (M $dm "player_snapshot_chars_end"))
$errs = @(); foreach ($name in $procs.Keys) { $r = $results[$name]; if ($null -ne $r -and [int](M $r "engine_errors") -gt 0) { $errs += "$name $(M $r 'engine_errors')" } }
Row "Limits" "no engine errors anywhere" ($errs.Count -eq 0) $(if ($errs.Count -eq 0) { "none" } else { $errs -join ", " })

$rows | Format-Table -AutoSize -Wrap | Out-String -Width 400 | Write-Host
$report = @{ work = $work; rows = $rows; results = $results; proxy = $proxy; cpu = $last; first = $first; peak_private_mb = $peak }
$report | ConvertTo-Json -Depth 12 | Set-Content (Join-Path $work "report.json")
$failed = @($rows | Where-Object { $_.Result -eq "FAIL" }).Count
if ($failed -gt 0 -or $Keep) { Write-Host "Logs, samples and report.json kept in $work" } else { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
if ($failed -gt 0) { Write-Host "STRESS CAMPAIGN: $failed row(s) failed" -ForegroundColor Red; exit 1 }
Write-Host "STRESS CAMPAIGN PASSED" -ForegroundColor Green
exit 0
