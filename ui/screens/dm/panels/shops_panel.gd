class_name ShopsPanel
extends DmPanel
## Shops for the DM (D2-SYS-47): open an inn, a healer's or a store from a template (SRD prices), set what is
## in stock and at what price, open it to the players (they buy and sell from their journal), sell to a
## character yourself, or buy loot from one at the price you name. Coins change on the sheets by themselves.

var _list: VBoxContainer
var _detail: VBoxContainer
var _selected := ""
var _new_menu: MenuButton
var _templates: Array[String] = []


func watches() -> PackedStringArray:
	return PackedStringArray([ShopModule.ROOT, "heroes", "session/roster"])


func build() -> void:
	var top := DmUi.row(6)
	add_child(top)
	_new_menu = MenuButton.new()
	_new_menu.text = "New shop ▾"
	_new_menu.flat = false
	_new_menu.theme_type_variation = &"OptionButton"
	_new_menu.tooltip_text = "Start from a template with SRD prices, then change anything"
	_new_menu.custom_minimum_size.y = DmUi.COMPACT
	var pop := _new_menu.get_popup()
	for id: String in ShopModule.templates():
		pop.add_item(String((ShopModule.templates()[id] as Dictionary).get("name", id)))
		_templates.append(id)
	pop.add_item("Empty shop")
	_templates.append("")
	pop.index_pressed.connect(func(i: int) -> void: new_shop(_templates[i] if i < _templates.size() else ""))
	top.add_child(_new_menu)
	top.add_child(DmUi.spacer())
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 160
	add_child(split)
	_list = DmUi.column(2)
	var sc := DmUi.scroll(_list)
	sc.custom_minimum_size.x = 120
	split.add_child(sc)
	_detail = DmUi.column(UiTokens.SPACE_2)
	split.add_child(DmUi.scroll(_detail))


func new_shop(template: String) -> Result:
	var payload := {"template": template} if not template.is_empty() else {"name": "New shop"}
	var r := request(ShopModule.CREATE, payload)
	if r.ok and r.value is Array and not (r.value as Array).is_empty() and (r.value as Array)[0] is GameEvent:
		_selected = String(((r.value as Array)[0] as GameEvent).payload.get("id", ""))
	return r


func refresh() -> void:
	var s := state()
	var shops := ShopModule.all(s)
	if not shops.has(_selected):
		var ids := shops.keys()
		ids.sort()
		_selected = String(ids[0]) if not ids.is_empty() else ""
	DmUi.clear(_list)
	var ordered: Array = shops.values()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) < int(b.get("order", 0)))
	for sh: Variant in ordered:
		var sd: Dictionary = sh
		var b := DmUi.flat(("◉ " if not Vis.is_hidden(sd.get("vis")) else "") + String(sd.get("name", "")), func() -> void:
			_selected = String(sd["id"])
			refresh())
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.tooltip_text = "Open to: %s" % Vis.describe(sd.get("vis"), DmUi.names(s))
		if String(sd["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		_list.add_child(b)
	if ordered.is_empty():
		_list.add_child(DmUi.empty("No shops yet. New shop starts one from a template."))
	_fill_detail(s, shops.get(_selected, {}))


func _fill_detail(s: Dictionary, shop: Dictionary) -> void:
	DmUi.clear(_detail)
	if shop.is_empty():
		return
	var id := String(shop["id"])
	var head := HFlowContainer.new()
	head.add_theme_constant_override("h_separation", 6)
	head.add_theme_constant_override("v_separation", 6)
	_detail.add_child(head)
	var title := DmUi.label(String(shop.get("name", "")), &"H3")
	head.add_child(title)
	head.add_child(DmUi.vis_chip(shop.get("vis"), DmUi.names(s)))
	head.add_child(DmUi.audience_menu("Open to ▾", s, func(v: Dictionary) -> void: request(ShopModule.OPEN, {"id": id, "to": v}), "Who may shop here (their journal shows it)"))
	if not Vis.is_hidden(shop.get("vis")):
		head.add_child(DmUi.flat("Close", func() -> void: request(ShopModule.CLOSE, {"id": id, "from": Vis.everyone()})))
	head.add_child(DmUi.flat("Edit", func() -> void: _edit(shop), "Name, keeper, where, what it buys and at what rate"))
	var facts := PackedStringArray()
	var keeper := NpcModule.npc(s, String(shop.get("keeper", "")))
	if not keeper.is_empty():
		facts.append(NpcModule.display_name(keeper))
	if not String(shop.get("location", "")).is_empty():
		facts.append(String(shop["location"]))
	facts.append("buys %s at %d%%" % [", ".join(PackedStringArray(shop.get("buys", []))) if not (shop.get("buys", []) as Array).is_empty() else "nothing",
		roundi(float(shop.get("buy_rate", 0.5)) * 100.0)])
	_detail.add_child(DmUi.small(" · ".join(facts), UiTokens.SIZE_SMALL, &"Muted"))
	if not String(shop.get("notes", "")).is_empty():
		var notes := DmUi.label(String(shop["notes"]), &"Muted", true)
		notes.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		_detail.add_child(notes)
	_detail.add_child(DmUi.header("Stock (price · how many; -1 means plenty)"))
	for l: Variant in shop.get("stock", []):
		_detail.add_child(_stock_row(s, id, l))
	var add := DmUi.row(4)
	_detail.add_child(add)
	var item := LineEdit.new()
	item.placeholder_text = "Add: an item (e.g. torch) or anything (\"Hot bath\")"
	item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.add_child(item)
	var price := LineEdit.new()
	price.placeholder_text = "price (5 sp)"
	price.custom_minimum_size.x = 90
	add.add_child(price)
	var go := func() -> void:
		var text := item.text.strip_edges()
		if text.is_empty():
			return
		var srd := _find_item(text)
		var payload := {"id": id, "price": price.text}
		if srd.is_empty():
			payload["name"] = text
			payload["service"] = true
		else:
			payload["item"] = srd
		if request(ShopModule.SET_LINE, payload).ok:
			item.text = ""
			price.text = ""
	item.text_submitted.connect(func(_t: String) -> void: go.call())
	add.add_child(DmUi.button("+", go, &"", "Add to the stock (an item from the compendium is given to the buyer; anything else is a service)"))
	_detail.add_child(DmUi.header("Buy from a player"))
	_detail.add_child(_buy_from_player(s, shop))


func _stock_row(s: Dictionary, shop_id: String, l: Dictionary) -> Control:
	var row := DmUi.row(4)
	var line := String(l.get("line", ""))
	var label := DmUi.small(("✦ " if bool(l.get("service", false)) else "") + String(l.get("name", "")), UiTokens.SIZE_SMALL)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.custom_minimum_size.x = 80
	label.tooltip_text = ("A service: paid for, nothing given. " if bool(l.get("service", false)) else "") + String(l.get("note", ""))
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(label)
	var price := LineEdit.new()
	price.text = ShopModule.price_text(l.get("price", {}))
	price.custom_minimum_size.x = 80
	price.tooltip_text = "Price: e.g. 5 sp, 1 gp 5 sp (Enter to save)"
	price.text_submitted.connect(func(t: String) -> void:
		var p: Variant = t
		if t.strip_edges().to_lower() == "free":
			p = {}
		request(ShopModule.SET_LINE, {"id": shop_id, "line": line, "price": p}))
	row.add_child(price)
	var qty := SpinBox.new()
	qty.min_value = -1
	qty.max_value = 9999
	qty.value = int(l.get("qty", -1))
	qty.custom_minimum_size.x = 70
	qty.tooltip_text = "How many are left (-1: plenty)"
	qty.value_changed.connect(func(v: float) -> void: request(ShopModule.SET_LINE, {"id": shop_id, "line": line, "qty": int(v)}))
	row.add_child(qty)
	var sell := MenuButton.new()
	sell.text = "Sell to ▾"
	sell.flat = true
	sell.tooltip_text = "Sell one to a character (their coins pay)"
	var chars := CharacterModule.characters(s)
	for rec: Dictionary in chars:
		sell.get_popup().add_item(CharacterOps.name_of(rec))
	sell.get_popup().index_pressed.connect(func(i: int) -> void:
		if i < chars.size():
			request(ShopModule.BUY, {"shop": shop_id, "line": line, "character": String(chars[i]["id"]), "qty": 1}))
	row.add_child(sell)
	row.add_child(DmUi.flat("×", func() -> void: request(ShopModule.SET_LINE, {"id": shop_id, "line": line, "remove": true}), "Take it off the list"))
	return row


## The DM buys loot from a character: choose who and what, the price is the shop's offer (change it freely).
func _buy_from_player(s: Dictionary, shop: Dictionary) -> Control:
	var box := DmUi.column(4)
	var row := DmUi.row(4)
	box.add_child(row)
	var who := OptionButton.new()
	var what := OptionButton.new()
	var price := LineEdit.new()
	price.placeholder_text = "price for the lot"
	price.custom_minimum_size.x = 110
	var qty := SpinBox.new()
	qty.min_value = 1
	qty.max_value = 9999
	qty.custom_minimum_size.x = 64
	var chars := CharacterModule.characters(s)
	for rec: Dictionary in chars:
		who.add_item(CharacterOps.name_of(rec))
	row.add_child(who)
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	what.clip_text = true
	row.add_child(what)
	row.add_child(qty)
	row.add_child(price)
	var items: Array = []
	var fill_items := func() -> void:
		what.clear()
		items.clear()
		if who.selected < 0 or who.selected >= chars.size():
			return
		for inst: Variant in ((chars[who.selected] as Dictionary).get("sheet", {}) as Dictionary).get("inventory", []):
			what.add_item("%s ×%d" % [CharacterOps.item_label(inst), int((inst as Dictionary).get("qty", 1))])
			items.append(inst)
	var quote := func() -> void:
		if what.selected < 0 or what.selected >= items.size():
			price.text = ""
			return
		var q := ShopModule.sell_quote(shop, items[what.selected], int(qty.value))
		price.text = ShopModule.price_text(q.value) if q.ok else ""
		price.tooltip_text = "The shop's offer at its rate." if q.ok else q.message
	who.item_selected.connect(func(_i: int) -> void:
		fill_items.call()
		quote.call())
	what.item_selected.connect(func(_i: int) -> void: quote.call())
	qty.value_changed.connect(func(_v: float) -> void: quote.call())
	fill_items.call()
	quote.call()
	box.add_child(DmUi.button("Buy it", func() -> void:
		if who.selected < 0 or what.selected < 0 or what.selected >= items.size():
			return
		var payload := {"shop": shop["id"], "character": String(chars[who.selected]["id"]), "uid": String((items[what.selected] as Dictionary).get("uid", "")),
			"qty": int(qty.value)}
		if not price.text.strip_edges().is_empty():
			payload["price"] = price.text
		request(ShopModule.SELL, payload), &"", "The item leaves their pack and the coins go into their purse"))
	if chars.is_empty():
		box.add_child(DmUi.small("No characters at this table yet.", UiTokens.SIZE_CAPTION, &"Caption"))
	return box


## A compendium item id for what the DM typed ("torch", "Potion of healing"), or "".
static func _find_item(text: String) -> String:
	var want := text.strip_edges().to_lower()
	if not RulesAdapter.entry("item", want.replace(" ", "_")).is_empty():
		return want.replace(" ", "_")
	for e: Dictionary in RulesAdapter.entries("item"):
		if String(e.get("name", "")).to_lower() == want:
			return String(e["id"])
	return ""


func _edit(shop: Dictionary) -> void:
	var d := ConfirmationDialog.new()
	d.title = "Edit %s" % String(shop.get("name", "shop"))
	d.ok_button_text = "Save"
	var box := DmUi.column(UiTokens.SPACE_2)
	box.custom_minimum_size = Vector2(520, 420)
	d.add_child(box)
	var fields := {}
	for pair: Array in [["name", "Name"], ["keeper", "Keeper (NPC id)"], ["location", "Where"]]:
		box.add_child(DmUi.small(String(pair[1]), UiTokens.SIZE_CAPTION, &"Caption"))
		var e := LineEdit.new()
		e.text = String(shop.get(pair[0], ""))
		box.add_child(e)
		fields[pair[0]] = e
	for pair: Array in [["about", "What the players read"], ["notes", "DM notes"]]:
		box.add_child(DmUi.small(String(pair[1]), UiTokens.SIZE_CAPTION, &"Caption"))
		var t := TextEdit.new()
		t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		t.custom_minimum_size.y = 64
		t.text = String(shop.get(pair[0], ""))
		box.add_child(t)
		fields[pair[0]] = t
	var buys_row := DmUi.row(6)
	box.add_child(buys_row)
	buys_row.add_child(DmUi.small("Buys:", UiTokens.SIZE_SMALL))
	var checks := {}
	for k: String in ShopModule.BUY_KINDS:
		var cb := CheckBox.new()
		cb.text = k.capitalize()
		cb.button_pressed = (shop.get("buys", []) as Array).has(k)
		buys_row.add_child(cb)
		checks[k] = cb
	var rate := SpinBox.new()
	rate.min_value = 0
	rate.max_value = 200
	rate.suffix = "%"
	rate.value = roundi(float(shop.get("buy_rate", 0.5)) * 100.0)
	rate.tooltip_text = "What they pay, as a share of the list price"
	buys_row.add_child(rate)
	d.confirmed.connect(func() -> void:
		var buys: Array = []
		for k: String in checks:
			if (checks[k] as CheckBox).button_pressed:
				buys.append(k)
		request(ShopModule.EDIT, {"id": shop["id"], "name": (fields["name"] as LineEdit).text, "keeper": (fields["keeper"] as LineEdit).text,
			"location": (fields["location"] as LineEdit).text, "about": (fields["about"] as TextEdit).text, "notes": (fields["notes"] as TextEdit).text,
			"buys": buys, "buy_rate": rate.value / 100.0})
		d.queue_free())
	d.canceled.connect(d.queue_free)
	add_child(d)
	d.popup_centered()
