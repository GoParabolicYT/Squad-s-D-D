class_name ShopView
extends VBoxContainer
## A shop as a player uses it (D2-SYS-47), in their journal: the shops the DM has opened to them, each with
## its wares and prices, "Buy" for their own character, and "Sell" for what is in that character's pack at
## the shop's rate. Coins change on the sheet by themselves (the sheet's own commands do the paying).
## Fed with the player's projected state, so a closed shop isn't here at all.

var link: StoryLink
var _pick: OptionButton
var _who: OptionButton
var _body: VBoxContainer
var _shop_ids: Array[String] = []
var _chr_ids: Array[String] = []
var _selected := ""
var _character := ""


func _init(l: StoryLink = null) -> void:
	link = l
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := DmUi.row(6)
	add_child(top)
	_pick = OptionButton.new()
	_pick.tooltip_text = "Which shop"
	_pick.item_selected.connect(func(i: int) -> void:
		_selected = _shop_ids[i] if i < _shop_ids.size() else ""
		refresh())
	top.add_child(_pick)
	top.add_child(DmUi.spacer())
	top.add_child(DmUi.small("Buying for", UiTokens.SIZE_SMALL, &"Muted"))
	_who = OptionButton.new()
	_who.tooltip_text = "Whose purse and pack"
	_who.item_selected.connect(func(i: int) -> void:
		_character = _chr_ids[i] if i < _chr_ids.size() else ""
		refresh())
	top.add_child(_who)
	_body = DmUi.column(UiTokens.SPACE_2)
	add_child(DmUi.scroll(_body))


## How many shops are open to this viewer.
static func open_count(state: Dictionary) -> int:
	return ShopModule.all(state).size()


func refresh() -> void:
	if link == null:
		return
	var s := link.state()
	var shops := ShopModule.all(s)
	_pick.clear()
	_shop_ids.clear()
	var ordered: Array = shops.values()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) < int(b.get("order", 0)))
	for sh: Variant in ordered:
		_pick.add_item(String((sh as Dictionary).get("name", "Shop")))
		_shop_ids.append(String((sh as Dictionary)["id"]))
	if not _shop_ids.has(_selected):
		_selected = _shop_ids[0] if not _shop_ids.is_empty() else ""
	_pick.selected = _shop_ids.find(_selected)
	_who.clear()
	_chr_ids.clear()
	var mine := CharacterModule.owned_by(s, String(link.viewer.get("id", ""))) if not link.is_dm() else CharacterModule.characters(s)
	for rec: Dictionary in mine:
		_who.add_item(CharacterOps.name_of(rec))
		_chr_ids.append(String(rec["id"]))
	if not _chr_ids.has(_character):
		_character = _chr_ids[0] if not _chr_ids.is_empty() else ""
	_who.selected = _chr_ids.find(_character)
	DmUi.clear(_body)
	if _selected.is_empty():
		_body.add_child(DmUi.empty("No shop is open to you right now. When the DM opens an inn, a healer's or a store, its wares appear here."))
		return
	var shop: Dictionary = shops[_selected]
	var rec := CharacterModule.record(s, _character)
	var head := DmUi.column(2)
	_body.add_child(head)
	var title := DmUi.label(String(shop.get("name", "")), &"H3", true)
	head.add_child(title)
	var facts := PackedStringArray()
	if not String(shop.get("keeper_name", "")).is_empty():
		facts.append(String(shop["keeper_name"]))
	if not String(shop.get("location", "")).is_empty():
		facts.append(String(shop["location"]))
	if not facts.is_empty():
		head.add_child(DmUi.small(" · ".join(facts), UiTokens.SIZE_SMALL, &"Muted"))
	if not String(shop.get("about", "")).is_empty():
		head.add_child(DmUi.label(String(shop["about"]), &"", true))
	if not rec.is_empty():
		var purse: Dictionary = (rec.get("sheet", {}) as Dictionary).get("currency", {})
		head.add_child(DmUi.chip("%s has %s" % [CharacterOps.name_of(rec), CharacterData.purse_text(purse)], UiTokens.ACCENT))
	_body.add_child(DmUi.header("For sale"))
	for l: Variant in shop.get("stock", []):
		_body.add_child(_line_row(shop, l))
	if (shop.get("stock", []) as Array).is_empty():
		_body.add_child(DmUi.empty("Nothing for sale today."))
	var buys: Array = shop.get("buys", [])
	if buys.is_empty() or rec.is_empty():
		return
	_body.add_child(DmUi.header("Sell (they pay %d%% of the list price)" % roundi(float(shop.get("buy_rate", 0.5)) * 100.0)))
	var listed := 0
	for inst: Variant in (rec.get("sheet", {}) as Dictionary).get("inventory", []):
		var row := _sell_row(shop, inst)
		if row != null:
			_body.add_child(row)
			listed += 1
	if listed == 0:
		_body.add_child(DmUi.small("Nothing in the pack they'd buy.", UiTokens.SIZE_SMALL, &"Caption"))


func _line_row(shop: Dictionary, l: Dictionary) -> Control:
	var box := DmUi.item_box()
	var row := DmUi.row(6)
	box.add_child(row)
	var label := DmUi.label(String(l.get("name", "")), &"", true)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.tooltip_text = String(l.get("note", ""))
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(label)
	var qty := int(l.get("qty", -1))
	if qty >= 0:
		row.add_child(DmUi.small("%d left" % qty if qty > 0 else "Sold out", UiTokens.SIZE_CAPTION, &"Caption"))
	row.add_child(DmUi.chip(ShopModule.price_text(l.get("price", {})), UiTokens.WARNING))
	var n := SpinBox.new()
	n.min_value = 1
	n.max_value = ShopModule.MAX_QTY if qty < 0 else maxi(qty, 1)
	n.value = 1
	n.custom_minimum_size.x = 64
	n.tooltip_text = "How many"
	row.add_child(n)
	var b := DmUi.button("Pay" if bool(l.get("service", false)) else "Buy", func() -> void: buy(String(shop["id"]), String(l.get("line", "")), int(n.value)),
		&"PrimaryButton", "The coins come out of the purse (with change)")
	b.disabled = qty == 0 or _character.is_empty()
	row.add_child(b)
	return box


func _sell_row(shop: Dictionary, inst: Variant) -> Control:
	if not (inst is Dictionary) or bool((inst as Dictionary).get("equipped", false)):
		return null
	var it: Dictionary = inst
	var quote := ShopModule.sell_quote(shop, it, 1)
	if not quote.ok and quote.code == &"not_buying":
		return null
	var row := DmUi.row(6)
	var label := DmUi.label("%s%s" % [CharacterOps.item_label(it), (" ×%d" % int(it.get("qty", 1))) if int(it.get("qty", 1)) > 1 else ""], &"", true)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	if quote.ok:
		row.add_child(DmUi.chip("%s each" % ShopModule.price_text(quote.value), UiTokens.SUCCESS))
		row.add_child(DmUi.flat("Sell one", func() -> void: sell(String(shop["id"]), String(it.get("uid", "")), 1)))
	else:
		row.add_child(DmUi.small("Ask the DM for a price", UiTokens.SIZE_CAPTION, &"Caption"))
	return row


func buy(shop_id: String, line: String, qty: int = 1) -> Result:
	if link == null:
		return Result.fail(&"no_table", "Join a table first.")
	var r := link.request(ShopModule.BUY, {"shop": shop_id, "line": line, "character": _character, "qty": qty})
	if r.ok and is_inside_tree():
		Bus.toast("Bought. Check your pack and purse on your sheet.", Bus.SUCCESS)
	return r


func sell(shop_id: String, uid: String, qty: int = 1) -> Result:
	if link == null:
		return Result.fail(&"no_table", "Join a table first.")
	return link.request(ShopModule.SELL, {"shop": shop_id, "character": _character, "uid": uid, "qty": qty})
