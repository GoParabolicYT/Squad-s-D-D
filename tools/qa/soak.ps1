<#
.SYNOPSIS
  Lantern's performance and soak test of the table (plan item D2-SYS-65). Works on a PRIVATE COPY of the project (never touches the
  live .godot cache, never copies campaign/ or .git/), so it is safe to run while other sessions are editing. It needs a real
  window and a quiet machine: other Godot windows share the GPU and distort the frame times (the report says how many were running).
.EXAMPLE
  ./tools/qa/soak.ps1 -Quick                       # 2 minutes at High, 1440p: is the table inside the frame-time budget?
  ./tools/qa/soak.ps1 -Quick -Tier low -Size 1366x768   # the weakest-laptop check: Low tier, 30 fps target
  ./tools/qa/soak.ps1 -Minutes 30                  # the full 30-minute soak (frame times AND leaks)
  ./tools/qa/soak.ps1 -Quick -Tier both            # High at 2560x1440, then Low at 1366x768
.NOTES
  Output: $env:TEMP\lantern_soak\out\ (soak_<tier>.txt = the run's console output, soak_<tier>.csv = one row per second).
  The report goes to docs/qa/soak_<date>.md of the project (numbers and machine facts only, no story, no names), unless -NoReport.
  Exit code 0 = every run PASSED, 1 = at least one run FAILED, 2 = the run could not be set up.
  The map is the sample dungeon with extra monsters unless -Scene names a saved scene file (the DM's own maps are in campaign/interiors).
  -Scene copies only that file and the model folders it names into the PRIVATE copy under $env:TEMP, and removes them from the copy
  afterwards; nothing about a campaign map is written to the project or to the report (the report has counts only).
  Pass -Ghouls to change how many extra monsters are added.
#>
param(
  [switch]$Quick,                       # 2 minutes (the default when neither -Quick nor -Minutes is given)
  [double]$Minutes = 0,                 # the full soak is -Minutes 30
  [ValidateSet("low", "medium", "high", "ultra", "both")][string]$Tier = "high",
  [string]$Size = "",                   # e.g. 2560x1440; default is 2560x1440 at High and 1366x768 at Low
  [int]$Ghouls = 12,
  [ValidateSet("map", "close")][string]$View = "map",
  [ValidateSet("demo", "screen", "net")][string]$Target = "demo",   # demo = the table demo; screen = the real table screen as a practice table (HUD included); net = see -Bots
  [int]$Bots = 0,                       # 1 to 6 bot players (headless processes over real UDP) at a hosted table: the target becomes net, and one bot pulls its cable once
  [string]$Mirror = "",                 # a private copy to use (default: $env:TEMP\lantern_soak\mirror)
  [string]$Scene = "",                  # a saved scene (lantern.scene file) to measure instead of the sample dungeon, e.g. the DM's clearing map
  [switch]$NoReport,
  [switch]$Combat,                      # start a fight a quarter of the way in and send a combat turn every 8 s; reports the host's time and bytes per turn (battle P0: a turn resyncs everyone)
  [switch]$KeepScene,                   # keep the copied scene and its monster models in the private copy between runs, so the next run does not re-import them (a first import under load takes minutes)
  [string]$Godot = $env:LANTERN_GODOT
)
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Godot) { $Godot = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64.exe" }
$GodotConsole = $Godot -replace '\.exe$', '_console.exe'
if (-not (Test-Path $GodotConsole)) { $GodotConsole = Join-Path $env:USERPROFILE "Desktop\Game Design\_Godot\Godot_v4.7.2-stable_win64_console.exe" }
if (-not (Test-Path $GodotConsole)) { Write-Error "Godot console exe not found (set LANTERN_GODOT)"; exit 2 }
$base = Join-Path $env:TEMP "lantern_soak"
if (-not $Mirror) { $Mirror = Join-Path $base "mirror" }
$out = Join-Path $base "out"
New-Item -ItemType Directory -Force $Mirror, $out | Out-Null
Remove-Item "$out\*" -Recurse -Force -ErrorAction SilentlyContinue

$seconds = 120
if ($Minutes -gt 0) { $seconds = [int]($Minutes * 60) }

# Private copy, incremental. Left out: the history, the DM's campaign folder, the copy's own import cache, the git-ignored hq
# libraries and the 8K hero copies (the table plays the native 4K models; the hq libraries are not on the table).
$skipDirs = @("$root\.git", "$root\campaign", "$root\assets\hq", "$Mirror\.godot", "$Mirror\assets\hq")
if ($KeepScene) { $skipDirs += "$Mirror\campaign" }   # /MIR would otherwise purge the kept scene copy
robocopy $root $Mirror /MIR /XD $skipDirs /XF "*.tmp" "*_8k*" /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { Write-Error "mirror copy failed (robocopy $LASTEXITCODE)"; exit 2 }
$sceneArg = ""
$ghoulModel = ""
$campaignInMirror = Join-Path $Mirror "campaign"
if (-not $KeepScene) { Remove-Item $campaignInMirror -Recurse -Force -ErrorAction SilentlyContinue }   # a copy keeps campaign files between runs only with -KeepScene
if ($Scene) {
  $scenePath = if ([System.IO.Path]::IsPathRooted($Scene)) { $Scene } else { Join-Path $root $Scene }
  if (-not (Test-Path $scenePath)) { Write-Error "scene file not found: $Scene"; exit 2 }
  $destScene = Join-Path $campaignInMirror "scene_under_test"
  New-Item -ItemType Directory -Force $destScene | Out-Null
  Copy-Item $scenePath (Join-Path $destScene "scene.json")
  $sceneJson = Get-Content $scenePath -Raw | ConvertFrom-Json
  foreach ($tok in @($sceneJson.tokens)) {
    $mdl = [string]$tok.model
    if ($mdl -like "res://*" -and $mdl -like "*/*") {
      if (-not $ghoulModel) { $ghoulModel = $mdl }
      $rel = ($mdl -replace '^res://', '') -replace '/', '\'
      $srcDir = Split-Path -Parent (Join-Path $root $rel)
      $dstDir = Split-Path -Parent (Join-Path $Mirror $rel)
      if ((Test-Path $srcDir) -and -not (Test-Path $dstDir)) { robocopy $srcDir $dstDir /E /NFL /NDL /NJH /NJS /NP | Out-Null }
    }
  }
  $sceneArg = ($destScene -replace '\\', '/') + "/scene.json"
}
# The import goes through the machine-wide limiter (tools/qa/godot_import.ps1: two at a time), so a soak never adds to an import storm.
$limiter = Join-Path $PSScriptRoot "godot_import.ps1"
if (Test-Path $limiter) { & $limiter -Project $Mirror -Godot $GodotConsole 2>&1 | Out-Null }
else { & $GodotConsole --headless --path $Mirror --import 2>&1 | Out-Null }

function Get-OtherGodot {
  @(Get-CimInstance Win32_Process -Filter "Name like 'Godot%'" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID }).Count
}

function Read-Kv([string]$line) {
  $d = @{}
  foreach ($m in [regex]::Matches($line, '(\w+)=("[^"]*"|\S+)')) { $d[$m.Groups[1].Value] = $m.Groups[2].Value.Trim('"') }
  return $d
}

$tiers = if ($Tier -eq "both") { @("high", "low") } else { @($Tier) }
$results = @()
$anyFail = $false
foreach ($t in $tiers) {
  $winSize = $Size
  if (-not $winSize) { $winSize = if ($t -eq "low") { "1366x768" } else { "2560x1440" } }
  $csv = "$out\soak_$t.csv"
  $log = "$out\soak_$t.txt"
  $env:SOAK_TIER = $t; $env:SOAK_SIZE = $winSize; $env:SOAK_SECONDS = "$seconds"; $env:SOAK_GHOULS = "$Ghouls"
  $env:SOAK_VIEW = $View; $env:SOAK_OUT = $csv
  $env:SOAK_SCENE = $sceneArg
  $env:SOAK_TARGET = $Target
  $env:SOAK_COMBAT = if ($Combat) { "1" } else { "0" }
  $env:SOAK_GHOUL_MODEL = if ($Scene) { $ghoulModel } else { "" }   # the extra monsters wear the scene's own monster model
  $noisyBefore = Get-OtherGodot
  Write-Host ("SOAK {0}: {1} s at {2}, {3} extra monsters, {4} other Godot process(es) running" -f $t, $seconds, $winSize, $Ghouls, $noisyBefore)
  $e = New-TemporaryFile
  $botProcs = @()
  $codeFile = "$out\invite_$t.txt"
  if ($Bots -gt 0) {
    $env:SOAK_TARGET = "net"; $env:SOAK_BOTS = "$Bots"; $env:SOAK_CODE_FILE = $codeFile
    Remove-Item $codeFile -ErrorAction SilentlyContinue
  } else {
    Remove-Item Env:SOAK_BOTS -ErrorAction SilentlyContinue; Remove-Item Env:SOAK_CODE_FILE -ErrorAction SilentlyContinue
  }
  $p = Start-Process -FilePath $GodotConsole -ArgumentList @("--path", "`"$Mirror`"", "res://tools/qa/soak.tscn", "--", "--profile=test-soak-dm") `
    -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError $e.FullName
  $null = $p.Handle   # without this, PowerShell loses the exit code
  if ($Bots -gt 0) {
    $seatsOf = @(@{ n = "Sam"; s = "avander" }, @{ n = "Kim"; s = "brisky" }, @{ n = "Lee"; s = "itachi" }, @{ n = "Ash"; s = "greythorn" }, @{ n = "Ren"; s = "vax" }, @{ n = "Mo"; s = "hero6" })
    for ($i = 0; $i -lt [Math]::Min($Bots, 6); $i++) {
      $b = $seatsOf[$i]
      $bargs = @("--headless", "--path", "`"$Mirror`"", "res://tools/qa/soak_bot.tscn", "--", "--profile=test-soak-$($b.n.ToLower())", "--name=$($b.n)", "--seat=$($b.s)", "--code-file=$codeFile", "--seconds=$($seconds + 30)")
      if ($i -eq 1) { $bargs += "--drop" }   # the second bot pulls its own cable once and must come back to its seat
      $bp = Start-Process -FilePath $GodotConsole -ArgumentList $bargs -NoNewWindow -PassThru -RedirectStandardOutput "$out\bot_$($b.n)_$t.txt" -RedirectStandardError "$out\bot_$($b.n)_$t.err"
      $null = $bp.Handle
      $botProcs += [pscustomobject]@{ name = $b.n; seat = $b.s; proc = $bp }
    }
  }
  $p.WaitForExit()
  foreach ($bp in $botProcs) { if (-not $bp.proc.WaitForExit(150000)) { Stop-Process -Id $bp.proc.Id -Force -ErrorAction SilentlyContinue; $bp | Add-Member -NotePropertyName hung -NotePropertyValue $true } }
  Get-Content $e.FullName | Add-Content $log; Remove-Item $e.FullName
  $noisyAfter = Get-OtherGodot
  $lines = @(Get-Content $log)
  $main = $lines | Where-Object { $_ -like "SOAK target=*" } | Select-Object -First 1
  $verdict = ($lines | Where-Object { $_ -like "SOAK_VERDICT*" } | Select-Object -First 1)
  # A snapshot of the live folder can catch a half-written file: a parse error at startup (an autoload that did not compile, a script that did not load)
  # means the run measured a game that is not the real one. Count those lines in the host and bot logs and mark the run INVALID.
  $startupPattern = "Failed to instantiate an autoload|SCRIPT ERROR: Parse Error|Failed to load script"
  $startupBad = @($lines | Where-Object { $_ -match $startupPattern }).Count
  foreach ($bp in $botProcs) { $startupBad += @(@(Get-Content "$out\bot_$($bp.name)_$t.err" -ErrorAction SilentlyContinue) | Where-Object { $_ -match $startupPattern }).Count }
  if ($startupBad -gt 0) { Write-Host "INVALID RUN: $startupBad parse/load error line(s) at startup: the copy held a half-written file, so these numbers are not the real game's. Run it again." -ForegroundColor Yellow; $anyFail = $true }
  $r = [ordered]@{ tier = $t; size = $winSize; exit = $p.ExitCode; noisy = [Math]::Max($noisyBefore, $noisyAfter); verdict = $verdict; startup_bad = $startupBad }
  if ($main) {
    $r.main = Read-Kv $main
    $r.mem = Read-Kv ($lines | Where-Object { $_ -like "SOAK_MEMORY*" } | Select-Object -First 1)
    $r.work = Read-Kv ($lines | Where-Object { $_ -like "SOAK_WORK*" } | Select-Object -First 1)
    $r.gpu = Read-Kv ($lines | Where-Object { $_ -like "SOAK_GPU*" } | Select-Object -First 1)
    $r.map = Read-Kv ($lines | Where-Object { $_ -like "SOAK_MAP*" } | Select-Object -First 1)
    $r.scene = Read-Kv ($lines | Where-Object { $_ -like "SOAK_SCENE props=*" } | Select-Object -First 1)
    $r.minutes = @($lines | Where-Object { $_ -like "SOAK_MINUTE*" })
    $r.hitches = @($lines | Where-Object { $_ -like "SOAK_HITCH*" })
    $r.errors = @($lines | Where-Object { $_ -like "SOAK_ERROR*" })
    $r.overlay = @($lines | Where-Object { $_ -like "SOAK_OVERLAY*" })
    $r.net = Read-Kv ($lines | Where-Object { $_ -like "SOAK_NET*" } | Select-Object -First 1)
    $r.state = Read-Kv ($lines | Where-Object { $_ -like "SOAK_STATE*" } | Select-Object -First 1)
    $r.combat = Read-Kv ($lines | Where-Object { $_ -like "SOAK_COMBAT started=*" } | Select-Object -First 1)
    $r.bots = @()
    foreach ($bp in $botProcs) {
      $bl = @(Get-Content "$out\bot_$($bp.name)_$t.txt" -ErrorAction SilentlyContinue) + @(Get-Content "$out\bot_$($bp.name)_$t.err" -ErrorAction SilentlyContinue)
      $st = Read-Kv (($bl | Where-Object { $_ -like "SOAKBOT_STATE*" } | Select-Object -Last 1) + "")
      $done = ($bl | Where-Object { $_ -like "SOAKBOT_DONE*" } | Select-Object -Last 1)
      $bad = @($bl | Where-Object { $_ -match "SCRIPT ERROR|leaked at exit|^ERROR" }).Count
      $r.bots += [pscustomobject]@{ name = $bp.name; hash = $st.hash; party = $st.party; sent = $st.moves_sent; refused = $st.refused; rejoined = $st.rejoined; done = "$done"; errors = $bad; hung = [bool]$bp.hung; exit = $bp.proc.ExitCode }
    }
    if ($Bots -gt 0) {
      $dmHash = $r.state.hash
      $bad = @($r.bots | Where-Object { -not $_.hash -or $_.hash -ne $dmHash -or $_.errors -gt 0 -or $_.hung -or $_.exit -ne 0 })
      $r.desync = $bad.Count
      foreach ($b in $r.bots) { Write-Host ("  bot {0}: {1}; moves sent {2}, refused {3}, rejoined {4}, state {5}" -f $b.name, ($b.done -replace '^SOAKBOT_DONE\s*', ''), $b.sent, $b.refused, $b.rejoined, $(if ($b.hash -eq $dmHash) { "SAME as the host" } else { "DIFFERENT from the host" })) }
      if ($bad.Count -gt 0) { $anyFail = $true }
    }
    Write-Host ($main)
    Write-Host ($lines | Where-Object { $_ -like "SOAK_MEMORY*" })
    Write-Host $verdict
  } else {
    Write-Host "soak run produced no result (exit $($p.ExitCode)); see $log" -ForegroundColor Red
    $lines | Where-Object { $_ -like "SOAK_SETUP_FAILED*" -or $_ -match "^(SCRIPT )?ERROR" } | Select-Object -First 8 | ForEach-Object { Write-Host $_ }
    $r.setup_failed = $true
  }
  if ($p.ExitCode -ne 0) { $anyFail = $true }
  $results += [pscustomobject]$r
}

if (-not $NoReport) {
  $day = Get-Date -Format "yyyy-MM-dd"
  $stamp = Get-Date -Format "HH:mm"
  $report = Join-Path $root "docs\qa\soak_$day.md"
  $gpu = ($results | Where-Object { $_.gpu } | Select-Object -First 1).gpu.adapter
  $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
  $ram = [Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
  $first = $results | Where-Object { $_.map } | Select-Object -First 1
  $mapText = "Map: the sample dungeon plus $Ghouls extra monsters (a stand-in), view '$View'."
  if ($first -and $first.scene) {
    $s = $first.scene
    $mapText = "Map: a saved scene ($($s.props) props, $($s.terrain) terrain areas, $($s.lights) lights, $($s.cols) x $($s.rows) cells, $($first.map.tokens) tokens in play, $Ghouls of them added monsters), view '$View'."
  }
  $sb = New-Object System.Text.StringBuilder
  if (-not (Test-Path $report)) {
    [void]$sb.AppendLine("# Soak and performance runs, $day")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("Plan item D2-SYS-65. Numbers only. Tool: ``tools/qa/soak.ps1`` (scene ``tools/qa/soak.tscn``). Budgets: High = p95 16.7 ms and p99 33.3 ms (60 fps, docs/data/art_direction.json); Low = p95 33.3 ms and p99 50 ms (30 fps on the weakest laptop). A run of 10 minutes or more also judges leaks (nodes, objects, orphans, video and process memory per minute).")
    [void]$sb.AppendLine("")
  }
  [void]$sb.AppendLine("## Run at $stamp")
  [void]$sb.AppendLine("")
  [void]$sb.AppendLine("Machine: $gpu; $cpu; $ram GB RAM. $mapText Seed fixed, so runs do the same work.")
  [void]$sb.AppendLine("")
  # What the copy's StateStore does decides what the report may say: opt-in strict (--strict-store) means no deep copy per command.
  $storeFile = Join-Path $Mirror "core\state\state_store.gd"
  $strictOptIn = (Test-Path $storeFile) -and ((Get-Content $storeFile -Raw) -match 'strict_default\s*:=\s*"--strict-store"')
  if ($strictOptIn) {
    [void]$sb.AppendLine("Binary: the Godot console build (a debug run). ``StateStore.strict`` is OFF in this run (the private copy's store has it opt-in, ``--strict-store``), so command costs are the table's own; a debug build is still slower than a release export.")
  } else {
    [void]$sb.AppendLine("Binary: the Godot console build (a debug run). Its numbers INCLUDE ``StateStore.strict``, which deep-copies and compares the whole table state on every command (about 90 to 100 ms per command with the interiors pack); a release export does not pay that, so treat command-time hitches here as an upper bound until the strict check is opt-in.")
  }
  [void]$sb.AppendLine("")
  [void]$sb.AppendLine("| Tier | Window | Seconds | fps | p50 ms | p95 ms | p99 ms | max ms | >33 ms | >50 ms | VRAM MB | Errors | Other Godot procs | Verdict |")
  [void]$sb.AppendLine("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
  foreach ($r in $results) {
    if ($r.setup_failed) { [void]$sb.AppendLine("| $($r.tier) | $($r.size) | - | - | - | - | - | - | - | - | - | - | $($r.noisy) | SETUP FAILED |"); continue }
    $m = $r.main; $mem = $r.mem; $w = $r.work
    $v = ($r.verdict -replace '^SOAK_VERDICT\s*', '')
    if ($r.startup_bad -gt 0) { $v = "INVALID (startup parse errors: $($r.startup_bad)); $v" }
    [void]$sb.AppendLine("| $($r.tier) | $($m.window) | $($m.seconds) | $($m.fps) | $($m.p50) | $($m.p95) | $($m.p99) | $($m.max) | $($m.over33ms) | $($m.over50ms) | $($mem.vram_mb) | $($w.errors) | $($r.noisy) | $v |")
  }
  [void]$sb.AppendLine("")
  foreach ($r in $results) {
    if ($r.setup_failed) { continue }
    $mem = $r.mem; $w = $r.work
    [void]$sb.AppendLine("- **$($r.tier)**: nodes $($mem.nodes), objects $($mem.objects), orphan nodes max $($mem.orphans_max), draw calls max $($mem.draw_calls_max), process memory $($mem.static_mb) MB; growth per minute: nodes $($mem.d_nodes), objects $($mem.d_objects) (the host's event log grew by $($mem.d_events) events a minute, one stored object each; beyond the log: $($mem.d_objects_beyond_log)), orphans $($mem.d_orphans), VRAM $($mem.d_vram_mb) MB, process $($mem.d_static_mb) MB (judged: $($mem.judged)). Work done: $($w.moves_ok) moves accepted, $($w.moves_refused) refused, $($w.hp_changes) hit point changes, $($w.reveals) reveals.")
    if ($r.combat -and $r.combat.turns) { [void]$sb.AppendLine("  - Combat turns ($($r.tier)): $($r.combat.turns) turns, host time per turn avg $($r.combat.host_ms_avg) ms (max $($r.combat.host_ms_max) ms), $($r.combat.events_per_turn_avg) events per turn, bytes the host sent in the 1.5 s after a turn beyond its usual traffic: avg $($r.combat.bytes_per_turn_avg), max $($r.combat.bytes_per_turn_max) (rough).") }
    foreach ($h in ($r.hitches | Select-Object -First 6)) { [void]$sb.AppendLine("  - $h") }
    foreach ($er in ($r.errors | Select-Object -First 6)) { [void]$sb.AppendLine("  - $er") }
  }
  if (($results | Measure-Object -Property noisy -Maximum).Maximum -gt 0) {
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("Noise: other Godot processes were running during at least one run, so these frame times are an UPPER bound (they share the GPU and CPU). A clean verdict needs the machine quiet.")
  }
  [void]$sb.AppendLine("")
  Add-Content -Path $report -Value $sb.ToString() -Encoding utf8
  Write-Host "report: $report"
}
if (-not $KeepScene) { Remove-Item $campaignInMirror -Recurse -Force -ErrorAction SilentlyContinue }
if ($results | Where-Object { $_.setup_failed }) { exit 2 }
if ($anyFail) { Write-Host "SOAK: FAILED (see $out)" -ForegroundColor Yellow; exit 1 }
Write-Host "SOAK: PASSED" -ForegroundColor Green; exit 0
