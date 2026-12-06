class_name HelpTour
extends RefCounted
## The first-run tours: a few steps that ring one control each and say what it's for. Skippable, "don't show
## again", and re-openable from Help (F1 ▸ Take the tour). A step whose control isn't on screen just shows its
## words. Controls are found by node name on the screen that's showing (Actions.find_control).

const DM := "dm_table"
const PLAYER := "player_table"


static func for_role(role: String) -> String:
	return DM if role == "dm" else PLAYER


## [{title, text, control}] for a tour.
static func steps(tour: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if tour == DM:
		out.append(_s("You run the table", "The board is yours: build the scene, reveal it, run fights. Almost everything can be undone with Ctrl+Z.", ""))
		out.append(_s("Every DM action, sorted", "Scene and maps, places and doors, the party, battle, story, sky, sound, the time machine: all here, with search. F2 opens it too.", "ActionsButton"))
		out.append(_s("World powers", "Weather, time of day and light, lingering zones, and enemies in or out. Everyone sees it at once.", "PowersButton"))
		out.append(_s("Set the scene", "Hides the table from players while you build; press Reveal when it's ready.", "SetScene"))
		out.append(_s("Fights", "Start a fight: the party, monsters, the map's tokens, then initiative. It docks beside the board.", "Fight"))
		out.append(_s("The table's menu", "Esc: the Command Center, settings, back to the lobby, end the session.", "Menu"))
		out.append(_s("Help, any time", "Press F1 or ? and type what you want to do: \"teleport players\", \"undo\", \"weather\".", "HelpButton"))
	else:
		out.append(_s("Welcome to the table", "Drag to look around, wheel to zoom, W A S D to move the view, F to find your hero.", ""))
		out.append(_s("Your character sheet", "Everything about your hero. Click any number on it to roll.", "Sheet"))
		out.append(_s("Your turn", "Plan what you'll do and send it to the DM. When the DM asks for a roll, a big Roll button appears here.", "Turns"))
		out.append(_s("Chat", "Talk, whisper (/w name), roll (/r 1d20+5). Unread lines show on the bar.", "ChatToggle"))
		out.append(_s("Fights", "When a fight starts, Join the fight appears at the bottom right, and your hero bar glows on your turn.", "Fight"))
		out.append(_s("Your actions", "Everything you can do, sorted: your hero, your turn, talking, dice, looking around.", "ActionsButton"))
		out.append(_s("Help, any time", "Press F1 or ? and type what you want to do: \"whisper\", \"level up\", \"move my token\".", "HelpButton"))
	return out


static func _s(title: String, text: String, control: String) -> Dictionary:
	return {"title": title, "text": text, "control": control}
