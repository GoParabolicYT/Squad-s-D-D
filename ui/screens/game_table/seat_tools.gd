class_name SeatTools
extends HBoxContainer
## A player's own tools at the table (ux audit P0 9), the same as on the lobby's You card, one click each:
## Raise hand (the DM sees it without being interrupted), Step away (your seat and hero stay yours) and
## the X-card (the DM is told someone tapped it, never who). They're lobby requests, so they work the
## same wherever the player is; `request` sends them (Net.seat.lobby_request unless a test sets its own).

## Called with (op, args); returns a Result.
var request: Callable = func(op: String, args: Dictionary) -> Result:
	if Net.seat == null:
		return Result.fail(&"offline", "You're not at a table.")
	return Net.seat.lobby_request(op, args)
var hand_button: Button
var away_button: Button
var x_card_button: Button

var _hand := false
var _away := false


func _init() -> void:
	name = "SeatTools"
	add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hand_button = Screen.button("Raise hand", &"", func() -> void: _send("hand", {"up": not _hand}))
	hand_button.name = "Hand"
	hand_button.tooltip_text = "Gets the DM's attention without interrupting. Press it again to lower your hand."
	add_child(hand_button)
	away_button = Screen.button("Step away", &"FlatButton", func() -> void: _send("step_away", {"away": not _away}))
	away_button.name = "Away"
	away_button.tooltip_text = "Marks you as away for a moment. Your seat and your hero stay yours. Press it again when you're back."
	add_child(away_button)
	x_card_button = Screen.button("X-card", &"DangerButton", tap_x_card)
	x_card_button.name = "XCard"
	x_card_button.tooltip_text = "Tap to skip or change what's happening. Nobody is told it was you."
	add_child(x_card_button)


## Shows this player's state from their lobby view's "you" (hand up, away).
func show_you(you: Dictionary) -> void:
	_hand = bool(you.get("hand", false))
	_away = String(you.get("status", "here")) == "away"
	hand_button.text = "Lower hand" if _hand else "Raise hand"
	away_button.text = "I'm back" if _away else "Step away"


## Asks first (one more click, never a reason); returns the question (for tests).
func tap_x_card() -> ConfirmDialog:
	var d := Confirm.ask("Tap the X-card?", "The DM is told someone tapped it, never who. No explanation needed.", "Tap the X-card", true, "Cancel")
	d.confirmed.connect(func() -> void:
		if _send("x_card", {}).ok:
			Bus.toast("The DM has been told. Thank you for saying so.", Bus.SUCCESS))
	return d


func _send(op: String, args: Dictionary) -> Result:
	var r := request.call(op, args) as Result
	if r == null:
		r = Result.fail(&"no_answer", "That didn't reach the table.")
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
	return r
