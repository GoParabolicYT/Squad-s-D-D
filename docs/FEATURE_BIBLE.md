# LANTERN — The 5e Feature Bible

Every D&D 5e mechanic, table practice and virtual-tabletop standard the tool must handle, each one tagged with the phase that builds it.
This is the "research everything about D&D" deliverable. Nothing ships as v1.0 until every ★ line is checked.

**Legend**
- ★ **Core**: must be in v1.0
- ◆ **Should**: v1.0 unless it threatens a deadline
- ✧ **Stretch**: after v1.0
- `P1`–`P10`: the phase in [MASTER_PLAN.md](MASTER_PLAN.md) that delivers it
- `2014` / `2024`: the rule differs between the 2014 and 2024 (5.5e) rulebooks, and the app supports both through the **Ruleset** switch

---

## 0. Sources & licensing (read first)

- **Rules text built into the app:** *System Reference Document 5.2.1* (2024 rules) and *SRD 5.1* (2014 rules). Both are CC-BY-4.0 and free to use with attribution. They include all 12 classes (one subclass each), 9 species, a starter set of backgrounds and feats, and hundreds of spells, magic items and monsters.
- **Attribution:** a Credits/About screen carries the required CC-BY-4.0 notice crediting Wizards of the Coast LLC.
- **Everything else** from books your group owns (more subclasses, species, monsters, spells) goes into your *private* content pack through the Homebrew Editor (P4). The app itself ships **no** non-SRD book text.
- **Naming:** private group use needs nothing special. If the app is ever shared publicly, keep "D&D"/"Dungeons & Dragons" out of its name and logo; "compatible with fifth edition" is the accepted phrasing.

---

## A. The d20 core
- [ ] ★ P4/P6 d20 Tests: ability checks, saving throws, attack rolls
- [ ] ★ P6 Advantage/disadvantage: never stacks, and any adv + any dis = straight roll. The roll card lists every source
- [ ] ★ P4 Proficiency bonus by level (+2 → +6); Expertise (double); half proficiency (Jack of All Trades)
- [ ] ★ P6 DC quick-picker: Very Easy 5 · Easy 10 · Medium 15 · Hard 20 · Very Hard 25 · Nearly Impossible 30
- [ ] ★ P4 Passive scores (10 + mod, ±5 for adv/dis)
- [ ] ★ P6 Contests / opposed checks (incl. vs a hidden NPC roll)
- [ ] ★ P6 Group checks (succeeds if half or more succeed)
- [ ] ★ P6 Help action / working together
- [ ] ★ P6 Inspiration `2014` / Heroic Inspiration `2024`: grant, hold, spend, reroll flow
- [ ] ★ P6 Natural 20 / natural 1 on attack rolls; house-rule toggles for crit/fumble on checks and saves (P9)
- [ ] ◆ P8 Critical-hit variants: double dice (default), max + roll, double total
- [ ] ★ P4 Generic die-effect primitives: *add a die* (Bless, Guidance, Bardic Inspiration), *subtract a die* (Bane), *reroll* (Lucky), *replace* (Portent-style), *floor* (Reliable Talent: d20 ≤ 9 counts as 10), *add half proficiency* (Remarkable Athlete-style)

## B. Abilities, skills, proficiencies
- [ ] ★ P4 Six abilities, scores 1–30, modifier table
- [ ] ★ P4 18 skills with default abilities; ★ P6 the DM can call a skill with a different ability (e.g. *Strength (Intimidation)*)
- [ ] ★ P4 Saving-throw proficiencies by class
- [ ] ★ P4 Armor/weapon/tool proficiencies; penalties for non-proficient armor
- [ ] ◆ P4 Tool + skill synergy `2024`
- [ ] ★ P4 Languages, standard and rare, plus **custom world languages**. These feed language-aware chat (P9)
- [ ] ★ P5 Carrying capacity, push/drag/lift; encumbrance variants (off / simple / variant)
- [ ] ◆ P7 Jumping (long/high from Str), climbing, swimming, holding breath, suffocation

## C. Character creation & origins
- [ ] ★ P5 Species/Race (label follows the ruleset): size, speed, traits, senses, resistances
- [ ] ★ P4 Subraces/lineages `2014`, species options `2024`
- [ ] ★ P4 12 classes with full 1–20 progression; subclasses (SRD: 1 each, the rest via homebrew)
- [ ] ★ P5 Backgrounds. `2024`: ability increases (+2/+1 or +1/+1/+1), an Origin feat, skills, tool, equipment-or-gold. `2014`: skills, tools, languages, feature
- [ ] ★ P5 Ability generation: Standard Array, Point Buy (27), 4d6 drop lowest (**host-rolled and logged**, so it can't be faked), Manual (needs DM approval). The DM chooses which methods are allowed
- [ ] ★ P4 Feats: Origin, General, Fighting Style, Epic Boon; prerequisites; ASI as a feat `2024`
- [ ] ★ P5 Starting equipment vs starting gold
- [ ] ★ P5 Personality, ideals, bonds, flaws, backstory, appearance, age/height/weight; alignment (optional field)
- [ ] ★ P5 Multiclassing: prerequisites, proficiencies gained, merged spell-slot table
- [ ] ★ P5 Level-up wizard: HP (roll or fixed average, DM's choice), features, subclass, ASI/feat, spells, cantrip scaling
- [ ] ★ P5/P8 XP or milestone levelling (DM toggle); XP table
- [ ] ◆ P2 Character portability between campaigns

## D. Hit points, healing, dying
- [ ] ★ P5 Max HP, current, temporary HP (temp HP doesn't stack; the higher value wins)
- [ ] ★ P5 Hit Dice per class: spend on a short rest; regain on a long rest (`2014` half, `2024` all)
- [ ] ★ P4 Damage pipeline: immunity → resistance (½) → vulnerability (×2), applied in rules order, with the math shown
- [ ] ★ P4 13 damage types: acid, bludgeoning, cold, fire, force, lightning, necrotic, piercing, poison, psychic, radiant, slashing, thunder
- [ ] ◆ P4 Magical vs non-magical B/P/S resistance (`2014` monsters)
- [ ] ★ P8 0 HP → Unconscious; death saves (3 successes / 3 failures; nat 20 = 1 HP; nat 1 = 2 failures; damage at 0 = 1 failure, crit = 2)
- [ ] ★ P8 Massive-damage instant death
- [ ] ★ P8 Stabilize (Medicine DC 10, Spare the Dying); a stable creature regains 1 HP after 1d4 hours
- [ ] ★ P8 Knock out instead of kill (melee)
- [ ] ◆ P4 Max-HP reduction effects
- [ ] ✧ P9 Lingering injuries (as a DM table)

## E. Conditions & states
- [ ] ★ P4 All 15 conditions with full mechanics and reminder text: Blinded, Charmed, Deafened, Exhaustion, Frightened, Grappled, Incapacitated, Invisible, Paralyzed, Petrified, Poisoned, Prone, Restrained, Stunned, Unconscious
- [ ] ★ P4 Exhaustion `2014` (6 escalating levels) vs `2024` (−2 per level to d20 Tests, −5 ft speed per level, death at 6)
- [ ] ★ P8 Durations: rounds / minutes / until save (end-of-turn save prompts) / until dispelled. Auto-expire
- [ ] ★ P4 Condition immunities
- [ ] ★ P9 **Custom conditions**: the DM defines a name, icon, rules text and any mechanical effects
- [ ] ★ P7 Condition icons and auras on 3D tokens; hover shows the rules text
- [ ] ★ P5 Concentration as a tracked state linked to its spell's effects
- [ ] ★ P4/P8 Other states: Hidden, Surprised, Flying/Hovering, Mounted, Bloodied (≤ ½ HP), Dead, Stable, Raging, Wild-Shaped, Polymorphed

## F. Actions & the action economy
- [ ] ★ P8 Per turn: Action, Bonus Action, Reaction (once per round), Movement, one free object interaction, shown as pips on the HUD
- [ ] ★ P4 `2024` actions: Attack, Dash, Disengage, Dodge, Help, Hide, Influence, Magic, Ready, Search, Study, Utilize
- [ ] ★ P4 `2014` actions: Attack, Cast a Spell, Dash, Disengage, Dodge, Help, Hide, Ready, Search, Use an Object
- [ ] ★ P8 Ready: trigger text + held reaction; the DM fires the trigger with one click
- [ ] ★ P4 Action grants: Extra Attack, Action Surge, Cunning Action and the like, modelled as resources + extra action slots
- [ ] ★ P8 Two-weapon fighting / Light property / Nick mastery
- [ ] ★ P4 Spell limit per turn: `2024` one slot-spell per turn; `2014` bonus-action spell rule
- [ ] ★ P8 Opportunity attacks: detected automatically when a token leaves reach without Disengage; the attacker gets a reaction prompt
- [ ] ★ P8 Grapple & Shove: `2014` contested Athletics vs `2024` Unarmed Strike options (save vs 8 + Str + PB)
- [ ] ★ P6 "Anything else": the **Declaration** system (describe it, the DM rules on it)

## G. Movement, position, terrain
- [ ] ★ P7 Speeds: walk, fly (± hover), swim, climb, burrow
- [ ] ★ P7 Difficult terrain (×2 cost); moving through allies/enemies; squeezing
- [ ] ★ P7 Prone: dropping is free, standing costs half your speed, crawling
- [ ] ★ P7 Falling: 1d6 per 10 ft (max 20d6), landing prone; flyers fall when knocked prone or reduced to speed 0 (unless hovering)
- [ ] ★ P7 Elevation and true 3D distance; flying tokens show a height line and ground shadow
- [ ] ★ P7 Diagonal rule: 5-5-5 / 5-10-5 / Euclidean
- [ ] ★ P7 Grid: square, hex (flat or pointy), gridless
- [ ] ★ P7 Size footprints Tiny → Gargantuan; sharing spaces
- [ ] ★ P8 Forced movement (push/pull, Push mastery); teleportation (no opportunity attacks)
- [ ] ◆ P8 Mounted combat (controlled vs independent mount)
- [ ] ◆ P8 Underwater combat modifiers

## H. Combat details
- [ ] ★ P8 Initiative: Dex check + bonuses; tie handling; surprise (`2024` disadvantage on initiative / `2014` lose the first turn)
- [ ] ★ P8 Round counter (6-second rounds); durations tick automatically
- [ ] ★ P8 Attack rolls: melee/ranged/spell; reach; ranged attack with an enemy adjacent (disadvantage); long range (disadvantage)
- [ ] ★ P8 Unseen attacker/target advantage/disadvantage, driven by the vision system
- [ ] ★ P8 Cover, half (+2) / three-quarters (+5) / total, auto-calculated from walls and creatures; the DM can override
- [ ] ★ P4 Weapon properties: Ammunition, Finesse, Heavy, Light, Loading, Range, Reach, Thrown, Two-Handed, Versatile
- [ ] ★ P4/P8 Weapon Mastery `2024`: Cleave, Graze, Nick, Push, Sap, Slow, Topple, Vex
- [ ] ★ P8 Crits double all damage dice, extras included (Sneak Attack, Smite)
- [ ] ★ P8 Multiple damage types per hit
- [ ] ★ P8 Concentration saves: DC = max(10, ½ damage), capped at 30 in `2024`, prompted automatically
- [ ] ★ P8 Legendary actions, legendary resistance, lair actions (initiative 20), recharge abilities (Recharge 5–6), multiattack
- [ ] ◆ P8 Object AC/HP; attacking objects
- [ ] ◆ P8 Swarms; minion option; mob-attack helper
- [ ] ✧ P9 Chases (complication tables), mass combat / sieges, vehicle & ship combat

## I. Spellcasting
- [ ] ★ P5 Spell slots by class level; Pact Magic kept separately (recovers on a short rest)
- [ ] ★ P5 Multiclass caster-level table
- [ ] ★ P5 Known vs prepared; changing prepared spells on a long rest; always-prepared spells
- [ ] ★ P4 Cantrips and their scaling (levels 5/11/17); upcast scaling formulas
- [ ] ★ P5 Ritual casting (+10 minutes, no slot)
- [ ] ★ P5 Components V/S/M; material costs; **consumed materials deducted from inventory**; focus/component pouch
- [ ] ★ P4 Spell attack bonus and save DC per casting class
- [ ] ★ P4 Casting times: action / bonus action / reaction (with trigger) / minutes / hours
- [ ] ★ P7 Areas: Cone, Cube, Cylinder, Emanation, Line, Sphere, with auto-targeting from the 3D template
- [ ] ★ P4 8 schools; per-class spell lists; compendium filters (level, school, class, ritual, concentration, damage type, save)
- [ ] ◆ P5 Spell scrolls (ability check above your level); spellbook copying (wizard: time + gold per spell level)
- [ ] ★ P8 Counterspell / Dispel interactions via reaction prompts
- [ ] ★ P8 Summons and conjurations: controllable tokens with their own stat blocks; the DM decides who controls them
- [ ] ★ P8 Wild Shape / Polymorph: swap stat blocks with per-ruleset HP rules
- [ ] ◆ P9 Wild Magic surge table (DM table)
- [ ] ◆ P10 Spell VFX chosen by school + damage type + shape

## J. Rest, time & downtime
- [ ] ★ P5 Short rest (1 h), long rest (8 h, with each ruleset's interruption rules), one long rest per 24 h, group rest flow
- [ ] ◆ P9 Rest variants: Gritty Realism, Epic Heroism, custom
- [ ] ★ P9 **Custom calendars**: months, weekdays, moons, holidays, eras
- [ ] ★ P9 Time scale: rounds → minutes → hours → days; effects expire on the world clock
- [ ] ◆ P9 Downtime: buying/selling magic items, carousing, crafting, research, training, working, recuperating, scribing scrolls, brewing potions, plus DM-defined activities
- [ ] ◆ P9 Lifestyle expenses (wretched → aristocratic); downtime days tracked per character

## K. Exploration & environment
- [ ] ★ P7 Light levels: bright / dim (lightly obscured) / darkness (heavily obscured)
- [ ] ★ P7 Senses: darkvision, blindsight, tremorsense, truesight, all with ranges
- [ ] ★ P7 Light sources with bright/dim radii, carried by tokens, placed on the map, or from spells; magical darkness
- [ ] ★ P6/P7 Hiding (`2024`: Hide check DC 15 grants Invisible) and finding hidden things
- [ ] ★ P9 Passive Perception auto-checks against hidden traps and doors (the DM is notified, the player only if they notice)
- [ ] ★ P9 Traps: trigger region, detection DC, disarm DC, effect
- [ ] ◆ P9 Environmental hazards (cold, heat, altitude, ice, wind, heavy precipitation, and others), food & water
- [ ] ★ P9 Travel pace (fast/normal/slow), forced march, marching order, navigation, foraging, random encounter checks
- [ ] ★ P7 Doors and locks (thieves' tools DC); breaking objects
- [ ] ◆ P9 Weather with mechanical effects
- [ ] ✧ P9 Planes / custom cosmology travel

## L. Social interaction
- [ ] ★ P9 NPC attitudes (Friendly / Indifferent / Hostile), tracked per NPC per character
- [ ] ★ P6 Influence action `2024` (Deception, Intimidation, Performance, Persuasion, Animal Handling vs DC by attitude)
- [ ] ★ P6 Insight vs Deception (secret contest)
- [ ] ★ P9 **Reputation / influence / renown tracks**: first-class data, not notes (see the campaign layer in the master plan)
- [ ] ★ P9 **Language-aware chat & handouts**: only characters who know the language read the real text; everyone else sees script glyphs
- [ ] ★ P3 Whispers / telepathy (private channels)

## M. Equipment & economy
- [ ] ★ P5 Currency cp/sp/ep/gp/pp (1 pp = 10 gp = 20 ep = 100 sp = 1,000 cp) with automatic change-making
- [ ] ★ P4 Armor (light/medium/heavy/shield): AC formulas, Str requirement, Stealth disadvantage, don/doff time
- [ ] ★ P4 Weapons: simple/martial, properties, masteries
- [ ] ★ P4 Adventuring gear, packs, tools, kits
- [ ] ★ P5 Nested containers (bags, extra-dimensional storage with capacity)
- [ ] ◆ P5 Ammunition tracking and recovery
- [ ] ★ P5/P9 Magic items: rarity, **attunement (3 slots)**, charges + recharge, **cursed/unidentified (properties hidden until the DM reveals them)**, sentient items
- [ ] ★ P5 Potions (`2024` bonus action), scrolls, poisons, consumables with use counts
- [ ] ★ P5 Party stash; automatic coin split
- [ ] ★ P9 Shops & merchants: inventories, price modifiers, haggling checks, buy/sell requests that need DM approval
- [ ] ◆ P9 Mounts, vehicles, trade goods, services, hirelings; crafting rules

## N. Monsters & NPCs
- [ ] ★ P8 Full stat block: size, type, alignment, AC, initiative, HP (formula), speeds, abilities, saves, skills, damage/condition resistances, gear, senses, languages, CR/XP/PB, traits, actions, bonus actions, reactions, legendary and lair actions, regional effects
- [ ] ★ P4 14 creature types: Aberration, Beast, Celestial, Construct, Dragon, Elemental, Fey, Fiend, Giant, Humanoid, Monstrosity, Ooze, Plant, Undead
- [ ] ★ P8 HP: rolled or average (DM toggle)
- [ ] ◆ P9 Monster templates/variants (elite, zombie-fied, scaled up or down)
- [ ] ◆ P9 Stat-block builder with a CR calculator
- [ ] ★ P9 NPC builder from archetype stat blocks
- [ ] ◆ P9 Stat-block import (JSON + a text-paste parser)

## O. DM toolkit
- [ ] ★ P8 Encounter difficulty: `2014` thresholds + group multiplier, `2024` XP budget (Low/Moderate/High)
- [ ] ★ P9 Random tables (any dice, weighted, nested, secret or public rolls)
- [ ] ◆ P9 Treasure tables (editable); name / tavern / NPC / trinket generators
- [ ] ★ P9 Quests & objectives (shared and secret), rewards
- [ ] ★ P9 Factions & renown
- [ ] ★ P7 Map building (2D battlemap, 3D tiles, hybrid)
- [ ] ★ P9 DM screen quick reference + session notes
- [ ] ★ P9 House-rules registry: every toggle in one searchable place
- [ ] ◆ P9 Optional-rules pack: flanking, slow natural healing, healer's-kit dependency, morale, injuries, honor/sanity scores, plot points, firearms/explosives
- [ ] ✧ P9 Epic boons beyond level 20

## P. Table & session practice
- [ ] ★ P9 Session Zero wizard (tone, safety, scheduling, house rules agreed and recorded)
- [ ] ★ P9 Safety tools: Lines & Veils, anonymous X-Card, Open Door, Stars & Wishes
- [ ] ◆ P9 Spotlight meter (gently shows the DM who hasn't had the spotlight lately)
- [ ] ★ P9 "Previously on…" recap at session start
- [ ] ★ P3/P9 Absent players: the DM pilots their character, it fades into the background, or it gets a stand-in sheet
- [ ] ★ P3 Pause the table / break timer
- [ ] ★ P3 In-character vs out-of-character channels
- [ ] ★ P5 Shared party notes + private player notes

## Q. Virtual-tabletop standards (the bar set by Foundry, Roll20, Owlbear Rodeo, TaleSpire, Alchemy, Fantasy Grounds)
- [ ] ★ P7 Dynamic lighting + line of sight
- [ ] ★ P7 Fog of war, both manual and dynamic, with explored-area memory
- [ ] ★ P7 Tokens: sizes, bars, auras, status icons
- [ ] ★ P7 Rulers + AoE templates
- [ ] ★ P7 Map layers: ground / objects / tokens / DM-only
- [ ] ★ P7 Drawing, pings, markers
- [ ] ★ P9 Journals and handouts with permissions
- [ ] ★ P4 Compendium with drag-and-drop onto sheets and maps
- [ ] ★ P6 Roll cards in chat with breakdowns
- [ ] ★ P9 Macros / triggers
- [ ] ★ P9 Playlists, ambience and a soundboard
- [ ] ★ P7 Multiple scenes; the party can be split across them
- [ ] ★ P7 Asset library
- [ ] ★ P5 Automated character sheets
- [ ] ★ P2 Content packs, import/export
- [ ] ✧ P10 Phone/tablet companion (sheet + dice)

## R. Lantern originals (what the other VTTs don't do)
- [ ] ★ P6 **Declare → Rule → Roll → Resolve** as the core loop of play
- [ ] ★ P3 **Spoiler firewall**: hidden data never leaves the DM's machine, so it can't be dug out of a player's client
- [ ] ★ P2 **Time Machine saves**: an event journal that can rewind to any moment; restoring branches history instead of deleting it
- [ ] ★ P4 **Explainable numbers**: hover any value for its full breakdown
- [ ] ◆ P6 **Provably fair dice** receipts
- [ ] ◆ P5/P7 **3D animated minis that wear their equipped gear**
- [ ] ★ P9 **Language-aware chat & handouts**
- [ ] ★ P9 **Campaign-specific tracks** (e.g. your regional Influence systems) as first-class sheet data
- [ ] ◆ P9 **Cinematic tools**: flyovers, chapter title cards, NPC focus shots
- [ ] ★ P9 **Auto session recap** posted to Discord
- [ ] ✧ P10 Hall of Fame stats (nat 20s, knockdowns, damage dealt, fall count)
- [ ] ✧ P10 Dice jail (for dice that keep rolling 1s)
