class_name FactionWebPanel
extends DmPanel
## The faction relationship web (campaign feature C4): every ally, rival and cooperation link, with links
## the players don't know dashed. Click a link to reveal it (each link separately) or change it.

var _web: FactionWeb
var _info: HFlowContainer
var _selected := ""


func watches() -> PackedStringArray:
	return PackedStringArray([TrackModule.RELATIONS, TrackModule.TRACKS, CodexModule.ROOT, "session/roster"])


func build() -> void:
	var legend := HFlowContainer.new()
	legend.add_theme_constant_override("h_separation", 6)
	legend.add_theme_constant_override("v_separation", 4)
	add_child(legend)
	for kind: String in ["ally", "rival", "cooperation"]:
		legend.add_child(DmUi.chip(kind.capitalize(), DmUi.KIND_COLORS[kind]))
	legend.add_child(DmUi.small("Dashed: the players don't know", UiTokens.SIZE_CAPTION, &"Caption"))
	_web = FactionWeb.new()
	_web.link_clicked.connect(func(id: String) -> void:
		_selected = id
		_fill_info())
	add_child(_web)
	_info = HFlowContainer.new()
	_info.add_theme_constant_override("h_separation", 6)
	_info.add_theme_constant_override("v_separation", 4)
	add_child(_info)


func refresh() -> void:
	var s := state()
	var links := TrackModule.relations(s)
	var nodes := {}
	var region_of := {}
	for t: Variant in TrackModule.all(s).values():
		var td: Dictionary = t
		var att: Dictionary = td.get("attached", {})
		if String(att.get("kind", "")) == "faction":
			region_of[String(att.get("id", ""))] = String((td.get("group", {}) as Dictionary).get("region", ""))
	var list: Array = []
	for id: String in links:
		var l: Dictionary = links[id]
		for end: Array in [[l["a"], l.get("a_name", l["a"])], [l["b"], l.get("b_name", l["b"])]]:
			var nid := String(end[0])
			if not nodes.has(nid):
				nodes[nid] = {"id": nid, "name": String(end[1]), "region": region_of.get(nid, "")}
		list.append({"id": id, "a": l["a"], "b": l["b"], "kind": l.get("kind", ""), "hidden": Vis.is_hidden(l.get("vis"))})
	_web.show_web(nodes.values(), list)
	if not links.has(_selected):
		_selected = ""
	_fill_info()


func _fill_info() -> void:
	DmUi.clear(_info)
	var s := state()
	var l := StoryUtil.dict_at(s, TrackModule.RELATIONS + "/" + _selected) if not _selected.is_empty() else {}
	if l.is_empty():
		var hint := DmUi.small("Click a link to reveal or change it." if not TrackModule.relations(s).is_empty() else "No links between factions yet.", UiTokens.SIZE_CAPTION, &"Caption")
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_info.add_child(hint)
		return
	var t := DmUi.small("%s and %s" % [l.get("a_name", ""), l.get("b_name", "")], UiTokens.SIZE_SMALL)
	_info.add_child(t)
	var kind := OptionButton.new()
	kind.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	for k: String in TrackModule.RELATION_KINDS:
		kind.add_item(k.capitalize())
	kind.selected = TrackModule.RELATION_KINDS.find(String(l.get("kind", "ally")))
	kind.item_selected.connect(func(i: int) -> void:
		request(TrackModule.RELATE, {"a": l["a"], "b": l["b"], "kind": TrackModule.RELATION_KINDS[i], "note": l.get("note", "")}))
	_info.add_child(kind)
	_info.add_child(DmUi.vis_chip(l.get("vis"), DmUi.names(s)))
	_info.add_child(DmUi.audience_menu("Reveal ▾", s, func(v: Dictionary) -> void: request(TrackModule.REVEAL_RELATION, {"id": _selected, "to": v})))
	if not Vis.is_hidden(l.get("vis")):
		_info.add_child(DmUi.flat("Hide", func() -> void: request(TrackModule.REVEAL_RELATION, {"id": _selected, "to": Vis.everyone(), "hide": true})))
