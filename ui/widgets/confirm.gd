class_name Confirm
extends RefCounted
## "Are you sure?" dialogs: Confirm.ask(...) opens a ConfirmDialog and returns it, so callers can connect
## `confirmed` / `cancelled`. It lives outside confirm_dialog.gd on purpose: a script that extends another
## script class (ConfirmDialog extends Modal) must not build its own class in a static function, or Godot
## 4.7.2 leaks a whole cluster of scripts at exit (docs/adr/0006-no-self-type-checks.md, second follow-up).


static func ask(title_text: String, message_text: String, confirm_label: String = "Confirm", danger: bool = false, cancel_label: String = "Cancel", parent: Node = null) -> ConfirmDialog:
	var d := ConfirmDialog.new()
	d.set_title(title_text)
	d.set_message(message_text)
	d.cancel_button = d.add_button(cancel_label, false, &"", danger)
	d.confirm_button = d.add_button(confirm_label, true, &"DangerButton" if danger else &"PrimaryButton", not danger)
	d._wire()
	d.open(parent)
	return d
