class_name AppPaths
extends RefCounted
## Where Lantern keeps its files: everything under the user folder (%APPDATA%\Lantern on Windows).
##
## Run with `-- --profile=<name>` to use a separate set of files. Tests use `--profile=test` so they never
## touch your real settings, and Phase 3 uses profiles to run a host and a player on one PC.


static func profile() -> String:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--profile="):
			return _clean(arg.substr("--profile=".length()))
	return ""


static func root() -> String:
	var p := profile()
	return "user://" if p.is_empty() else "user://profiles/%s/" % p


static func settings_file() -> String:
	return root() + "settings.json"


static func logs_dir() -> String:
	return root() + "logs/"


static func campaigns_dir() -> String:
	return root() + "campaigns/"


static func characters_dir() -> String:
	return root() + "characters/"


## Only letters, digits, - and _, so a profile name can't climb out of the user folder.
static func _clean(name: String) -> String:
	var out := ""
	for ch: String in name.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "-" or ch == "_":
			out += ch
	return out.left(32)
