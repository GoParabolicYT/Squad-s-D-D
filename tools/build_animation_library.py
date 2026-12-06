#!/usr/bin/env python3
"""Build Lantern's animation library (JSON + Markdown guide) from Mixamo pack zips.

Usage:
    python -I tools/build_animation_library.py <packs_dir> <out_json> <out_md>

It reads each zip's file list and each FBX clip's length in memory. Nothing is extracted.
Re-downloads of the same clip in several packs are merged into one entry ("also_in").
The knowledge base below (what each move is and where Lantern uses it) is hand-written.
"""
import json
import re
import struct
import sys
import zipfile
from collections import OrderedDict
from datetime import date
from pathlib import Path

KTIME = 46186158000  # FBX time units per second
PC, NPC, MON = "player characters", "humanoid NPCs", "monsters"

# ----------------------------------------------------------------------------------
# FBX clip length (AnimationStack LocalStop). TimeSpanStop is a 1.0 s placeholder in
# Mixamo files, so only LocalStop is trusted.
# ----------------------------------------------------------------------------------
def _ktime_after(buf, j):
    for _ in range(3):  # skip the 'KTime', 'Time', '' strings
        if buf[j:j + 1] != b"S":
            return None
        n = struct.unpack_from("<I", buf, j + 1)[0]
        j += 5 + n
    if buf[j:j + 1] != b"L":
        return None
    return struct.unpack_from("<q", buf, j + 1)[0]


def clip_seconds(buf):
    pat = b"S" + struct.pack("<I", 9) + b"LocalStop"
    vals, i = [], buf.find(pat)
    while i >= 0:
        v = _ktime_after(buf, i + len(pat))
        if v:
            vals.append(v)
        i = buf.find(pat, i + 1)
    return round(max(vals) / KTIME, 3) if vals else None


# ----------------------------------------------------------------------------------
# Stance sets: the engine picks <set>/<slot>, falling back along "fallback".
# ----------------------------------------------------------------------------------
SETS = OrderedDict()


def S(sid, label, stance, who, who_text, summary, fallback="base_m", gear=None, default_prio="strong"):
    SETS[sid] = dict(label=label, stance=stance, who=who, who_text=who_text, summary=summary,
                     fallback=fallback, gear=gear, default_prio=default_prio)


S("base_m", "Base locomotion (masculine)", "in a relaxed, unarmed posture", [PC, NPC], "any humanoid",
  "Neutral unarmed movement: the default set for humanoid tokens with no weapon stance, and the last fallback for every other set.",
  fallback=None)
S("base_f", "Base locomotion (feminine)", "with a lighter, feminine gait", [PC, NPC],
  "humanoids using the feminine movement style",
  "The same core moves as the masculine base set with a different gait. The character creator offers both as a 'movement style' choice.")
S("adventure", "Adventurer exploration", "in an alert adventurer's posture", [PC, NPC], "exploring adventurers",
  "Exploration, stealth and traversal: taking cover, sneaking, falling, rolling and hard landings.")
S("caster", "Spellcaster", "in a spellcaster's ready stance with both hands free", [PC, NPC, MON],
  "spellcasters (Wizard, Sorcerer, Warlock, Cleric, Druid, Bard) and caster NPCs and monsters",
  "Hands-free casting: bolts, area blasts, buffs and magical wards, plus a full locomotion, crouch, hit-reaction and death set.",
  gear="spellcasting focus, holy symbol, component pouch, wand or orb (no weapon)")
S("axe_1h", "One-handed weapon", "holding a one-handed axe", [PC, NPC],
  "fighters with a one-handed weapon and no shield",
  "One-handed melee without a shield: chops, backhands, spins, kicks, combos, taunts, drawing and stowing.",
  gear="handaxe, battleaxe, light hammer, warhammer, mace, club, flail, morningstar, sickle")
S("unarmed", "Weapon stowed", "unarmed, with the weapon put away", [PC, NPC], "armed characters outside combat",
  "Out-of-combat movement for characters whose weapon is put away, so nobody walks through town with an axe raised.")
S("greatsword", "Two-handed heavy weapon", "holding a greatsword in both hands", [PC, NPC],
  "heavy-weapon fighters (Barbarian, Fighter, Paladin)",
  "Heavy two-handed melee: big slashes, leaps, spins, slides, kicks, casting with the weapon in hand, power-ups and draws.",
  gear="greatsword, greataxe, maul, glaive, halberd, or a versatile longsword or battleaxe used two-handed")
S("sword_shield", "Sword & shield", "with a sword ready and a shield raised", [PC, NPC],
  "shield users (Fighter, Paladin, Cleric), guards and soldiers",
  "Weapon-and-shield melee: slashes, shield guard (standing and crouched), casting from the shield hand, power-ups and stowing the sword.",
  gear="longsword, shortsword, scimitar, rapier, mace, warhammer, flail or spear with a shield")
S("bow", "Archer", "carrying a bow", [PC, NPC],
  "archers (Ranger, Rogue, archery Fighters), scouts and hunters",
  "The ranged set: draw, nock, aim, release, walking while aiming, dodges, dives, falls and landings.",
  gear="longbow, shortbow; stands in for crossbows and slings until dedicated sets exist")
S("brute", "Brute creature", "as a hulking, heavy-limbed brute", [MON],
  "large humanoid-shaped monsters (ogres, trolls, hill giants, minotaurs, bugbear chiefs, flesh golems, apes)",
  "Heavy monster movement and attacks: lumbering walks, claws, slams, pounces, roars and flexing displays.")
S("zombie", "Undead shambler", "with a lurching, undead gait", [MON, NPC],
  "undead (zombies, ghouls, ghasts, mummies) and mind-controlled humanoids",
  "Shambling, lunging, biting, crawling and screaming: the horror set.")
S("injured", "Injured", "favoring a wound, limping and hunched", [PC, NPC], "wounded characters",
  "A swap-in set Lantern can apply automatically when a creature is Bloodied (at or below half HP) or heavily exhausted, and for wounded NPCs.")
S("drunk", "Drunk / dizzy", "swaying and unsteady", [PC, NPC], "intoxicated, dizzy or confused characters",
  "A swap-in set for intoxication, the Poisoned condition (a DM option) and the Confusion spell, plus tavern patrons.")
S("gesture", "Social gestures", "while talking", [PC, NPC], "anyone in conversation",
  "Upper-body reactions for dialogue, social checks, NPC attitudes and player emotes.")
S("village", "Village life & labor", "while working", [NPC, PC],
  "townsfolk and farmers (and player characters doing hands-on tasks)",
  "Ambient work loops that make settlements feel alive, plus kneel, reach, carry and push interactions for player characters.",
  default_prio="flavor")
S("breakdance", "Breakdance", "dancing", [PC, NPC], "performers",
  "Performances, dance-offs, festivals, victory celebrations and the Irresistible Dance spell.",
  default_prio="flavor")
S("capoeira", "Capoeira martial arts", "in a flowing capoeira stance", [PC, NPC], "Monks, brawlers and acrobats",
  "Acrobatic unarmed combat (kicks, sweeps, dodges, cartwheels, flips): the natural move set for Monks, plus festival demonstrations.")

# zip stem -> set. Primary packs first; subset/duplicate packs after, so they merge into "also_in".
PACKS = OrderedDict([
    ("Locomotion Pack", "base_m"),
    ("Female Locomotion Pack", "base_f"),
    ("Action Adventure Pack", "adventure"),
    ("Pro Magic Pack", "caster"),
    ("Lite Magic Pack", "caster"),
    ("Magic Locomotion Pack", "caster"),
    ("Pro Melee Axe Pack", "axe_1h"),
    ("Great Sword Pack", "greatsword"),
    ("Sword and Shield Pack", "sword_shield"),
    ("Pro Longbow Pack", "bow"),
    ("Creature Pack", "brute"),
    ("Creature Pack (1)", "brute"),
    ("Creature NPC Pack", "brute"),
    ("Scary Zombie Pack", "zombie"),
    ("Male Injured Pack", "injured"),
    ("Male Drunk Pack", "drunk"),
    ("Gestures Pack Basic", "gesture"),
    ("Farming Pack", "village"),
    ("Breakdance Pack", "breakdance"),
    ("Capoeira Pack", "capoeira"),
])

PREFIXES = {
    "caster": ["standing "], "axe_1h": ["standing "], "bow": ["standing "], "unarmed": ["unarmed "],
    "greatsword": ["great sword ", "two handed sword "], "sword_shield": ["sword and shield "],
    "brute": ["mutant "], "zombie": ["zombie "], "injured": ["injured "], "drunk": ["drunk "],
    "breakdance": ["breakdance "],
}


def E(slot, title, desc, uses, dnd=(), loop=False, prio=None, verify=None, notes=None, emote=None):
    d = dict(slot=slot, title=title, description=desc, use_in_game=list(uses), dnd_hooks=list(dnd),
             loop=loop, priority=prio, verify=verify, notes=notes)
    if emote:
        d["emote_command"] = emote
    return d


# ----------------------------------------------------------------------------------
# Standard moves shared by many sets (locomotion, turns, jumps, crouch, hits, deaths...)
# ----------------------------------------------------------------------------------
DIRW = {"forward": "forward", "front": "front", "back": "backward", "backward": "backward",
        "backwards": "backward", "left": "left", "right": "right"}
DIRS = {"forward": "f", "backward": "b", "left": "l", "right": "r", "front": "front"}


def standard(sid, core, variant):
    s = SETS[sid]
    st, wt, mag = s["stance"], s["who_text"], sid == "caster"
    m = re.fullmatch(r"idle(?: 0?(\d+))?", core)
    if m:
        n = variant or (int(m.group(1)) if m.group(1) else 1)
        if n == 1:
            return E("idle", "Idle", f"Standing idle {st}, breathing and shifting weight.",
                     [f"Default standing pose for {wt}", "Token idle between turns and while the DM narrates",
                      "Character-creator and portrait preview pose"],
                     ["Waiting for your turn", "Taking no action"], loop=True, prio="core")
        return E("idle.alt", f"Idle variant {n}", f"An alternative idle {st}, with different weight shifts and small motions.",
                 ["Idle rotation: Lantern cycles idle variants so tokens never stand frozen like statues",
                  "Long variants suit the Away/AFK status"],
                 ["Waiting for your turn"], loop=True,
                 verify="Check the motion in the preview. Long takes suit AFK; short ones suit the rotation.")
    if re.fullmatch(r"(?:walk|walking|walk forward)", core):
        return E("move.walk.f", "Walk forward", f"Walks forward {st}.",
                 [f"Token movement at walking pace for {wt}", "Exploration and the Normal travel pace",
                  "NPCs moving around a scene"], ["Move (walking speed)"], loop=True, prio="core")
    if re.fullmatch(r"walk (?:back|backwards)", core):
        return E("move.walk.b", "Walk backward", f"Backs away step by step {st}.",
                 ["Backing off while still facing a threat", "Cautious retreats"],
                 ["Disengage", "Moving away from an enemy you're watching"], loop=True)
    m = re.fullmatch(r"(?:walk (left|right)|(left|right) strafe walk(?:ing)?)", core)
    if m:
        d = m.group(1) or m.group(2)
        return E(f"move.walk.{DIRS[d]}", f"Strafe-walk {d}", f"Side-steps to the {d} at walking pace {st}, still facing forward.",
                 ["Moving sideways along the grid while staying turned toward a target", "Circling an opponent"],
                 ["Move (staying engaged)", "Getting into position for flanking (optional rule)"], loop=True)
    if re.fullmatch(r"(?:run|running|run forward)", core):
        return E("move.run.f", "Run forward", f"Runs forward {st}.",
                 [f"Token movement in combat and other urgent moves for {wt}", "Charging into melee"],
                 ["Move in combat", "Dash (when the set has no sprint clip)"], loop=True, prio="core")
    if re.fullmatch(r"run (?:back|backwards|backward)", core):
        return E("move.run.b", "Run backward", f"Retreats fast while still facing the front {st}.",
                 ["Fast retreats while keeping eyes on the enemy"], ["Disengage", "Fleeing a fight"], loop=True)
    m = re.fullmatch(r"(?:run (left|right)|(left|right) strafe)", core)
    if m:
        d = m.group(1) or m.group(2)
        return E(f"move.run.{DIRS[d]}", f"Strafe-run {d}", f"Runs sideways to the {d} {st} while facing forward.",
                 ["Fast sideways repositioning while facing a target"], ["Move (fast, sideways)"], loop=True)
    if core == "sprint forward":
        return E("move.sprint", "Sprint", "A full-speed sprint, leaning forward.",
                 ["The Dash action", "Chases", "Hurrying across a big map"],
                 ["Dash", "Chase rules", "Cunning Action (Dash)", "Step of the Wind (Dash)"], loop=True, prio="core")
    if core in ("run to stop", "run forward stop"):
        return E("move.run_stop", "Run to stop", "Slows from a run and settles into a stand.",
                 ["The end of a long movement path, so tokens don't stop dead", "Arriving at a destination"],
                 ["Ending movement"])
    m = re.fullmatch(r"(?:(left|right) turn 90|turn (left|right) 90|turn 90 (left|right))", core)
    if m:
        d = m.group(1) or m.group(2) or m.group(3)
        return E(f"turn.{DIRS[d]}90", f"Turn 90° {d}", f"Pivots 90 degrees to the {d} on the spot {st}.",
                 ["Token turning to face a new target or grid direction without moving",
                  "Updating facing when a target is selected"],
                 ["Choosing a target", "Reacting to a threat beside you"], prio="core")
    m = re.fullmatch(r"(?:(left|right) turn|turn (left|right))", core)
    if m:
        d = m.group(1) or m.group(2)
        return E(f"turn.{DIRS[d]}", f"Turn {d}", f"Turns toward the {d} on the spot {st}.",
                 ["Token turning to face a new target or direction without moving"], ["Choosing a target"])
    m = re.fullmatch(r"(left|right) turn 45", core)
    if m:
        d = m.group(1)
        return E(f"turn.{DIRS[d]}45", f"Turn 45° {d}", f"A small 45-degree pivot to the {d} {st}.",
                 ["Small facing adjustments (diagonal grid directions)"], ["Choosing a target"])
    if core == "180 turn":
        return E("turn.180", "Turn around (180°)", f"Spins round to face behind {st}.",
                 ["Answering an attack from behind", "Reversing direction"],
                 ["Reacting to an attacker behind you", "Turning to flee"])
    if core in ("jump", "jumping", "standing jump"):
        return E("traverse.jump", "Jump", f"A jump {st}.",
                 ["Hopping gaps, obstacles and difficult terrain", "Declarations like 'I leap the chasm'"],
                 ["Long or high jump (Athletics)", "Jump spell", "Step of the Wind"])
    if core == "jump running":
        return E("traverse.jump_run", "Running jump", f"Takes off mid-run for a long jump {st}.",
                 ["Long jumps with a run-up", "Leaping between rooftops or across a chasm"],
                 ["Long jump (running start)", "Athletics check to clear a gap"])
    if core == "jump running landing":
        return E("traverse.land_run", "Running-jump landing", "Lands from a running jump and keeps moving.",
                 ["Finishing a long jump smoothly"], ["Long jump"])
    if core == "land to standing idle":
        return E("traverse.land", "Land to idle", "Lands from a jump or short drop and recovers to standing.",
                 ["Ending jumps and short drops"], ["Jump", "Short falls"])
    if core == "crouch idle":
        return E("crouch.idle", "Crouch idle", f"A low crouch, ready to move {st}.",
                 ["Hidden or sneaking tokens", "Ducking behind low walls"],
                 ["Hide action", "Stealth checks", "Half cover"], loop=True)
    if core == "idle to crouch":
        return E("crouch.enter", "Stand to crouch", f"Drops from standing into a crouch {st}.",
                 ["Starting to sneak or hide"], ["Hide action"])
    if core == "crouch to standing idle":
        return E("crouch.exit", "Crouch to stand", f"Rises from a crouch to standing {st}.",
                 ["Ending stealth", "Standing up from Prone (stand-in)"], ["Stop hiding", "Stand up from Prone (half your speed)"])
    m = re.fullmatch(r"crouch walk (forward|back|left|right)", core)
    if m:
        d = DIRW[m.group(1)]
        return E(f"crouch.walk.{DIRS[d]}", f"Crouch-walk {d}", f"Creeps {d} in a low crouch {st}.",
                 ["Moving while hidden", "Sneaking through dungeons and past guards"],
                 ["Stealth while moving", "Moving while Hidden"], loop=True)
    m = re.fullmatch(r"crouch turn (left|right) 90", core)
    if m:
        d = m.group(1)
        return E(f"crouch.turn.{DIRS[d]}90", f"Crouched turn 90° {d}", f"Turns 90 degrees to the {d} without standing up.",
                 ["Changing facing while hidden"], ["Hide"])
    m = re.fullmatch(r"react (small|large) from (front|back|left|right)", core)
    if m:
        size, d = m.group(1), m.group(2)
        if size == "small":
            return E(f"hit.small.{d}", f"Flinch from the {d}", f"A quick flinch from a hit landing from the {d} {st}.",
                     ["Taking ordinary damage from an attack or spell",
                      "Lantern picks the direction from where the attacker stands"],
                     ["Hit by an attack", "Failed save (minor damage)", "Graze mastery"],
                     prio="core" if d == "front" else None)
        return E(f"hit.large.{d}", f"Heavy stagger from the {d}", f"Staggers back from a heavy blow from the {d} {st}.",
                 ["Critical hits and big damage (a quarter of max HP or more)", "Being pushed or knocked back"],
                 ["Critical hit", "Thunderwave push", "Push mastery", "Shove (push)"],
                 prio="core" if d == "front" else None)
    if core == "react small from headshot":
        return E("hit.small.head", "Headshot flinch", "The head snaps back as if struck in the face.",
                 ["Critical ranged hits", "Psychic damage (clutching the head)"],
                 ["Critical hit (ranged)", "Psychic damage (Vicious Mockery, Dissonant Whispers)", "Stunning Strike"])
    if core == "react large gut":
        return E("hit.large.gut", "Gut blow", "Doubles over from a blow to the stomach.",
                 ["Bludgeoning hits and punches", "The moment of becoming Stunned or Poisoned"],
                 ["Bludgeoning damage", "Stunning Strike (failed save)", "Poisoned"])
    m = re.fullmatch(r"(?:react death|death) (forward|backward|left|right)(?: 01)?", core)
    if m:
        d = m.group(1)
        return E(f"death.{DIRS[d]}", f"Fall {d}", f"Collapses, falling {d}, {st}, and stays down.",
                 ["Reduced to 0 HP: hold the last frame while Unconscious", "Monster and NPC deaths",
                  "Lantern picks the fall direction away from the attacker",
                  "Played in REVERSE when a character is healed up from 0 HP"],
                 ["0 HP (Unconscious)", "Death", "Massive damage", "Healed from 0 HP (reverse)"], prio="core")
    m = re.fullmatch(r"dodge (forward|backward|left|right)", core)
    if m:
        d = m.group(1)
        return E(f"dodge.{DIRS[d]}", f"Dodge {d}", f"A quick evasive hop to the {d} {st}.",
                 ["Attacks that miss because of AC or the Dodge action: the target dodges instead of the attacker whiffing",
                  "A successful Dexterity save against an area effect"],
                 ["Dodge action", "Successful DEX save", "Uncanny Dodge", "Evasion"])
    if core == "dive forward":
        return E("dodge.dive", "Dive roll", "A diving forward roll.",
                 ["Diving clear of an area effect (Fireball, breath weapons) on a successful save",
                  "A dramatic Dash or Disengage"],
                 ["Successful DEX save against an area", "Evasion", "Disengage", "Dash"])
    if core == "block idle":
        if mag:
            return E("defend.ward_idle", "Magic ward (hold)", "Holds both hands up, sustaining a shimmering barrier.",
                     ["The Dodge action as a caster", "Holding a protective spell"],
                     ["Dodge action", "Shield (held)", "Protection from Energy", "Sanctuary"], loop=True)
        return E("defend.block_idle", "Guard stance (hold)", f"Holds a defensive guard {st}.",
                 ["Dodge action pose", "Ready action stance", "Guarding an ally"],
                 ["Dodge action", "Ready action", "Protection fighting style"], loop=True, prio="core")
    if core == "block start":
        return E("defend.ward_start" if mag else "defend.block_start", "Raise ward" if mag else "Raise guard",
                 "Raises the hands to conjure a ward." if mag else f"Raises the guard {st}.",
                 ["Starting a defensive stance or reaction"], ["Shield (reaction)"] if mag else ["Dodge action"])
    if core == "block end":
        return E("defend.ward_end" if mag else "defend.block_end", "Drop ward" if mag else "Lower guard",
                 "Lets the ward fade and lowers the hands." if mag else f"Lowers the guard {st}.",
                 ["Ending the Dodge action at the start of your turn"], ["Dodge action ends"])
    if core == "block react large":
        if mag:
            return E("defend.ward_hit", "Ward absorbs a blow", "Staggers as a heavy hit slams into the magical barrier.",
                     ["The Shield spell turning a hit into a miss", "Attacks that miss a caster"],
                     ["Shield (reaction)", "Attack misses", "Absorbing a blow with a ward"], prio="core")
        return E("defend.block_hit", "Block a heavy blow", f"Takes a heavy blow on the guard {st} and holds firm.",
                 ["An attack misses because of high AC: show a block, not a whiff", "Parrying"],
                 ["Attack misses (AC)", "Protection fighting style", "Parry (monster reaction)"], prio="core")
    return None


# ----------------------------------------------------------------------------------
# Hand-written entries for everything that isn't a standard move.
# Keys are the lower-cased file name after the set prefix and any " (n)" take number.
# ----------------------------------------------------------------------------------
TAKE = "Another take of this move. Check it in the preview and adjust the slot if needed."
SP = {k: {} for k in SETS}

SP["adventure"].update({
    "falling idle": E("air.fall", "Falling (loop)", "Falls through the air with flailing arms.",
                      ["Pit traps and trapdoors", "Being knocked off a ledge, bridge or rooftop",
                       "Flying creatures that fall when knocked prone", "A slow descent under Feather Fall (play it slowed)"],
                      ["Falling damage (1d6 per 10 ft)", "Pit trap", "Feather Fall", "Flying creature knocked Prone"],
                      loop=True, prio="core"),
    "stand to cover": E("stealth.cover.enter", "Take cover", "Ducks from standing into a crouch pressed against cover.",
                        ["A token moves behind a wall, crate or pillar and gains cover", "Setting up an ambush",
                         "Ducking away from archers"],
                        ["Hide action", "Half cover (+2 AC) / three-quarters cover (+5 AC)", "Ready action (ambush)"]),
    "cover to stand": E("stealth.cover.exit", "Leave cover", "Rises out of cover back to standing.",
                        ["Breaking cover to attack or move", "A hidden token revealing itself"],
                        ["Attacking from hiding (advantage)", "Hidden ends"]),
    "jumping up": E("traverse.jump_up", "Jump up / reach a ledge", "A vertical jump with the arms reaching up.",
                    ["High jumps", "Grabbing a ledge, rope or chandelier", "Climbing onto a higher level of a 3D map"],
                    ["High jump (Athletics)", "Climbing", "Jump spell"]),
    "falling to roll": E("air.land_roll", "Fall into a roll", "Lands from a fall and rolls out of it smoothly.",
                         ["A safe landing after a successful save or Acrobatics check", "Landing under Feather Fall",
                          "Dropping from a rooftop or a mount in style"],
                         ["Slow Fall (Monk)", "Acrobatics to soften a fall", "Feather Fall"]),
    "hard landing": E("air.land_hard", "Hard landing", "A heavy impact landing from height, absorbing the shock.",
                      ["Taking falling damage", "Dramatic entrances (a Barbarian dropping into the fight)",
                       "Landing after a giant leap"],
                      ["Falling damage", "Failed Acrobatics on landing", "Leaping into combat"], prio="core"),
    "crouched sneaking left": E("stealth.sneak.l", "Sneak left (crouched)", "Creeps sideways to the left in a crouch.",
                                ["Moving while Hidden", "Sneaking past guards and sleeping monsters"],
                                ["Stealth checks", "Hide", "Cunning Action (Hide)", "Pass without Trace"], loop=True),
    "crouched sneaking right": E("stealth.sneak.r", "Sneak right (crouched)", "Creeps sideways to the right in a crouch.",
                                 ["Moving while Hidden", "Sneaking past guards and sleeping monsters"],
                                 ["Stealth checks", "Hide", "Cunning Action (Hide)", "Pass without Trace"], loop=True),
    "left cover sneak": E("stealth.cover_sneak.l", "Sidle left along cover", "Back to the wall, sidles left while staying in cover.",
                          ["Moving between cover positions while hidden", "Peeking round corners",
                           "Infiltrating buildings and city districts"], ["Stealth while in cover", "Hide"], loop=True),
    "right cover sneak": E("stealth.cover_sneak.r", "Sidle right along cover", "Back to the wall, sidles right while staying in cover.",
                           ["Moving between cover positions while hidden", "Peeking round corners",
                            "Infiltrating buildings and city districts"], ["Stealth while in cover", "Hide"], loop=True),
})

_bolt1 = (["Spell attack rolls against one target", "Cantrips cast every turn (rotate the three takes)"],
          ["Fire Bolt", "Eldritch Blast", "Ray of Frost", "Chill Touch", "Guiding Bolt", "Magic Missile",
           "Scorching Ray (one per ray)"])
_bolt2 = (["High-level single-target spells", "Line spells", "Sustained beams (longer takes)"],
          ["Lightning Bolt", "Disintegrate", "Chromatic Orb", "Inflict Wounds", "Blight", "Witch Bolt (sustained)",
           "Call Lightning"])
_area = (["Spells that make many creatures save at once",
          "Lantern lines up the release frame with the area template's effect"],
         ["Fireball", "Thunderwave", "Shatter", "Burning Hands", "Cone of Cold", "Spirit Guardians", "Turn Undead"])
SP["caster"].update({
    "1h cast spell 01": E("magic.cast_1h", "One-hand cast (heal, buff, utility)",
                          "A one-handed casting gesture: a flick and an open palm toward the target or an ally.",
                          ["Healing, buff and utility spells", "Short-range and touch spells on allies",
                           "Utility cantrips"],
                          ["Cure Wounds", "Healing Word", "Bless", "Mage Armor", "Shield of Faith", "Detect Magic",
                           "Guidance", "Light"], prio="core"),
    "1h magic attack 01": E("magic.bolt_1h", "One-hand bolt", "A sharp one-handed thrust that hurls a projectile.",
                            *_bolt1, prio="core"),
    "1h magic attack 02": E("magic.bolt_1h", "One-hand bolt (take 2)", "A second one-handed projectile cast.", *_bolt1,
                            notes="Rotate with the other takes for repeated casts (Eldritch Blast beams, Magic Missile darts)."),
    "1h magic attack 03": E("magic.bolt_1h", "One-hand bolt (take 3)", "A third one-handed projectile cast.", *_bolt1,
                            notes="Rotate with the other takes for repeated casts."),
    "2h cast spell 01": E("magic.cast_2h", "Two-hand cast (channel / summon)",
                          "A two-handed channelling gesture that builds power before releasing it.",
                          ["Bigger control, summoning and utility spells",
                           "Concentration spells (play once, then return to idle with a concentration aura)"],
                          ["Hold Person", "Spiritual Weapon", "Conjure Animals", "Animate Dead", "Banishment",
                           "Polymorph", "Wall of Force", "Counterspell"], prio="core"),
    "2h magic area attack 01": E("magic.area", "Area blast", "Both hands drive power outward in a wide blast.", *_area,
                                 prio="core",
                                 verify="Two area takes: one may be a ground slam and the other a forward push. Map slams to spheres and pushes to cones and lines."),
    "2h magic area attack 02": E("magic.area", "Area blast (take 2)", "A second wide-area release.", *_area,
                                 verify="Compare with take 1: slam (spheres) vs push (cones and lines)."),
    "2h magic attack 01": E("magic.bolt_2h", "Two-hand blast", "A powerful two-handed blast at a single target.", *_bolt2,
                            prio="core"),
})
for n in (2, 3, 4, 5):
    SP["caster"][f"2h magic attack 0{n}"] = E(
        "magic.bolt_2h", f"Two-hand blast (take {n})", "Another two-handed single-target blast.", *_bolt2,
        verify="Longer takes may be combos or sustained beams: good for concentration spells that repeat each turn." if n >= 3 else None)

_kick = (["Shoving an enemy back or down", "Kicking open a door", "Unarmed strikes"],
         ["Shove (push 5 ft or knock Prone)", "Push mastery", "Breaking a door (Strength check)", "Unarmed Strike"])
_combo = (["Extra Attack in a single animation instead of separate swings", "Action Surge turns",
           "Multiattack for humanoid NPCs (bandit captains, veterans, knights)"],
          ["Extra Attack", "Action Surge", "Multiattack", "Frenzy (Berserker)"])
_stow = (["Leaving combat", "Switching to social or exploration mode", "Freeing a hand to interact"],
         ["Combat ends", "Free object interaction", "Utilize action (needs a free hand)"])
_draw = (["Rolling initiative: everyone draws at once", "Drawing as part of the first move"],
         ["Combat starts", "Free object interaction (draw)", "Ready action"])
_look = (["Keeping watch during a long rest", "Guard NPCs at their posts", "Tense exploration"],
         ["Perception (keeping watch)", "Passive Perception", "Long rest watch"])
SP["axe_1h"].update({
    "melee attack backhand": E("attack.backhand", "Backhand swing", "A quick reverse swing.",
                               ["Light, fast attacks", "Off-hand attacks", "Opportunity attacks"],
                               ["Two-Weapon Fighting (bonus action attack)", "Nick mastery", "Opportunity attack"]),
    "melee attack downward": E("attack.overhead", "Overhead chop", "A big overhead chop straight down.",
                               ["The default heavy hit for one-handed weapons", "Critical hits (with a crit effect)"],
                               ["Attack action", "Divine Smite (with a radiant effect)", "Critical hit", "Sap mastery"],
                               prio="core"),
    "melee attack horizontal": E("attack.horizontal", "Horizontal sweep", "A wide horizontal cut across the body.",
                                 ["Hitting one target and sweeping past it", "The second hit of Cleave"],
                                 ["Attack action", "Cleave mastery", "Horde Breaker (Hunter)"]),
    "melee attack 360 high": E("attack.spin", "Spinning high slash", "A full 360-degree spinning slash at chest height.",
                               ["Attacks against several adjacent enemies", "A Berserker's frenzy flourish"],
                               ["Cleave mastery", "Horde Breaker (Hunter)", "Whirlwind-style attacks", "Frenzy (Berserker)"]),
    "melee attack 360 low": E("attack.spin_low", "Spinning low sweep", "A low spinning sweep at leg height.",
                              ["Taking an enemy's legs out", "Sweeps that knock targets Prone"],
                              ["Topple mastery", "Slow mastery", "Shove (knock Prone)", "Trip attacks"]),
    "melee attack kick ver. 1": E("attack.kick", "Front kick", "A forceful front kick.", *_kick),
    "melee attack kick ver. 2": E("attack.kick", "Front kick (take 2)", "A second kick variation.", *_kick),
    "melee combo attack ver. 1": E("attack.combo", "Combo (multi-hit)", "A chained flurry of axe swings.", *_combo),
    "melee combo attack ver. 2": E("attack.combo", "Combo (take 2)", "A second multi-hit chain.", *_combo),
    "melee combo attack ver. 3": E("attack.combo", "Combo (take 3)", "A third multi-hit chain.", *_combo),
    "melee run jump attack": E("attack.leap", "Running leap attack", "Runs in, leaps and brings the weapon crashing down.",
                               ["Charging into melee from range", "Opening blows from an ambush",
                                "Monsters with Charge or Pounce traits"],
                               ["Charge / Pounce traits", "Attacking after a Dash", "Reckless Attack", "Surprise opener"]),
    "taunt battlecry": E("taunt.battlecry", "Battle cry", "Throws the weapon arm wide and roars a battle cry.",
                         ["The start of combat", "Rage activation", "War-chief NPCs rallying troops"],
                         ["Rage (Barbarian)", "Intimidation check", "Rolling initiative", "Compelled Duel"]),
    "taunt chest thump": E("taunt.chest_thump", "Chest-thump taunt", "Pounds the chest, daring the enemy to come.",
                           ["Taunting an enemy", "Celebrating a kill", "Intimidating NPCs"],
                           ["Intimidation", "Compelled Duel", "Goading taunts", "Rage"]),
    "disarm underarm": E("weapon.sheathe_hip", "Stow weapon (hip)", "Puts the weapon away at the hip.", *_stow, prio="core"),
    "disarm over shoulder": E("weapon.sheathe_back", "Stow weapon (back)", "Slings the weapon over the shoulder onto the back.",
                              *_stow),
    "unarmed equip underarm": E("weapon.draw_hip", "Draw weapon (hip)", "Draws the weapon from the hip into a ready stance.",
                                *_draw, prio="core"),
    "unarmed equip over shoulder": E("weapon.draw_back", "Draw weapon (back)", "Pulls the weapon off the back into a ready stance.",
                                     *_draw),
    "idle looking ver. 1": E("idle.look", "Armed idle, looking around", "Weapon in hand, scanning the surroundings.", *_look,
                             loop=True),
    "idle looking ver. 2": E("idle.look", "Armed idle, looking around (take 2)", "Another armed look-around idle.", *_look,
                             loop=True),
})
SP["unarmed"].update({
    "idle looking ver. 1": E("idle.look", "Idle, looking around", "Unarmed, glancing around with curiosity.",
                             ["Townsfolk and off-duty guards", "Exploring a new place", "Characters waiting in the lobby"],
                             ["Perception", "Arriving somewhere new"], loop=True),
    "idle looking ver. 2": E("idle.look", "Idle, looking around (take 2)", "Another unarmed look-around idle.",
                             ["Townsfolk and off-duty guards", "Exploring a new place"], ["Perception"], loop=True),
})

_strafe = E("move.strafe", "Strafe", "Side-steps with the weapon held ready.",
            ["Circling an opponent", "Moving sideways while facing a target"], ["Move (staying engaged)"], loop=True,
            verify="Four strafe takes: probably left and right at walking and running speed. Confirm each one and set the slot (move.walk.l/r or move.run.l/r).")
_turn90 = E("turn.90", "Turn 90°", "A 90-degree pivot in the weapon stance.",
            ["Token turning to face a new target"], ["Choosing a target"],
            verify="Two takes: most likely left and right. Confirm and set turn.l90 / turn.r90.")
_turn180 = E("turn.180", "Turn around (180°)", "Spins round to face behind, weapon ready.",
             ["Answering an attack from behind"], ["Reacting to an attacker behind you"],
             verify="Two takes: probably turning by the left and by the right.")
_impact = E("hit.react", "Hit reaction", "Recoils from a hit while keeping the weapon stance.",
            ["Taking damage in this stance"], ["Hit by an attack", "Failed save (damage)"],
            verify="Several takes: probably different directions and strengths. Map each one to hit.small/large.front/back/left/right.")
_crouch = E("crouch.move", "Crouched movement", "Low crouched movement keeping the weapon ready.",
            ["Sneaking with a weapon drawn", "Ducking under low ceilings in dungeons"],
            ["Stealth (heavy armor often has disadvantage)", "Hide"],
            verify="Several crouch takes: probably entering, leaving, idling and walking in different directions. Confirm each one.")
_death_armed = E("death.armed", "Death (weapon drops)", "Falls, the weapon dropping from their hands.",
                 ["0 HP and deaths for this stance", "Played in REVERSE when healed up from 0 HP"],
                 ["0 HP (Unconscious)", "Death"], prio="core")
_power = (["Self-buffs and big moments", "Level-up celebration", "A phase change for armored villains"],
          ["Rage", "Action Surge", "Second Wind", "Divine Favor", "Level up"])

SP["greatsword"].update({
    "strafe": _strafe, "180 turn": _turn180, "turn": _turn90, "impact": _impact, "crouching": _crouch,
    "slash": E("attack.slash", "Greatsword slash", "A heavy two-handed slash.",
               ["The default heavy-weapon attack", "Rotate the slash takes so repeated attacks look different"],
               ["Attack action", "Great Weapon Fighting", "Critical hit", "Divine Smite"], prio="core",
               verify="Five slash takes. The longest is probably a multi-hit combo: give that one the attack.combo slot for Extra Attack."),
    "blocking": E("defend.block", "Greatsword block", "Raises the blade to parry.",
                  ["Attacks that miss a heavy fighter", "Dodge action pose"],
                  ["Attack misses (AC)", "Dodge action", "Parry"], prio="core",
                  verify="Three takes: probably raise, hold and impact. Map them to defend.block_start / block_idle / block_hit."),
    "jump attack": E("attack.leap", "Leaping overhead smash", "Leaps into the air and smashes down two-handed.",
                     ["Spectacular openers and finishers", "Critical hits", "Monsters with Pounce"],
                     ["Divine Smite", "Critical hit", "Charge", "Reckless Attack"]),
    "slide attack": E("attack.slide", "Sliding slash", "Slides in low and cuts across.",
                      ["Closing distance and striking in one move", "Hit-and-run attacks"],
                      ["Dash then attack", "Attack after moving", "Mobile skirmishers"]),
    "high spin attack": E("attack.spin", "High spinning slash", "A full-body spinning slash.",
                          ["Hitting several adjacent enemies"],
                          ["Cleave mastery", "Horde Breaker (Hunter)", "Whirlwind-style attacks"]),
    "kick": E("attack.kick", "Kick", "A push-kick with the greatsword held back.", *_kick),
    "casting": E("magic.cast_armed", "Cast with the greatsword in hand", "Raises one hand to cast while gripping the greatsword.",
                 ["Half-casters who fight with big weapons"],
                 ["Paladin spells (Bless, Divine Favor, Shield of Faith)", "Ranger spells (Hunter's Mark)", "Compelled Duel"]),
    "power up": E("buff.power_up", "Power up", "Plants the sword and gathers power in a surge of energy.", *_power),
    "attack": E("attack.basic", "Quick attack", "A fast, compact strike.",
                ["Opportunity attacks", "Quick follow-up hits"], ["Opportunity attack", "Extra Attack (second hit)"]),
    "death": _death_armed,
    "draw a great sword 1": E("weapon.draw_back", "Draw greatsword", "Draws the greatsword from the back.", *_draw,
                              prio="core"),
    "draw a great sword 2": E("weapon.draw_back", "Draw greatsword (take 2)", "Another draw from the back.", *_draw),
    "spell cast": E("magic.cast_quick", "Quick spell", "A quick one-handed casting flourish.",
                    ["Bonus-action spells", "Smite spells", "Quick buffs"],
                    ["Bonus action spells", "Searing Smite", "Hunter's Mark", "Shield of Faith"]),
})

SP["sword_shield"].update({
    "strafe": _strafe, "180 turn": _turn180, "turn": _turn90, "impact": _impact, "crouching": _crouch,
    "death": _death_armed,
    "slash": E("attack.slash", "Sword slash", "A one-handed sword slash behind the shield.",
               ["The default attack for sword-and-shield users", "Rotate the slash takes for variety"],
               ["Attack action", "Dueling fighting style", "Divine Smite", "Critical hit"], prio="core",
               verify="Five slash takes. The longest is probably a combo: give that one the attack.combo slot."),
    "block": E("defend.block", "Shield block", "Raises the shield to take a blow.",
               ["Attacks that miss a shield user: show the block", "Protecting an adjacent ally"],
               ["Attack misses (AC)", "Protection fighting style", "Shield spell (with its effect)"], prio="core",
               verify="Two takes: probably a block and a block-impact. Map them to defend.block_start / defend.block_hit."),
    "crouch": E("crouch.enter", "Drop to crouch", "Drops into a crouch behind the shield.",
                ["Starting to sneak or brace"], ["Hide", "Bracing for a volley"], verify="Short clip: confirm it's the crouch-down transition."),
    "crouch block": E("defend.crouch_block", "Crouched shield block", "Crouches behind the shield and takes a hit on it.",
                      ["Turtling behind a shield against arrows", "Blocking while in cover"],
                      ["Dodge action behind a shield", "Shield wall (half cover)", "Attack misses (AC)"],
                      verify="Two takes: probably start and impact."),
    "crouch block idle": E("defend.crouch_block_idle", "Shield wall (hold)", "Holds a low crouch behind the raised shield.",
                           ["Dodge action pose for shield users", "Shield-wall formations", "Waiting out a volley of arrows"],
                           ["Dodge action", "Protection fighting style", "Ready action"], loop=True),
    "attack": E("attack.shield", "Sword-and-shield strike", "A strike that may include a shield bash.",
                ["Variety in sword-and-shield attacks", "Shield bashes when shoving"],
                ["Attack action", "Shove with a shield", "Shield bash flourishes"],
                verify="Four takes: check which ones are shield bashes and which are sword strikes."),
    "kick": E("attack.kick", "Kick", "A push-kick from behind the shield.", *_kick),
    "casting": E("magic.cast_armed", "Cast with sword and shield", "Lifts the shield hand (holy symbol on the shield) to cast.",
                 ["Clerics and Paladins casting without lowering their guard"],
                 ["Bless", "Cure Wounds", "Sacred Flame", "Spiritual Weapon", "Shield of Faith", "Lay on Hands",
                  "Turn Undead (Channel Divinity)"]),
    "power up": E("buff.power_up", "Rally / power up", "Raises sword and shield, gathering divine or martial power.",
                  ["Auras and rallying moments", "Level-up celebration"],
                  ["Channel Divinity", "Divine Sense", "Aura of Protection", "Second Wind", "Action Surge"]),
    "sheath sword 1": E("weapon.sheathe_hip", "Sheathe sword", "Slides the sword back into its scabbard.", *_stow, prio="core",
                        notes="This pack has no draw clip: play the sheathe in reverse to draw the sword."),
    "sheath sword 2": E("weapon.sheathe_hip", "Sheathe sword (take 2)", "Another sheathe.", *_stow,
                        notes="Play in reverse to draw."),
})

SP["bow"].update({
    "draw arrow": E("ranged.nock", "Draw an arrow", "Pulls an arrow from the quiver and nocks it.",
                    ["The first beat of every ranged attack", "Ammunition tracking (an arrow is spent)"],
                    ["Ranged attack", "Ammunition property"], prio="core"),
    "aim overdraw": E("ranged.aim", "Aim (full draw)", "Draws the bow to full and holds the aim.",
                      ["Readied ranged attacks ('I shoot whoever opens the door')", "A careful aim before a big shot"],
                      ["Ready action (ranged)", "Hunter's Mark", "Steady Aim", "Careful aimed shots"], loop=True, prio="core"),
    "aim recoil": E("ranged.release", "Release (the shot)", "Looses the arrow; the bow kicks with the shot.",
                    ["The moment of the ranged attack roll: the arrow effect spawns on the release frame"],
                    ["Ranged attack roll", "Volley (Hunter)", "Extra Attack (ranged)"], prio="core"),
    "equip bow": E("weapon.draw_back", "Draw bow", "Takes the bow off the back.", *_draw, prio="core"),
    "disarm bow": E("weapon.sheathe_back", "Stow bow", "Slings the bow onto the back.", *_stow),
    "block": E("defend.block", "Bow parry", "Raises the bow to fend off a close attack.",
               ["Melee attacks that miss an archer", "A defensive pose when an enemy closes in"],
               ["Attack misses (AC)", "Dodge action"]),
    "idle 02 looking": E("idle.look", "Idle, looking around", "Bow in hand, scanning the horizon.",
                         ["Scouting", "Keeping watch", "Rangers on overwatch"],
                         ["Perception", "Long rest watch", "Survival (scouting)"], loop=True),
    "idle 03 examine": E("interact.examine", "Examine something", "Looks closely at something, turning it over.",
                         ["Investigation and Study actions", "Identifying an item", "Reading a handout in the world",
                          "Inspecting tracks or clues"],
                         ["Investigation check", "Study action", "Identify", "Arcana check on an object"]),
    "unarmed idle 01": E("idle.stowed", "Idle, bow stowed", "A relaxed idle with the bow on the back.",
                         ["Archers out of combat", "Social scenes"], [], loop=True),
    "fall a loop": E("air.fall", "Falling (loop)", "Falls through the air.",
                     ["Pit traps, collapsing floors, knock-backs off ledges"], ["Falling damage", "Feather Fall"],
                     loop=True),
    "fall a land to standing idle 01": E("air.land", "Land to idle", "Lands from a fall and recovers to standing.",
                                         ["Short drops without damage", "Ending Feather Fall"], ["Short falls", "Feather Fall"]),
    "fall a land to run forward": E("air.land_run", "Land into a run", "Lands from a drop and keeps running.",
                                    ["Jumping down from walls or balconies without stopping", "Chase scenes"],
                                    ["Chase rules", "Dropping down safely (short falls)"]),
    "melee kick": E("attack.kick", "Kick (archer in melee)", "A push-kick to make some space.",
                    ["Shoving an enemy away to get room for a shot"], ["Shove (push)", "Push mastery", "Unarmed Strike"]),
    "melee punch": E("attack.punch", "Punch", "A quick jab.", ["Unarmed strikes", "Bar brawls"],
                     ["Unarmed Strike", "Opportunity attack (unarmed)"]),
})
for d, w in (("forward", "f"), ("back", "b"), ("left", "l"), ("right", "r")):
    SP["bow"][f"aim walk {d}"] = E(
        f"ranged.aim_walk.{w}", f"Aim while walking {DIRW[d]}", f"Walks {DIRW[d]} with the bow drawn.",
        ["Advancing while covering an area", "Archers kiting enemies between shots"],
        ["Ready action while moving", "Moving between attacks (Extra Attack)"], loop=True)

SP["brute"].update({
    "jumping": E("traverse.leap", "Heavy leap", "A massive leap with a ground-shaking landing.",
                 ["Brutes crossing gaps or jumping down on the party", "Boss entrances"],
                 ["Leap / jump traits", "Legendary action: move", "Lair entrance"]),
    "swiping": E("attack.claw", "Claw swipe", "A raking overhead swipe with one arm.",
                 ["Claw attacks", "Multiattack sequences"], ["Claw attack", "Multiattack", "Rend (trolls)"], prio="core"),
    "dying": E("death.heavy", "Heavy death", "A huge body collapses to the ground.",
               ["Boss and large-monster deaths"], ["Death", "0 HP"], prio="core"),
    "breathing idle": E("idle.breathing", "Heavy breathing idle", "Chest heaving as it catches its breath.",
                        ["Bloodied monsters", "Waiting for a Recharge ability", "Lurking in a lair"],
                        ["Bloodied", "Recharge 5-6 not ready", "Lair idle"], loop=True),
    "flexing muscles": E("taunt.flex", "Flexing display", "Flexes and puffs up to intimidate.",
                         ["Monster intros and boss reveals", "Dominance displays", "Finishing a transformation"],
                         ["Intimidation", "Enlarge", "Wild Shape into a brute", "Boss phase two"]),
    "jump attack": E("attack.pounce", "Pounce / leaping slam", "Leaps forward and slams down on the target.",
                     ["Opening attacks from range", "Charge and Pounce traits"],
                     ["Pounce", "Charge", "Trampling Charge", "Legendary action attack"]),
    "punch": E("attack.slam", "Slam punch", "A heavy straight punch.", ["Slam attacks", "Unarmed giants and golems"],
               ["Slam attack", "Fist attack", "Multiattack"]),
    "roaring": E("taunt.roar", "Roar", "Rears back and roars.",
                 ["The start of a boss fight", "Fear effects", "Phase changes and Legendary Resistance being used"],
                 ["Frightful Presence", "Intimidation", "Legendary Resistance", "Lair action", "Rage"], prio="core"),
})

SP["zombie"].update({
    "attack": E("attack.slam", "Zombie lunge", "Lunges with grasping arms and a clumsy strike.",
                ["Undead melee attacks"], ["Slam (zombie)", "Claws (ghoul)", "Multiattack"], prio="core"),
    "death": E("death.collapse", "Undead collapse", "Crumples into a heap.",
               ["Undead destroyed", "Turn Undead destroying weak undead"],
               ["0 HP", "Destroy Undead", "Failed Undead Fortitude"], prio="core"),
    "dying": E("death.alt", "Undead death (variant)", "A longer, twitching death.",
               ["Variety when several undead fall in one fight"], ["0 HP"]),
    "neck bite": E("grapple.bite", "Grab and bite", "Grabs the victim and bites into the neck.",
                   ["Monsters that grapple and then bite", "Horror cinematic moments"],
                   ["Grappled", "Bite after a grapple (vampires)", "Ghoul bite (Paralyzed)", "Lycanthrope bite"]),
    "crawl": E("move.crawl", "Crawl", "Drags itself along the ground with its arms.",
               ["Legless or broken undead", "Any creature moving while Prone (crawling costs extra movement)",
                "Squeezing through low tunnels"],
               ["Prone (crawling)", "Squeezing", "Survived by Undead Fortitude"], loop=True),
    "running crawl": E("move.crawl_fast", "Fast crawl", "Scrambles fast on all fours.",
                       ["Crawling horrors", "Fast undead and feral creatures", "Things scurrying out of a pit"],
                       ["Climbing and crawling monsters", "Dash while Prone"], loop=True),
    "biting": E("feed", "Feeding on a body", "Kneels over a body, biting and tearing.",
                ["Ghouls feeding", "Attacks on an Unconscious target (automatic crits at close range)",
                 "Horror set dressing"], ["Attack on an Unconscious creature", "Ghoul feeding", "Scene ambience"],
                loop=True),
    "scream": E("taunt.scream", "Shriek", "Throws its head back and screams.",
                ["Undead fear effects", "Alerting a horde", "Boss intros"],
                ["Wail (banshee)", "Horrifying Visage (ghost)", "Frightful Presence", "Waking nearby undead"]),
})

_bl = ["Bloodied (at or below half HP)", "Exhaustion", "Slowed (Slow mastery)"]
SP["injured"].update({
    "walk": E("move.walk.f", "Injured walk", "Limps forward clutching a wound.",
              ["Automatic swap when a creature is Bloodied (DM toggle)", "Wounded villagers and survivors",
               "Heavy exhaustion"], _bl, loop=True, prio="core"),
    "walk left turn": E("move.walk.arc_l", "Injured walk, turning left", "Limps along a curve to the left.",
                        ["Bloodied tokens following a curved path"], _bl, loop=True),
    "walk right turn": E("move.walk.arc_r", "Injured walk, turning right", "Limps along a curve to the right.",
                         ["Bloodied tokens following a curved path"], _bl, loop=True),
    "walk backwards": E("move.walk.b", "Injured walk backward", "Limps backward, still facing the danger.",
                        ["Bloodied tokens backing away"], _bl + ["Disengage"], loop=True),
    "backwards turn right": E("move.walk.b_arc_r", "Injured back-step, turning right", "Limps backward while turning right.",
                              ["Bloodied tokens retreating along a curve"], _bl, loop=True),
    "backwards turn left": E("move.walk.b_arc_l", "Injured back-step, turning left", "Limps backward while turning left.",
                             ["Bloodied tokens retreating along a curve"], _bl, loop=True),
    "run": E("move.run.f", "Injured run", "A hobbling, pained run.",
             ["Bloodied tokens dashing or fleeing"], _bl + ["Dash while wounded"], loop=True, prio="core"),
    "run left turn": E("move.run.arc_l", "Injured run, turning left", "Hobbles at a run, curving left.",
                       ["Bloodied tokens running along a curved path"], _bl, loop=True),
    "run right turn": E("move.run.arc_r", "Injured run, turning right", "Hobbles at a run, curving right.",
                        ["Bloodied tokens running along a curved path"], _bl, loop=True),
    "run backwards": E("move.run.b", "Injured run backward", "Hobbles backward fast.",
                       ["Bloodied tokens retreating in a hurry"], _bl + ["Disengage"], loop=True),
    "run backwards right turn": E("move.run.b_arc_r", "Injured backward run, turning right", "Hobbles backward, curving right.",
                                  ["Bloodied retreats along a curve"], _bl, loop=True),
    "run backwards left turn": E("move.run.b_arc_l", "Injured backward run, turning left", "Hobbles backward, curving left.",
                                 ["Bloodied retreats along a curve"], _bl, loop=True),
    "idle": E("idle", "Injured idle", "Hunched over, favoring a wound and breathing hard.",
              ["The Bloodied idle", "Characters just back up from 0 HP", "Wounded NPCs"],
              ["Bloodied", "Healed up from 0 HP", "Exhaustion"], loop=True, prio="core"),
    "stumble idle": E("idle.stumble", "Stumbling idle", "Sways and nearly falls.",
                      ["Exhaustion level 3 or higher", "Stunned", "Dizzy after a heavy blow"],
                      ["Exhaustion", "Stunned", "Concussive hits"], loop=True),
    "wave idle": E("emote.wave_hurt", "Wounded wave for help", "Hurt, but waving someone over.",
                   ["Wounded NPCs calling the party over (quest hooks)", "A revived player asking for help"],
                   ["Asking for the Help action", "Rescue scenes"], loop=True, emote="/help"),
    "hurting idle": E("idle.hurting", "Clutching-wound idle", "Doubled over, pressing on a wound.",
                      ["Ongoing damage such as bleeding or poison", "Near-death NPCs", "Sick or diseased characters"],
                      ["Poisoned", "Ongoing damage", "Disease", "At 1 HP"], loop=True),
    "run jump": E("traverse.jump_run", "Injured running jump", "A painful running leap.",
                  ["Bloodied characters jumping gaps"], ["Long jump while Bloodied"]),
})

_dk = ["Poisoned (DM option)", "Intoxicated (drinking contest, failed Constitution save)", "Confusion spell"]
SP["drunk"].update({
    "idle": E("idle", "Drunk idle", "Sways on unsteady feet.",
              ["Tavern patrons", "Intoxicated player characters after a drinking contest", "The Poisoned condition (DM option)"],
              _dk, loop=True),
    "idle variation": E("idle.alt", "Drunk idle (variation)", "Wobbles, catches their balance, wobbles again.",
                        ["Idle rotation for drunk NPCs and characters"], _dk, loop=True),
    "walk": E("move.walk.f", "Stumbling walk", "Staggers forward, weaving side to side.",
              ["Drunk or Poisoned tokens moving", "Tavern-brawl NPCs", "Carousing downtime scenes"], _dk, loop=True),
    "walking turn": E("move.walk.arc", "Stumbling walk, turning", "Staggers along a curve.",
                      ["Drunk tokens following a curved path"], _dk, loop=True),
    "walk backwards": E("move.walk.b", "Stumbling back-step", "Staggers backward.",
                        ["Drunk tokens backing away", "Recoiling in a tavern argument"], _dk, loop=True),
    "backward walking turn": E("move.walk.b_arc", "Stumbling back-step, turning", "Staggers backward along a curve.",
                               ["Drunk tokens backing away on a curve"], _dk, loop=True),
    "run forward": E("move.run.f", "Drunken run", "A reeling, barely controlled run.",
                     ["Drunk tokens dashing", "Comic chase scenes"], _dk, loop=True),
    "running left turn": E("move.run.arc_l", "Drunken run, turning left", "A reeling run curving left.",
                           ["Drunk tokens running along a curve"], _dk, loop=True),
    "run backward": E("move.run.b", "Drunken backward run", "Reels backward fast.",
                      ["Drunk tokens fleeing backward"], _dk, loop=True),
    "run backward arc right": E("move.run.b_arc_r", "Drunken backward run, curving right", "Reels backward along a curve to the right.",
                                ["Drunk tokens fleeing along a curve"], _dk, loop=True),
    "turn": E("turn", "Drunken turn", "A wobbly turn on the spot.",
              ["Drunk tokens changing facing", "A comic reaction to a natural 1 (DM option)"],
              _dk + ["Natural 1 flourish (optional)"]),
})

_soc = "Outcome cards can play this on the NPC's token; players can also trigger it as an emote."
SP["gesture"].update({
    "look away gesture": E("emote.look_away", "Look away", "Breaks eye contact and turns the head away.",
                           ["An NPC hiding something", "A shy or guilty character", "Refusing to answer"],
                           ["Deception (lying)", "Insight 'tells'", "NPC attitude: Indifferent"], emote="/lookaway", notes=_soc),
    "dismissing gesture": E("emote.dismiss", "Dismissive wave", "Waves someone off: 'go away'.",
                            ["A failed persuasion attempt", "A shopkeeper rejecting a haggle", "A Hostile NPC refusing"],
                            ["Failed Persuasion / Influence", "Haggling fails", "NPC attitude: Hostile"],
                            emote="/dismiss", notes=_soc),
    "weight shift": E("emote.weight_shift", "Impatient weight shift", "Shifts weight from foot to foot, waiting.",
                      ["NPCs waiting on the party", "Idle during conversations", "Players waiting for their turn"],
                      ["Waiting", "Social scene idle"], loop=True, emote="/wait", notes=_soc),
    "sarcastic head nod": E("emote.sarcastic", "Sarcastic nod", "An exaggerated, sarcastic nod.",
                            ["Banter and sarcasm", "Bards mocking enemies"],
                            ["Deception", "Vicious Mockery (flavor)", "Performance (comedy)"], emote="/sarcasm", notes=_soc),
    "shaking head no": E("emote.no", "Shake head: no", "Shakes the head: no.",
                         ["NPCs refusing a request", "Showing the DM's 'Can't' reply to a declaration"],
                         ["Failed Persuasion", "Declaration answered 'Can't'"], emote="/no", notes=_soc),
    "head nod yes": E("emote.yes", "Nod: yes", "Nods yes.",
                      ["NPCs agreeing to a deal", "Showing the DM's 'Just do it' reply to a declaration"],
                      ["Successful Persuasion", "Declaration answered 'Just do it'"], prio="core", emote="/yes", notes=_soc),
    "being cocky": E("emote.cocky", "Cocky swagger", "A smug, swaggering pose.",
                     ["Showing off after a crit or a natural 20", "Bards and rogues bluffing", "Victory poses"],
                     ["Performance", "Deception", "Intimidation", "Natural 20 flourish"], emote="/cocky", notes=_soc),
    "annoyed head shake": E("emote.annoyed", "Annoyed head shake", "Shakes the head in irritation.",
                            ["Irritated NPCs", "Haggling going badly", "Players' frustration emote"],
                            ["NPC attitude worsens", "Failed haggling"], emote="/ugh", notes=_soc),
    "hard head nod": E("emote.nod_firm", "Firm nod", "A single, decisive nod.",
                       ["Accepting orders", "Swearing an oath", "Confirming a plan"],
                       ["Command spell (obeying)", "Oaths and vows", "Agreement"], emote="/nod", notes=_soc),
    "angry gesture": E("emote.angry", "Angry outburst", "An angry, jabbing gesture.",
                       ["NPCs turning Hostile", "Arguments", "Intimidation"],
                       ["Intimidation", "NPC attitude: Hostile", "Failed Persuasion"], emote="/angry", notes=_soc),
    "happy hand gesture": E("emote.happy", "Delighted gesture", "Opens the hands happily.",
                            ["Successful persuasion", "Receiving a reward or loot", "NPCs turning Friendly"],
                            ["Successful Persuasion / Influence", "NPC attitude: Friendly", "Loot found"],
                            emote="/yay", notes=_soc),
    "acknowledging": E("emote.acknowledge", "Acknowledge", "A quick acknowledging gesture: 'got it'.",
                       ["Greetings", "Guards waving people through", "Confirming you'll help an ally"],
                       ["Help action", "Greeting NPCs"], emote="/ok", notes=_soc),
    "lengthy head nod": E("emote.nod_long", "Slow, thoughtful nod", "A long nod while listening.",
                          ["Listening to exposition", "NPCs weighing an offer"], ["Insight (believing someone)", "Listening"],
                          emote="/hmm", notes=_soc),
    "thoughtful head shake": E("emote.doubt", "Doubtful head shake", "Slowly shakes the head, unconvinced.",
                               ["An Insight check that spots a lie", "NPCs who aren't convinced",
                                "The DM asking for clarification on a declaration"],
                               ["Insight (seeing through a lie)", "Persuasion not enough", "Declaration: 'Clarify'"],
                               emote="/doubt", notes=_soc),
    "relieved sigh": E("emote.relief", "Relieved sigh", "Shoulders drop with a big sigh of relief.",
                       ["After being healed or stabilized", "Disarming a trap", "The start of a short rest"],
                       ["Stabilized / successful death save", "Trap disarmed", "Short rest"], emote="/phew", notes=_soc),
})

_amb = "Ambient NPC life in settlements: place it on an NPC with a 'job' and it loops while the scene is active."
SP["village"].update({
    "box idle": E("interact.carry.idle", "Carrying a crate (idle)", "Stands holding a heavy crate.",
                  ["Carrying loot, supplies or an unconscious ally", "Dock and market workers"],
                  ["Carrying (encumbrance)", "Utilize action (lift)"], loop=True, prio="strong"),
    "box walk arc": E("interact.carry.walk", "Carrying a crate (walk)", "Walks along a curve carrying a crate.",
                      ["Carrying loot or a body across the map", "Market-day bustle"],
                      ["Carrying capacity", "Heavily encumbered movement"], loop=True, prio="strong"),
    "box turn": E("interact.carry.turn", "Carrying a crate (turn)", "Turns on the spot holding a crate.",
                  ["Turning while carrying"], ["Carrying"], verify="Two takes: probably left and right."),
    "kneeling idle": E("interact.kneel", "Kneel", "Kneels on one knee, attention on the ground.",
                       ["Stabilizing a dying ally", "Searching the ground or a body", "Picking a lock or disarming a trap",
                        "Praying"],
                       ["Medicine (stabilize)", "Search / Investigation", "Thieves' tools", "Survival (tracking)", "Prayer"],
                       loop=True, prio="core"),
    "dig and plant seeds": E("interact.dig", "Dig and plant", "Digs a hole and plants seeds.",
                             ["Burying or digging up treasure", "Farmers at work", "Druid rituals"],
                             ["Digging for a buried item", "Survival (foraging)", "Plant Growth (flavor)"], notes=_amb),
    "pull plant": E("interact.pull", "Pull up a plant", "Grips something low and pulls it free.",
                    ["Foraging herbs and spell components", "Harvesting", "Uprooting weeds"],
                    ["Herbalism kit", "Survival (foraging)", "Gathering components"], notes=_amb),
    "plant tree": E("interact.plant_tree", "Plant a sapling", "Sets a young tree in the ground and tamps the soil.",
                    ["Druid and nature rituals", "Village life", "Ceremonies and memorials"],
                    ["Plant Growth (flavor)", "Druid rituals"], notes=_amb),
    "plant a plant": E("interact.plant", "Plant a seedling", "Kneels and plants a small plant.",
                       ["Gardeners and farmers", "Burying a small object"], ["Druidcraft (flavor)"], notes=_amb),
    "holding idle": E("interact.hold.idle", "Holding an object (idle)", "Stands holding something in both hands.",
                      ["Presenting an item to an NPC (quest turn-ins)", "Servers carrying trays in taverns",
                       "Showing a handout in the world"],
                      ["Utilize action", "Giving an item"], loop=True, prio="strong"),
    "holding walk": E("interact.hold.walk", "Holding an object (walk)", "Walks carefully holding something.",
                      ["Carrying a lantern, chest or relic", "Tavern servers"], ["Carrying an item"], loop=True),
    "holding turn left": E("interact.hold.turn_l", "Holding an object (turn left)", "Turns left while holding something.",
                           ["Turning while carrying"], []),
    "holding turn right": E("interact.hold.turn_r", "Holding an object (turn right)", "Turns right while holding something.",
                            ["Turning while carrying"], []),
    "watering": E("interact.pour", "Watering / pouring", "Tips a watering can, pouring steadily.",
                  ["Gardeners", "Putting out fires", "Pouring liquid on something"],
                  ["Dousing a fire", "Create or Destroy Water (flavor)"], loop=True, notes=_amb),
    "pick fruit": E("interact.reach_high", "Reach up and pick", "Reaches up to pick something from above.",
                    ["Grabbing an item from a high shelf or ledge", "Pulling a high lever",
                     "Foraging fruit and berries", "Market thieves snatching apples"],
                    ["Utilize action", "Sleight of Hand (lifting goods)", "Survival (foraging)", "Goodberry (flavor)"]),
    "cow milking": E("interact.milk", "Milking", "Sits and milks a cow.", ["Farm and village ambience"],
                     ["Animal Handling (flavor)"], loop=True, notes=_amb),
    "wheelbarrow idle": E("interact.cart.idle", "Wheelbarrow (idle)", "Stands holding a wheelbarrow.",
                          ["Farmers, miners and merchants", "Hauling loot"], ["Carrying heavy loads"], loop=True, notes=_amb),
    "wheelbarrow walk": E("interact.cart.walk", "Wheelbarrow (push)", "Pushes a wheelbarrow along.",
                          ["Carting goods through town", "Hauling a big loot pile", "Grim set dressing"],
                          ["Carrying heavy loads", "Push / drag"], loop=True, notes=_amb),
    "wheelbarrow walk turn": E("interact.cart.turn", "Wheelbarrow (push and turn)", "Pushes a wheelbarrow along a curve.",
                               ["Carts following roads"], ["Push / drag"], loop=True, notes=_amb),
    "wheelbarrow dump": E("interact.cart.dump", "Wheelbarrow (dump)", "Tips the wheelbarrow and dumps its load.",
                          ["Dumping a loot pile in front of the party", "Workers unloading"], ["Utilize action"], notes=_amb),
})

_perf = ["Performance check", "Irresistible Dance (the target dances)", "Festival entertainers",
         "Victory celebrations"]
SP["breakdance"].update({
    "ready": E("perform.dance.ready", "Dance-off ready stance", "Bouncing on the toes, sizing up the floor.",
               ["Just before a performance or dance-off", "Entertainers waiting their turn"], ["Performance (start)"],
               loop=True),
    "uprock": E("perform.dance.toprock", "Uprock (standing steps)", "Sharp standing dance steps aimed at an opponent.",
                ["Dance-off taunts", "Bards hyping the crowd"], ["Performance", "Intimidation through dance"], loop=True),
    "brooklyn uprock": E("perform.dance.toprock", "Brooklyn uprock", "Aggressive, battle-style standing dance steps.",
                         ["Dance-off taunts", "Tavern showdowns"], ["Performance", "Intimidation through dance"], loop=True),
    "uprock var 1": E("perform.dance.toprock", "Uprock variation 1 (loop)", "A looping uprock variation.",
                      ["Longer performances"], _perf, loop=True),
    "uprock var 1 start": E("perform.dance.toprock_in", "Uprock variation 1 (start)", "Steps into the uprock variation.",
                            ["Starting a performance"], _perf),
    "uprock var 1 end": E("perform.dance.toprock_out", "Uprock variation 1 (end)", "Steps out of the uprock variation.",
                          ["Ending a performance"], _perf),
    "uprock var 2": E("perform.dance.toprock", "Uprock variation 2", "Another standing-steps variation.",
                      ["Variety in performances"], _perf, loop=True),
    "uprock to ground": E("perform.dance.drop", "Drop to the floor", "Drops from standing steps down into floor work.",
                          ["Moving into the floor part of a routine"], _perf),
    "footwork 1": E("perform.dance.footwork", "Floor footwork 1", "Fast spinning footwork on the floor.",
                    ["The main loop for the Irresistible Dance target", "Performances in progress"], _perf, loop=True),
    "footwork 2": E("perform.dance.footwork", "Floor footwork 2", "A second floor-footwork pattern.",
                    ["Performance variety"], _perf, loop=True),
    "footwork 3": E("perform.dance.footwork", "Floor footwork 3", "A third floor-footwork pattern.",
                    ["Performance variety"], _perf, loop=True),
    "footwork to idle": E("perform.dance.footwork_out", "Footwork back to standing", "Comes up out of footwork to standing.",
                          ["Ending a floor routine", "Irresistible Dance ends"], _perf),
    "footwork to freeze": E("perform.dance.footwork_freeze", "Footwork into a freeze", "Hits a freeze pose straight out of footwork.",
                            ["Show-stopping finish"], _perf),
    "freezes": E("perform.dance.freeze", "Freeze sequence", "A run of held freeze poses.",
                 ["Finale poses", "Photo-mode poses", "Victory celebration"], _perf),
    "crossleg freeze": E("perform.dance.freeze", "Cross-leg freeze", "A balanced, cross-legged freeze.",
                         ["Finale pose", "Photo mode"], _perf),
    "flair": E("perform.dance.flair", "Flair (power move)", "Legs circling the body in a gymnastic power move.",
               ["Show-stopper moments", "A natural 20 on a Performance check"], _perf + ["Acrobatics"]),
    "1990": E("perform.dance.spin", "Hand spin (the '1990')", "Spins on one hand, body upside-down.",
              ["Spectacular moments in a routine"], _perf + ["Acrobatics"]),
    "swipes": E("perform.dance.swipe", "Swipes (power move)", "Whipping, rotating power moves.",
                ["Spectacular moments in a routine"], _perf + ["Acrobatics"]),
})
for n in (1, 2, 3, 4):
    SP["breakdance"][f"freeze var {n}"] = E("perform.dance.freeze", f"Freeze variation {n}", "A held freeze pose.",
                                            ["Finale poses", "Photo mode", "Victory celebration"], _perf)
for n in (1, 2, 3):
    SP["breakdance"][f"ending {n}"] = E("perform.dance.finish", f"Big finish {n}", "A flashy routine ending.",
                                        ["The end of a performance", "Winning a contest", "Victory after combat"],
                                        _perf + ["Combat won", "Contest won"])

_monk_kick = ["Unarmed Strike (Monk Martial Arts)", "Flurry of Blows", "Stunning Strike (delivery)"]
_evade = (["Attacks that miss a Monk or acrobat", "Successful Dexterity saves"],
          ["Patient Defense (Dodge)", "Dodge action", "Deflect Missiles / Deflect Attacks", "Evasion", "Uncanny Dodge"])


def capoeira(core):
    m = re.fullmatch(r"(.*?)[ ]?(\d)?", core)
    base, num = m.group(1).strip(), m.group(2)
    t = f" {num}" if num else ""
    table = {
        "capoeira": E("martial.sequence", f"Capoeira sequence{t}", "A flowing capoeira sequence of steps, kicks and evasions.",
                      ["Monk demonstrations and training", "Festival performances", "Character-creator showcase for Monks"],
                      ["Performance (martial display)", "Monk Martial Arts"]),
        "armada": E("martial.kick.spin", "Armada (spinning kick)", "A spinning outside crescent kick.",
                    ["Monk unarmed attacks", "Flurry of Blows"], _monk_kick, prio="core"),
        "armada to esquiva": E("martial.kick_evade", "Armada into esquiva", "A spinning kick flowing into a low dodge.",
                               ["Strike, then evade: hit and Disengage"], _monk_kick + ["Patient Defense", "Disengage"]),
        "au": E("martial.acrobatics.cartwheel", "Au (cartwheel)", "A cartwheel.",
                ["Step of the Wind repositioning", "Tumbling past enemies", "Acrobatic entrances"],
                ["Step of the Wind (Disengage or Dash)", "Acrobatics", "Tumbling through an enemy's space"], prio="core"),
        "au to role": E("martial.acrobatics.cartwheel_roll", "Au into role", "A cartwheel flowing into a low spinning roll.",
                        ["Repositioning acrobatically"], ["Step of the Wind", "Acrobatics"]),
        "bencao": E("martial.kick.push", "Bencao (push kick)", "A straight front push kick to the chest.",
                    ["Pushing an enemy away", "Monk pushes"],
                    ["Shove (push)", "Push mastery", "Open Hand Technique (push 15 ft)"], prio="core"),
        "chapa": E("martial.kick.side", f"Chapa (side kick){t}", "A powerful side / back kick.",
                   ["Heavy unarmed hits"], _monk_kick),
        "chapa giratoria": E("martial.kick.spin_back", f"Chapa giratoria (spinning back kick){t}", "A spinning back kick.",
                             ["Big unarmed hits and crits"], _monk_kick + ["Critical hit"]),
        "chapa-giratoria": E("martial.kick.spin_back", "Chapa giratoria (spinning back kick)", "A spinning back kick.",
                             ["Big unarmed hits and crits"], _monk_kick + ["Critical hit"]),
        "chapaeu de couro": E("martial.kick.hook", "Chapeu de couro (spinning hook kick)", "A spinning hook kick.",
                              ["Unarmed finishers"], _monk_kick),
        "esquiva": E("martial.evade", f"Esquiva (evasive duck){t}", "A low evasive duck away from a strike.", *_evade),
        "ginga backward": E("martial.ginga.b", "Ginga backward", "The rocking capoeira base step, drifting backward.",
                            ["Monk movement backward in combat"], ["Disengage", "Unarmored Movement"], loop=True),
        "ginga forward": E("martial.ginga.f", "Ginga forward", "The rocking base step, advancing.",
                           ["Monk movement forward in combat"], ["Unarmored Movement"], loop=True),
        "ginga sideways": E("martial.ginga.side", f"Ginga sideways{t}", "The rocking base step, drifting sideways.",
                            ["Monk sideways movement"], ["Unarmored Movement"], loop=True,
                            verify="Two sideways takes: probably left and right."),
        "ginga variation": E("martial.ginga", f"Ginga stance{t}", "The rocking capoeira base stance, in place.",
                             ["Monk combat idle", "Dodge action pose for Monks", "Ready stance"],
                             ["Dodge action", "Patient Defense", "Ready action"], loop=True, prio="core"),
        "ginga sideways to au": E("martial.ginga_to_cartwheel", "Ginga into au", "From the base step straight into a cartwheel.",
                                  ["Step of the Wind from a ready stance"], ["Step of the Wind", "Acrobatics"]),
        "macaco side": E("martial.acrobatics.flip", "Macaco (back handspring)", "A sideways back handspring / monkey flip.",
                         ["Evasive acrobatics", "Leaping away (double jump distance)"],
                         ["Step of the Wind (jump distance doubled)", "Acrobatics", "Disengage"]),
        "martelo": E("martial.kick.round", f"Martelo (roundhouse){t}", "A roundhouse kick.", ["Fast unarmed strikes"],
                     _monk_kick),
        "martelo do chau": E("martial.kick.ground", "Martelo do chão (ground roundhouse)",
                             "A roundhouse kick launched from a hand on the ground.",
                             ["Attacking from a low position", "Rising from Prone into an attack"],
                             _monk_kick + ["Standing up from Prone"]),
        "martelo do chau sem mao": E("martial.kick.ground_nohands", "Martelo do chão sem mão (no hands)",
                                     "A ground-launched roundhouse kick without using the hands.",
                                     ["Showy unarmed finishers"], _monk_kick),
        "meia lua de compasso": E("martial.kick.compass", "Meia lua de compasso (spinning heel kick)",
                                  "A low spinning heel kick with a hand on the floor.",
                                  ["Heavy unarmed hits", "Stunning Strike moments"], _monk_kick + ["Critical hit"]),
        "meia lua de compasso back": E("martial.kick.compass_b", "Meia lua de compasso (reverse)",
                                       "A reverse spinning heel kick.", ["Heavy unarmed hits"], _monk_kick),
        "meia lua de frente": E("martial.kick.crescent", "Meia lua de frente (front crescent kick)",
                                "A front crescent kick sweeping across.", ["Unarmed strikes"], _monk_kick),
        "pontera": E("martial.kick.snap", "Pontera (snap kick)", "A quick front snap kick with the toes.",
                     ["Fast jabs", "Unarmed opportunity attacks"], ["Unarmed Strike", "Opportunity attack (unarmed)"]),
        "queshada": E("martial.kick.outside", f"Queixada (outside crescent kick){t}", "An outside crescent kick.",
                      ["Unarmed strikes"], _monk_kick),
        "rasteira": E("martial.sweep", f"Rasteira (leg sweep){t}", "A low sweep that takes the legs out.",
                      ["Knocking an enemy Prone"],
                      ["Topple mastery", "Shove (knock Prone)", "Open Hand Technique (knock Prone)"], prio="core"),
        "troca": E("martial.acrobatics.switch", f"Troca (acrobatic switch){t}", "An acrobatic switch of stance in the air.",
                   ["Flashy repositioning", "Performances"], ["Acrobatics", "Step of the Wind"]),
    }
    return table.get(core) or table.get(base)


# ----------------------------------------------------------------------------------
# Game moments -> which slots to play. This is what Lantern's animation director reads.
# ----------------------------------------------------------------------------------
EVENT_MAP = [
    ("token_idle", "A token standing still", ["idle", "idle.alt", "idle.look", "idle.long"],
     "Cycle variants every 8-20 s so tokens never stand frozen; idle.long for the Away status."),
    ("token_move", "A token moves along a path", ["move.walk.*", "move.run.*", "move.run_stop", "turn.*"],
     "Walk outside combat, run in combat. Use strafe or backward clips when moving while facing a target."),
    ("dash", "Dash action", ["move.sprint", "move.run.f"], ""),
    ("disengage", "Disengage action", ["move.walk.b", "dodge.b", "martial.acrobatics.cartwheel"], ""),
    ("dodge_action", "Dodge action (held until your next turn)",
     ["defend.block_idle", "defend.ward_idle", "defend.crouch_block_idle", "martial.ginga"], ""),
    ("hide", "Hide action / moving while hidden",
     ["stealth.cover.enter", "crouch.enter", "crouch.idle", "stealth.sneak.*", "stealth.cover_sneak.*", "crouch.walk.*"], ""),
    ("combat_start", "Initiative is rolled", ["weapon.draw_*", "taunt.battlecry", "taunt.roar", "taunt.scream"],
     "Everyone draws weapons while the initiative dice roll."),
    ("combat_end", "Combat ends", ["weapon.sheathe_*", "emote.relief", "taunt.chest_thump"],
     "Then switch armed tokens to the 'unarmed' set."),
    ("melee_attack", "Melee attack roll",
     ["attack.slash", "attack.overhead", "attack.combo (Extra Attack)", "attack.basic (opportunity attacks)",
      "attack.claw / attack.slam (monsters)", "martial.kick.* (Monks)"],
     "The impact frame lines up with the moment the dice result is revealed."),
    ("attack_hit", "An attack hits", ["hit.small.<dir>", "hit.large.<dir> (crit or big damage)", "hit.large.gut"],
     "Direction = from the target toward the attacker."),
    ("attack_miss", "An attack misses",
     ["defend.block_hit", "defend.ward_hit", "dodge.<dir>", "martial.evade"],
     "A miss plays a block or dodge on the TARGET, so armor and AC look like they did something."),
    ("ranged_attack", "Ranged weapon attack", ["ranged.nock", "ranged.aim", "ranged.release"],
     "The projectile effect spawns on the release frame."),
    ("spell_attack", "Spell attack / single target", ["magic.bolt_1h", "magic.bolt_2h"], ""),
    ("spell_area", "Area spell / saving-throw spell", ["magic.area"], ""),
    ("spell_support", "Healing, buff and utility spells",
     ["magic.cast_1h", "magic.cast_armed", "magic.cast_quick"], ""),
    ("spell_big", "Big channelled, control or summoning spell", ["magic.cast_2h"], ""),
    ("defensive_reaction", "Shield spell and other defensive reactions", ["defend.ward_hit", "defend.block_hit"], ""),
    ("shove_grapple", "Shove / Grapple / Topple / Push",
     ["attack.kick", "martial.kick.push", "martial.sweep (knock Prone)", "attack.spin_low", "grapple.bite (monsters)"], ""),
    ("aoe_save_success", "Successful DEX save against an area", ["dodge.dive", "dodge.<dir>", "martial.evade"], ""),
    ("zero_hp", "Reduced to 0 HP", ["death.<dir>", "death.armed", "death.heavy"],
     "Hold the last frame while Unconscious; play it in REVERSE when the character is healed back up."),
    ("bloodied", "HP drops to half or less", ["swap the locomotion and idle set to: injured"], "DM toggle."),
    ("poisoned", "Poisoned / intoxicated / Confusion", ["swap the locomotion and idle set to: drunk"], "DM toggle."),
    ("prone", "Prone", ["move.crawl", "death.* last frame (lying down)", "crouch.exit (standing up)"], ""),
    ("frightened", "Frightened", ["hit.small.front", "move.walk.b"], "Back away from the source of the fear."),
    ("stunned", "Stunned / Incapacitated", ["idle.stumble", "idle.hurting"], ""),
    ("paralyzed_petrified", "Paralyzed / Petrified", ["(freeze the current pose)"],
     "Pause the animation; Petrified adds a stone material."),
    ("power_moment", "Rage, Action Surge, Channel Divinity, level up",
     ["taunt.battlecry", "buff.power_up", "taunt.flex"], ""),
    ("falling", "Falling", ["air.fall", "air.land_hard", "air.land_roll", "air.land", "air.land_run"],
     "A hard landing when damage is taken; a roll on a successful save or Slow Fall."),
    ("social_check", "Persuasion / Deception / Intimidation / Insight outcome", ["emote.*"],
     "The outcome card can trigger a matching gesture on the NPC token."),
    ("declaration_reply", "The DM answers a declaration",
     ["emote.yes (Just do it)", "emote.no (Can't)", "emote.doubt (Clarify)"], "Optional flourish."),
    ("performance", "Performance check / Irresistible Dance / festivals", ["perform.dance.*", "martial.sequence"], ""),
    ("monk", "Monk: Martial Arts, Flurry of Blows, Patient Defense, Step of the Wind",
     ["martial.kick.*", "martial.evade", "martial.ginga", "martial.acrobatics.*"], ""),
    ("victory", "A fight won / natural 20 / contest won",
     ["taunt.chest_thump", "emote.cocky", "perform.dance.finish", "buff.power_up"], ""),
    ("examine", "Investigation, Study, Medicine, lockpicking", ["interact.examine", "interact.kneel"], ""),
    ("carry", "Carrying a body, loot or a chest", ["interact.carry.*", "interact.hold.*"], ""),
    ("ambient", "Settlement life", ["interact.* (village set)", "idle.look", "drunk set (taverns)"],
     "NPCs get a 'job' that loops while the scene is active."),
]

CATEGORY = {"idle": "idle", "move": "locomotion", "turn": "locomotion", "traverse": "traversal", "air": "traversal",
            "crouch": "stealth", "stealth": "stealth", "weapon": "equipment", "attack": "melee", "ranged": "ranged",
            "magic": "magic", "defend": "defense", "dodge": "defense", "hit": "hit reaction", "death": "death",
            "buff": "buff", "taunt": "taunt", "emote": "social", "interact": "interaction", "perform": "performance",
            "martial": "martial arts", "grapple": "grapple", "feed": "creature behavior"}
PHASE = {"social": "3.10 chat emotes + 9 NPC reactions", "interaction": "9 world & NPC life",
         "performance": "9 festivals & cinematics", "idle": "5.11 preview + 7.7 tokens"}

PRIMARY_SETS = {"base_m", "caster", "axe_1h", "greatsword", "sword_shield", "bow", "brute", "zombie", "injured"}


def split_take(stem):
    s = stem.lower().strip()
    m = re.search(r"\s*\((\d+)\)$", s)
    if m:
        return s[:m.start()].strip(), int(m.group(1))
    return s, None


def classify(set_id, name):
    sid, core = set_id, name
    if set_id == "axe_1h" and name.startswith("unarmed ") and not name.startswith("unarmed equip"):
        sid = "unarmed"
    for p in PREFIXES.get(sid, []):
        if core.startswith(p):
            core = core[len(p):]
            break
    return sid, core


def build(packs_dir):
    entries, by_key, pack_rows, unmatched = [], {}, [], []
    ids, seen_cores = set(), set()
    for stem, set_id in PACKS.items():
        zp = packs_dir / f"{stem}.zip"
        if not zp.exists():
            pack_rows.append(dict(zip=zp.name, status="missing"))
            continue
        added = merged = 0
        with zipfile.ZipFile(zp) as zf:
            files = [i for i in zf.infolist() if not i.is_dir()]
            for info in files:
                fn = info.filename
                if fn.startswith("Ch45"):
                    continue
                name, take = split_take(Path(fn).stem)
                key = (name, info.file_size)
                prev = by_key.get(key)
                if prev is not None and prev["source"]["pack"] != stem:
                    prev["source"]["also_in"].append(f"{stem}/{fn}")
                    merged += 1
                    continue
                sid, core = classify(set_id, name)
                spec = SP[sid].get(core)
                if spec is None and sid == "capoeira":
                    spec = capoeira(core)
                if spec is None:
                    spec = standard(sid, core, take)
                if spec is None:
                    unmatched.append(f"{stem}/{fn}")
                    continue
                e = json.loads(json.dumps(spec))  # copy the shared dicts
                if take and take > 1:
                    e["title"] += f" (take {take})"
                    if not e.get("verify"):
                        e["verify"] = TAKE
                secs = clip_seconds(zf.read(info))
                base_id = f"{sid}.{e['slot']}" + (f".v{take}" if take and take > 1 else "")
                uid, k = base_id, 2
                while uid in ids:
                    uid = f"{base_id}_{k}"
                    k += 1
                ids.add(uid)
                if (sid, core) in seen_cores and not take and not e.get("verify"):
                    e["verify"] = (f"Same move as {base_id}, from a separate download. "
                                   "Compare the two and keep the better one.")
                seen_cores.add((sid, core))
                cat = CATEGORY.get(e["slot"].split(".")[0], "other")
                prio = e.pop("priority") or SETS[sid]["default_prio"]
                if prio == "core" and sid not in PRIMARY_SETS:
                    prio = "strong"
                entry = OrderedDict(
                    id=uid, name=e.pop("title"), set=sid, slot=e.pop("slot"), category=cat,
                    seconds=secs, frames_30fps=round(secs * 30) if secs else None, loop=e.pop("loop"),
                    priority=prio, who=SETS[sid]["who"], description=e.pop("description"),
                    use_in_game=e.pop("use_in_game"), dnd_hooks=e.pop("dnd_hooks"),
                    lantern_phase=PHASE.get(cat, "7.7 animation system"),
                    source=OrderedDict(pack=stem, file=fn, size_bytes=info.file_size, also_in=[]),
                )
                if e.get("emote_command"):
                    entry["emote_command"] = e["emote_command"]
                if e.get("notes"):
                    entry["notes"] = e["notes"]
                if e.get("verify"):
                    entry["verify_on_import"] = e["verify"]
                entries.append(entry)
                by_key[key] = entry
                added += 1
        pack_rows.append(OrderedDict(zip=zp.name, set=set_id, files=len(files), animations=len(files) - 1,
                                     unique_added=added, merged_as_duplicates=merged))
    return entries, pack_rows, unmatched


def to_json(entries, pack_rows):
    total = sum(p.get("animations", 0) for p in pack_rows)
    secs = sum(e["seconds"] or 0 for e in entries)
    return OrderedDict(
        schema_version=1,
        library="lantern.animations",
        generated_on=date.today().isoformat(),
        generator="tools/build_animation_library.py",
        summary=OrderedDict(
            packs=len(pack_rows), files_in_packs=sum(p.get("files", 0) for p in pack_rows),
            animation_files=total, unique_animations=len(entries), duplicates_merged=total - len(entries),
            base_meshes_skipped=sum(1 for p in pack_rows if p.get("files")),
            total_unique_seconds=round(secs, 1),
            by_priority={p: sum(1 for e in entries if e["priority"] == p) for p in ("core", "strong", "flavor")},
            loops=sum(1 for e in entries if e["loop"]),
            needs_preview_check=sum(1 for e in entries if e.get("verify_on_import")),
        ),
        godot_import=OrderedDict(
            engine="Godot 4.7.2",
            format="FBX, through Godot's built-in FBX importer",
            rig="Mixamo skeleton (bones named mixamorig:*). Every clip in all 20 packs shares it.",
            base_mesh="Ch45_nonPBR.fbx ships in every pack (20 copies of one Mixamo character). Import it once, as a test mannequin.",
            retarget="Import with a BoneMap using SkeletonProfileHumanoid (Mixamo bone names map automatically) and rename the skeleton to GeneralSkeleton, so one library plays on every humanoid model.",
            libraries="One AnimationLibrary per 'set'. Animations are named by 'slot' (for example sword_shield/attack.slash).",
            loop_flags="Set from each entry's 'loop' field by an import script, never by hand.",
            root_motion="Locomotion should be in place (Lantern moves the token itself); leaps, dives, slides and rolls keep their root motion. Check each clip on import.",
            fps=30,
            fallback="When a set lacks a slot, use the set's 'fallback' set (ending at base_m).",
        ),
        license_note="Mixamo animations are royalty-free to use inside your own projects, including commercial ones, but the raw files must not be redistributed on their own. Keep them out of any public repository or download.",
        sets=OrderedDict((k, OrderedDict(label=v["label"], summary=v["summary"], who=v["who"], gear=v["gear"],
                                         fallback=v["fallback"])) for k, v in SETS.items()),
        event_map=[OrderedDict(event=a, moment=b, play=c, notes=d) for a, b, c, d in EVENT_MAP],
        packs=pack_rows,
        animations=entries,
    )


def to_markdown(lib):
    s = lib["summary"]
    L = []
    w = L.append
    w("# Lantern Animation Library")
    w("")
    w(f"*Generated {lib['generated_on']} by `{lib['generator']}`. Machine-readable version: "
      "[animation_library.json](../assets/animations/animation_library.json). Don't edit this file by hand: "
      "change the generator and run it again.*")
    w("")
    w(f"**{s['unique_animations']} unique animations** from {s['packs']} Mixamo packs ({s['animation_files']} animation files; "
      f"{s['duplicates_merged']} re-downloads merged; {s['base_meshes_skipped']} copies of the base mesh skipped). "
      f"Total unique footage: {s['total_unique_seconds'] / 60:.1f} minutes. Priority: {s['by_priority']['core']} core · "
      f"{s['by_priority']['strong']} strong · {s['by_priority']['flavor']} flavor. "
      f"{s['needs_preview_check']} clips need a quick preview check (their exact direction or style isn't in the file name).")
    w("")
    w("**Priority:** **core** = needed for the Phase 7.7 animation system to work · **strong** = big value, add early · "
      "**flavor** = ambience and fun.")
    w("")
    w("## How Lantern uses these")
    w("")
    w("1. Every token has a **set** (its stance: sword & shield, caster, brute…). The animation director asks for a "
      "**slot** (`attack.slash`, `hit.small.left`, `death.backward`…) and plays that set's clip. If the set has no clip "
      "for the slot, it falls back to the set's fallback, ending at `base_m`.")
    w("2. **Game moments → slots** are listed below. This is how dice results, conditions and declarations become motion.")
    w("3. **Swap-in sets** change a token's whole feel: *Bloodied → injured*, *Poisoned → drunk* (DM toggles).")
    w("4. Equipment drives the set: equip a greatsword and the token switches to `greatsword`; stow it and it switches to "
      "`unarmed`.")
    w("")
    w("### Godot import")
    for k, v in lib["godot_import"].items():
        w(f"- **{k.replace('_', ' ')}:** {v}")
    w(f"- **license:** {lib['license_note']}")
    w("")
    w("## Game moments → animations")
    w("")
    w("| Moment | Play | Notes |")
    w("|---|---|---|")
    for ev in lib["event_map"]:
        w(f"| {ev['moment']} | {', '.join(f'`{p}`' for p in ev['play'])} | {ev['notes']} |")
    w("")
    w("## Packs")
    w("")
    w("| Pack | Set | Animations | New | Merged as duplicates |")
    w("|---|---|---|---|---|")
    for p in lib["packs"]:
        w(f"| {p['zip']} | `{p.get('set', '')}` | {p.get('animations', '')} | {p.get('unique_added', '')} | "
          f"{p.get('merged_as_duplicates', '')} |")
    w("")
    w("## Sets")
    w("")
    w("| Set | What it's for | Gear | Falls back to |")
    w("|---|---|---|---|")
    for k, v in lib["sets"].items():
        w(f"| `{k}` **{v['label']}** | {v['summary']} | {v['gear'] or '—'} | `{v['fallback'] or '—'}` |")
    w("")
    for sid, sv in lib["sets"].items():
        rows = [e for e in lib["animations"] if e["set"] == sid]
        if not rows:
            continue
        w(f"## {sv['label']} (`{sid}`) — {len(rows)} animations")
        w("")
        w(f"*{sv['summary']}*")
        w("")
        w("| Animation | Length | Loop | Priority | What it is | Best used for | D&D hooks |")
        w("|---|---|---|---|---|---|---|")
        for e in rows:
            src = e["source"]
            also = f"<br>also in: {', '.join(src['also_in'])}" if src["also_in"] else ""
            ver = f"<br>⚠️ *Preview check:* {e['verify_on_import']}" if e.get("verify_on_import") else ""
            note = f"<br>*{e['notes']}*" if e.get("notes") else ""
            emote = f"<br>Emote: `{e['emote_command']}`" if e.get("emote_command") else ""
            length = f"{e['seconds']:.2f}s" if e["seconds"] else "?"
            w(f"| **{e['name']}**<br>`{e['id']}`<br><sub>{src['pack']} / {src['file']}</sub>{also} | {length} | "
              f"{'yes' if e['loop'] else ''} | {e['priority']} | {e['description']}{note}{ver} | "
              f"{'; '.join(e['use_in_game'])}{emote} | {'; '.join(e['dnd_hooks']) or '—'} |")
        w("")
    return "\n".join(L) + "\n"


def main():
    packs_dir, out_json, out_md = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    entries, pack_rows, unmatched = build(packs_dir)
    if unmatched:
        print("UNMATCHED (add knowledge for these):")
        for u in unmatched:
            print("  ", u)
    lib = to_json(entries, pack_rows)
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_md.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(lib, indent=2, ensure_ascii=False), encoding="utf-8")
    out_md.write_text(to_markdown(lib), encoding="utf-8")
    print(json.dumps(lib["summary"], indent=1))


if __name__ == "__main__":
    main()
