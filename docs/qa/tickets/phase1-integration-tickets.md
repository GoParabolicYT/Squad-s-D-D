# phase1 integration tickets (2026-12-06 ~04:35)

Exact lines for other streams' files, for the orchestrator to route. Everything on phase1's side is done and tested.

## 1. heroes: sheet buttons roll on the DM's PC (ui/screens/sheet/sheet_link.gd, hero_links.gd)

Uses `Net.sheet_roll(request)` and `Net.sheet_rolled(request, result)` (services/net_service.gd). When called on the DM's PC it returns the result at once. On a player's PC it returns `{"pending": true}`, and `sheet_rolled` brings the result. It returns `{}` when there's no table or for ability scores; the sheet then keeps its local roll.

hero_links.gd, in `current()` after `l.use_table()`:
```gdscript
		l.roller = HeroLinks.table_roll
```
and add:
```gdscript
static func table_roll(request: Dictionary) -> Dictionary:
	var r := Net.sheet_roll(request)
	return r if not r.is_empty() else RollHook.provisional_roll(request)
```
sheet_link.gd:
- in `use_table()`, after `store.changed.connect(_on_changed)`:
  ```gdscript
	if not Net.sheet_rolled.is_connected(_on_net_rolled):
		Net.sheet_rolled.connect(_on_net_rolled)
  ```
- in `_drop_store()`:
  ```gdscript
	if Net.sheet_rolled.is_connected(_on_net_rolled):
		Net.sheet_rolled.disconnect(_on_net_rolled)
  ```
- in `roll()`, right after `var result: Dictionary = ...`:
  ```gdscript
	if bool(result.get("pending", false)):
		return result  # rolled on the DM's PC: _on_net_rolled shows it when it comes back
  ```
- and add:
  ```gdscript
func _on_net_rolled(request: Dictionary, result: Dictionary) -> void:
	last_result = result
	rolled.emit(request, result)
	Bus.toast("%s: %d   [%s]" % [request.get("label", "Roll"), int(result.get("total", 0)), result.get("notation", "")], Bus.INFO)
  ```
- On the DM's PC, `Net.sheet_roll` also emits `sheet_rolled`. So `roll()` should return without its own toast whenever the roller isn't provisional, or the toast shows twice. Simplest: guard the toast with `if not quiet and bool(result.get("provisional", true))`.

## 2. ui_table: combat dice in everyone's recent rolls (ui/screens/game_table/game_table_screen.gd ~line 201)

After `var dice: CombatDice = CombatDice.new(Net.host.dice) if ... else null`:
```gdscript
	if dice != null:
		dice.rolled.connect(Net.note_combat_roll)
```
CombatReactions' own dice are already connected in NetService.

## 3. table: the world effects on every TableView (game/table/table_view.gd, end of `_ready()`)

```gdscript
	WorldFxView.attach(self)  # the DM's world powers and the sky (game/powers); idempotent
```
Today `ui/app.gd` attaches it whenever a TableScreen route opens. This line covers every other TableView.

## 4. Sky API for looks, audio, table and world

- **Read:** `PowersModule.sky(state, map_id)` returns `{"map", "region", "indoors", "hour" 0..24, "phase" dawn|day|dusk|night, "weather": {kind, intensity, wind, lightning} ({} = clear), "pattern": {kind, period_s, elapsed_s, base} ({} = steady), "source" story|dm|"", "flow_rate", "label"}`. A map with no sky yet has `source` `""`, and keeps its own look.
- **Events:** after any of `PowersModule.SKY_EVENTS`, re-read `sky()`. They are:
  - `powers.sky.changed` (the DM set it; undoable);
  - `powers.sky.defaulted` (the story's sky applied the first time a map is on the table; ambient);
  - `powers.sky.ticked` (time flow, weather patterns, and the calendar moving the clock; ambient);
  - `powers.weather.changed`, `powers.time.flowed`, `calendar.clock.advanced`.
- **Weather kinds:** "", rain, storm, snow, blizzard, fog, ash, embers, leaves, fireflies, blood_rain, spores.
- **Regions** (from the story file): greenhaven_meadows, greenhaven_road, greenhaven_woods, greenhaven_hills, silverstream, and indoors_* (inn, house, cave). For indoors_* regions the map's own lighting applies.
- **Commands (DM):**
  - `powers.sky.set {map, sky: {hour | phase, region?, pattern?: {kind, period_s}}, weather?}`;
  - `powers.time.flow {rate}` (game minutes per real minute).
- **Interim look:** until the looks stream blends its own, WorldFxView applies the nearest `environment_presets.json` preset for outdoor maps (`SkyMath.table_preset`) and adds extra darkness late at night.
- **table:** for outdoor maps, the table screen's "Light and time of day" picker should send `powers.sky.set {map, sky: {phase}}` instead of `MAP_UPDATE environment`, so the story's and the DM's sky stay one system. Indoor maps keep `MAP_UPDATE`.
- **overland (world):** the overland isn't a table map. If it needs its own sky I can add region-keyed entries (`"region:<id>"`): tell me the ids.
- **audio:** compare the old and new `phase` and weather `kind` after `SKY_EVENTS`.

## 5. Notes for QA and release

- `StateStore.strict` is now opt-in: the test runner sets `StateStore.strict_default = true`, and `--strict-store` turns it on anywhere else. Soak and rehearsal numbers from the console exe are no longer inflated.
- ENet keeps a silent peer 20–45 s (it was 4–15 s), connecting gets 25 s, and the host's hello timer ignores stalls. test_online stalls each side for 10 s over real sockets with nobody dropped.
- The day-2 rehearsal wants a mirror with `--with=campaign`. It falls back to DM-set sky and default ghouls without it.

## 6. Found while testing (05:00-06:10)

- **tools/dev/mirror_test.sh: stale class cache.** The import-skip optimization meant a class added after a mirror was made never reached its `global_script_class_cache.cfg`. Scenes then failed with "Identifier X not declared" (seen for EnemySpawner, AudioPlace, SettingsMigration and ShopModule). Fixed: when the set of `class_name` declarations changes, the cache is dropped and the import pass runs (stamp: `.godot/lantern_classes.md5`). Any helper with old mirrors benefits on its next run.
- **battle: CombatRunner didn't parse at ~05:40.** core/combat/combat_runner.gd had a parse error that broke core/modules.gd, so every fresh mirror failed. My suites ran in the 04:40 snapshot instead.
- **battle: test_combat_net leaks.** `test_combat_net.gd::test_turns_and_blows_reach_players_as_small_deltas` leaks 44 objects at exit (11 GDScript and 31 RefCounted: the ADR 0006 pattern). Its 25 ms timing assert also fails under load (87.8 ms).
- **phase1: roll dialog leak fixed.** turn_queue.gd's "Roll for it" dialog leaked a LineEdit or CheckBox it built but never added. Both now always join the dialog and are hidden when they don't apply.
