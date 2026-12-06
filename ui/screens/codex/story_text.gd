class_name StoryText
extends RefCounted
## Showing codex text: section bodies with clickable [[links]] (user text is escaped, never run as markup),
## reference tables, and numbers with thousands separators. Shared by the DM's codex and the players'.


## A RichTextLabel for `body`. [[Title]] becomes a link when a page with that title is in `pages` (the
## reader's own pages, so a player never sees a link to a page they don't know); `on_link(title)` opens it.
static func rich(body: String, pages: Dictionary, on_link: Callable) -> RichTextLabel:
	var known := {}
	for id: Variant in pages:
		var p: Dictionary = pages[id]
		known[String(p.get("title", "")).to_lower()] = true
		for a: Variant in p.get("aka", []):
			known[String(a).to_lower()] = true
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = true
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.custom_minimum_size.x = 100
	rt.add_theme_font_size_override("normal_font_size", UiTokens.SIZE_BODY - 1)
	rt.add_theme_color_override("default_color", UiTokens.TEXT)
	var out := ""
	var rest := body
	var re := RegEx.create_from_string(CodexModule.LINK)
	while true:
		var m := re.search(rest)
		if m == null:
			out += escape(rest)
			break
		out += escape(rest.substr(0, m.get_start()))
		var t := m.get_string(1).strip_edges()
		if known.has(t.to_lower()):
			out += "[url=%s][color=#%s]%s[/color][/url]" % [t.uri_encode(), UiTokens.ACCENT.to_html(false), escape(t)]
		else:
			out += escape(t)
		rest = rest.substr(m.get_end())
	rt.text = out
	if on_link.is_valid():
		rt.meta_clicked.connect(func(meta: Variant) -> void: on_link.call(String(meta).uri_decode()))
	return rt


## User text made safe for BBCode: every [ becomes [lb].
static func escape(text: String) -> String:
	return text.replace("[", "[lb]")


## A {"columns", "rows"} reference table as a grid.
static func table(v: Variant) -> Control:
	var d: Dictionary = v if v is Dictionary else {}
	var cols: Array = d.get("columns", [])
	var rows: Array = d.get("rows", [])
	var box := PanelContainer.new()
	box.theme_type_variation = &"Sunken"
	var grid := GridContainer.new()
	grid.columns = maxi(cols.size(), 1)
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	box.add_child(grid)
	for c: Variant in cols:
		var l := DmUi.small(String(c), UiTokens.SIZE_SMALL)
		l.add_theme_color_override("font_color", UiTokens.ACCENT)
		grid.add_child(l)
	for r: Variant in rows:
		var row: Array = r
		for i in range(grid.columns):
			grid.add_child(DmUi.small(String(row[i]) if i < row.size() else "", UiTokens.SIZE_SMALL))
	return box


## 12,400
static func thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out
