class_name ConfirmDialog
extends Modal
## "Are you sure?", only for things Undo can't bring back (leaving a table, resetting every setting).
## Everything else does the action at once and offers Undo in a toast: "nothing is final".
##
## For a dangerous action, Cancel has the keyboard focus, so a stray Enter does no harm.

signal confirmed
signal cancelled

var confirm_button: Button
var cancel_button: Button


## Opened through Confirm.ask() (ui/widgets/confirm.gd): a script that extends another script class must not
## build its own class in a static function, or a whole cluster of scripts leaks at exit
## (docs/adr/0006-no-self-type-checks.md, second follow-up).
func _wire() -> void:
	closed.connect(_on_closed)


func _on_closed(accepted: bool) -> void:
	if accepted:
		confirmed.emit()
	else:
		cancelled.emit()
