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


static func ask(title_text: String, message_text: String, confirm_label: String = "Confirm", danger: bool = false, cancel_label: String = "Cancel", parent: Node = null) -> ConfirmDialog:
	var d := ConfirmDialog.new()
	d.set_title(title_text)
	d.set_message(message_text)
	d.cancel_button = d.add_button(cancel_label, false, &"", danger)
	d.confirm_button = d.add_button(confirm_label, true, &"DangerButton" if danger else &"PrimaryButton", not danger)
	d.closed.connect(d._on_closed)
	d.open(parent)
	return d


func _on_closed(accepted: bool) -> void:
	if accepted:
		confirmed.emit()
	else:
		cancelled.emit()
