class_name ShopModule
extends RefCounted
## Shops and merchants: an inn's rooms and meals, a healer's remedies, a general store's supplies. The DM
## opens a shop (from a template with SRD prices, then sets stock and prices); players buy and sell from
## their own character, and the coins change by themselves. Buying and selling go through the character
## sheet's own commands (character.item.add with a price, character.item.remove, character.coins.change),
## so the sheet's rules, locks and audit trail stay the sheet's: one command, one undoable step.
##
## state["story"]["shops"][id] = {
##   "id", "name", "kind": inn | herbalist | general | smith | other, "keeper": "<npc id>", "location",
##   "about" (players see it), "notes" (DM), "buy_rate": 0.5 (share of the list price the shop pays),
##   "buys": [weapon | armor | gear | trophy] (what it buys; empty = it buys nothing),
##   "stock": [{"line", "item": "<compendium item id>" | "", "name", "price": {"gp", "sp", "cp"}, "qty": -1 (no
##             limit) | n, "service": bool (rooms, meals, treatment: paid for, no item), "note"}],
##   "vis": <Vis rule: who may shop here; dm_only = closed>, "order": int
## }

const CREATE := &"story.shop.create"
const EDIT := &"story.shop.edit"
const SET_LINE := &"story.shop.line"
const OPEN := &"story.shop.open"
const CLOSE := &"story.shop.close"
const DELETE := &"story.shop.delete"
const BUY := &"story.shop.buy"
const SELL := &"story.shop.sell"

const CREATED := &"story.shop.created"
const CHANGED := &"story.shop.changed"
const DELETED := &"story.shop.deleted"

const ROOT := "story/shops"
const KINDS: Array[String] = ["inn", "herbalist", "general", "smith", "other"]
const BUY_KINDS: Array[String] = ["weapon", "armor", "gear", "trophy"]
const TEMPLATES_FILE := "res://core/story/data/shop_templates.json"
const MAX_LINES := 120
const MAX_QTY := 99
const COINS: Array[String] = ["pp", "gp", "ep", "sp", "cp"]
## A custom item (no compendium id) goes on the sheet under this id, with its own name.
const CUSTOM_ITEM := "misc"

static var _templates: Dictionary = {}


static func register(reg: ActionRegistry) -> void:
	var w: WeakRef = weakref(reg)  # buying reaches the sheet's handlers through the registry, without a cycle
	reg.command(CREATE, _handle_create)
	reg.command(EDIT, _handle_edit)
	reg.command(SET_LINE, _handle_line)
	reg.command(OPEN, _handle_open)
	reg.command(CLOSE, _handle_close)
	reg.command(DELETE, _handle_delete)
	reg.command(BUY, _handle_buy.bind(w))
	reg.command(SELL, _handle_sell.bind(w))
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, ROOT, _describe)


static func initial(state: Dictionary) -> void:
	var story: Dictionary = state.get_or_add("story", {})
	story["shops"] = {}


static func all(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func shop(state: Dictionary, id: String) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/" + id)


static func line_of(s: Dictionary, line_id: String) -> Dictionary:
	for l: Variant in s.get("stock", []):
		if l is Dictionary and String((l as Dictionary).get("line", "")) == line_id:
			return l
	return {}


## The starting stocks (core/story/data/shop_templates.json): {id: {"name", "kind", "buy_rate", "buys", "stock"}}.
static func templates() -> Dictionary:
	if _templates.is_empty():
		var r := JsonUtil.read_file(TEMPLATES_FILE)
		if r.ok and r.value is Dictionary and (r.value as Dictionary).get("templates") is Dictionary:
			_templates = (r.value as Dictionary)["templates"]
	return _templates


# ------------------------------------------------------------------------------------------------ money

## A price from {"gp": 1, "sp": 5}, "1 gp 5 sp", "5sp" or a whole number of copper. Value: {coin: n} without zeros.
static func parse_price(raw: Variant) -> Result:
	var out := {}
	if raw is int or raw is float:
		return Result.success(from_cp(int(raw)))
	if raw is Dictionary:
		for k: Variant in raw:
			var coin := String(k).to_lower()
			if not COINS.has(coin):
				return Result.fail(&"bad_price", "'%s' isn't a coin. Use pp, gp, ep, sp or cp." % k)
			var n := int((raw as Dictionary)[k])
			if n < 0 or n > 1000000:
				return Result.fail(&"bad_price", "A price can't be negative.")
			if n > 0:
				out[coin] = n
		return Result.success(out)
	if raw is String:
		var re := RegEx.create_from_string("(\\d+)\\s*(pp|gp|ep|sp|cp)")
		var found := false
		for m in re.search_all(String(raw).to_lower()):
			found = true
			var coin := m.get_string(2)
			out[coin] = int(out.get(coin, 0)) + int(m.get_string(1))
		if not found and not String(raw).strip_edges().is_empty():
			return Result.fail(&"bad_price", "Write a price like \"5 sp\" or \"1 gp 5 sp\".")
		return Result.success(out)
	return Result.fail(&"bad_price", "Write a price like \"5 sp\" or \"1 gp 5 sp\".")


static func to_cp(price: Dictionary) -> int:
	var t := 0
	for k: Variant in price:
		t += int(price[k]) * CharacterData.coin_value(String(k))
	return t


## Copper as the fewest gp, sp and cp (shops don't hand out platinum or electrum).
static func from_cp(cp: int) -> Dictionary:
	var out := {}
	var left := maxi(cp, 0)
	for coin: String in ["gp", "sp", "cp"]:
		var v := CharacterData.coin_value(coin)
		if v <= 0:
			continue
		var n := left / v
		if n > 0:
			out[coin] = n
			left -= n * v
	return out


static func price_text(price: Dictionary) -> String:
	return "free" if to_cp(price) <= 0 else CharacterData.purse_text(price)


static func times(price: Dictionary, n: int) -> Dictionary:
	var out := {}
	for k: Variant in price:
		if int(price[k]) * n > 0:
			out[String(k)] = int(price[k]) * n
	return out


## An item's SRD list price ({} when it has none).
static func list_price(item_id: String) -> Dictionary:
	var e := RulesAdapter.entry("item", item_id)
	var cost: Variant = e.get("cost")
	if not (cost is Dictionary):
		return {}
	var unit := String((cost as Dictionary).get("unit", "gp"))
	var amount := int((cost as Dictionary).get("amount", 0))
	return {unit: amount} if amount > 0 and COINS.has(unit) else {}


## What a shop calls an item kind: weapon, armor, gear or trophy (anything not in the compendium).
static func buy_kind(item_id: String) -> String:
	match String(RulesAdapter.entry("item", item_id).get("kind", "")):
		"weapon", "ammunition":
			return "weapon"
		"armor":
			return "armor"
		"gear", "pack", "tool":
			return "gear"
	return "trophy"


# ------------------------------------------------------------------------------------------------ commands

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "open shops")
	if not allowed.ok:
		return allowed
	var id := StoryUtil.new_id("shop_", cmd, all(state))
	if not id.ok:
		return id
	var entity := {"id": id.value, "name": "", "kind": "other", "keeper": "", "location": "", "about": "", "notes": "", "buy_rate": 0.5,
		"buys": [], "stock": [], "vis": Vis.dm_only(), "order": all(state).size()}
	var template := String(cmd.payload.get("template", ""))
	if not template.is_empty():
		var t: Variant = templates().get(template)
		if not (t is Dictionary):
			return Result.fail(&"bad_template", "There's no \"%s\" shop template." % template)
		var td: Dictionary = t
		entity["name"] = String(td.get("name", "Shop"))
		entity["kind"] = String(td.get("kind", "other"))
		entity["buy_rate"] = float(td.get("buy_rate", 0.5))
		entity["buys"] = StoryUtil.strings(td.get("buys", []), 4, 12)
		var lines := _lines(td.get("stock", []))
		if not lines.ok:
			return lines
		entity["stock"] = lines.value
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	entity.merge(fields.value, true)
	if String(entity["name"]).is_empty():
		return Result.fail(&"missing", "Give the shop a name first.")
	return Result.success([StoryUtil.created_spec(CREATED, id.value, entity)])


static func _fields(payload: Dictionary) -> Result:
	var out := {}
	for pair: Array in [["name", 120], ["keeper", 48], ["location", 120], ["about", 2000], ["notes", 8000]]:
		var key: String = pair[0]
		if payload.has(key):
			var t := StoryUtil.text(payload[key], int(pair[1]), key, key == "name")
			if not t.ok:
				return t
			out[key] = t.value
	if payload.has("kind"):
		var k := StoryUtil.one_of(payload["kind"], KINDS, "kind")
		if not k.ok:
			return k
		out["kind"] = k.value
	if payload.has("buy_rate"):
		var rate: Variant = payload["buy_rate"]
		if not (rate is float or rate is int) or float(rate) < 0.0 or float(rate) > 2.0:
			return Result.fail(&"bad_rate", "The buying rate is a share of the list price, from 0 to 2 (0.5 is half).")
		out["buy_rate"] = snappedf(float(rate), 0.01)
	if payload.has("buys"):
		var buys: Array = []
		for b: Variant in StoryUtil.strings(payload["buys"], 4, 12):
			if not BUY_KINDS.has(b):
				return Result.fail(&"bad_buys", "A shop buys weapons, armor, gear or trophies.")
			buys.append(b)
		out["buys"] = buys
	if payload.has("stock"):
		var lines := _lines(payload["stock"])
		if not lines.ok:
			return lines
		out["stock"] = lines.value
	return Result.success(out)


## Clean stock lines from a list (new line ids l1, l2...).
static func _lines(raw: Variant) -> Result:
	var out: Array = []
	for l: Variant in (raw as Array if raw is Array else []):
		var c := _clean_line(l, {})
		if not c.ok:
			return c
		var line: Dictionary = c.value
		line["line"] = "l%d" % (out.size() + 1)
		out.append(line)
		if out.size() >= MAX_LINES:
			break
	return Result.success(out)


## A stock line from a payload, on top of `base` (an existing line, or {} for a new one).
static func _clean_line(raw: Variant, base: Dictionary) -> Result:
	if not (raw is Dictionary):
		return Result.fail(&"bad_line", "A stock line needs an item or a name.")
	var d: Dictionary = raw
	var line := {"line": base.get("line", ""), "item": base.get("item", ""), "name": base.get("name", ""), "price": base.get("price", {}),
		"qty": base.get("qty", -1), "service": base.get("service", false), "note": base.get("note", "")}
	if d.has("item"):
		var item := String(d["item"]).strip_edges().to_lower()
		if not item.is_empty() and not StoryUtil.is_id(item):
			return Result.fail(&"bad_item", "An item id uses lower-case letters, digits, - and _.")
		line["item"] = item
	for pair: Array in [["name", 80], ["note", 200]]:
		if d.has(pair[0]):
			var t := StoryUtil.text(d[pair[0]], int(pair[1]), String(pair[0]))
			if not t.ok:
				return t
			line[pair[0]] = t.value
	if d.has("service"):
		line["service"] = bool(d["service"])
	if d.has("qty"):
		var q := StoryUtil.whole(d["qty"], "quantity", -1, 9999)
		if not q.ok:
			return q
		line["qty"] = q.value
	if d.has("price") and not (d["price"] is String and String(d["price"]).strip_edges().is_empty()):
		var p := parse_price(d["price"])
		if not p.ok:
			return p
		line["price"] = p.value
	elif (line["price"] as Dictionary).is_empty() and not String(line["item"]).is_empty():
		line["price"] = list_price(String(line["item"]))
	if String(line["name"]).is_empty():
		if String(line["item"]).is_empty():
			return Result.fail(&"bad_line", "A stock line needs an item or a name.")
		line["name"] = RulesAdapter.name_of("item", String(line["item"]))
	if bool(line["service"]):
		line["item"] = ""
	return Result.success(line)


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change shops")
	if not allowed.ok:
		return allowed
	var s := shop(state, String(cmd.payload.get("id", "")))
	if s.is_empty():
		return Result.fail(&"not_found", "That shop doesn't exist any more.")
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	var specs := StoryUtil.changed_specs(CHANGED, s["id"], s, fields.value)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## {"id", "line"?: (absent: a new line), "item"?, "name"?, "price"?, "qty"?, "service"?, "note"?, "remove"?: true}
static func _handle_line(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change a shop's stock")
	if not allowed.ok:
		return allowed
	var s := shop(state, String(cmd.payload.get("id", "")))
	if s.is_empty():
		return Result.fail(&"not_found", "That shop doesn't exist any more.")
	var stock: Array = (s.get("stock", []) as Array).duplicate(true)
	var line_id := String(cmd.payload.get("line", ""))
	var at := -1
	for i in range(stock.size()):
		if String((stock[i] as Dictionary).get("line", "")) == line_id:
			at = i
	if not line_id.is_empty() and at < 0:
		return Result.fail(&"not_found", "That line isn't in the shop any more.")
	if bool(cmd.payload.get("remove", false)):
		if at < 0:
			return Result.fail(&"not_found", "Choose a line to remove.")
		stock.remove_at(at)
	else:
		var c := _clean_line(cmd.payload, stock[at] if at >= 0 else {})
		if not c.ok:
			return c
		var line: Dictionary = c.value
		if at >= 0:
			stock[at] = line
		else:
			if stock.size() >= MAX_LINES:
				return Result.fail(&"too_many", "A shop can list at most %d things." % MAX_LINES)
			var n := stock.size() + 1
			var taken := stock.map(func(x: Dictionary) -> String: return String(x.get("line", "")))
			while taken.has("l%d" % n):
				n += 1
			line["line"] = "l%d" % n
			stock.append(line)
	var specs := StoryUtil.changed_specs(CHANGED, s["id"], s, {"stock": stock})
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## {"id", "to": <Vis rule>} (default everyone): the shop opens to them.
static func _handle_open(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, true)


static func _handle_close(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, false)


static func _change_vis(state: Dictionary, cmd: Command, ctx: CommandContext, open: bool) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "open or close shops")
	if not allowed.ok:
		return allowed
	var s := shop(state, String(cmd.payload.get("id", "")))
	if s.is_empty():
		return Result.fail(&"not_found", "That shop doesn't exist any more.")
	var who: Variant = cmd.payload.get("to", cmd.payload.get("from", Vis.everyone()))
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who may shop here: everyone, a party, or chosen players.")
	var after := Vis.widen(s.get("vis"), who) if open else Vis.narrow(s.get("vis"), who)
	var specs := StoryUtil.changed_specs(CHANGED, s["id"], s, {"vis": after})
	if specs.is_empty():
		return Result.fail(&"no_change", "It's already open to them." if open else "It's already closed.")
	(specs[0]["payload"] as Dictionary)["open"] = open
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete shops")
	if not allowed.ok:
		return allowed
	var s := shop(state, String(cmd.payload.get("id", "")))
	if s.is_empty():
		return Result.fail(&"not_found", "That shop doesn't exist any more.")
	return Result.success([StoryUtil.deleted_spec(DELETED, s["id"], s.duplicate(true))])


## May `ctx` trade at `s`? The DM always; a player once the shop is open to them.
static func _may_trade(state: Dictionary, s: Dictionary, ctx: CommandContext) -> Result:
	if ctx.is_dm():
		return Result.success()
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can look but can't trade.")
	if not Vis.can_see(s.get("vis"), Vis.viewer_for(state, ctx.actor), state):
		return Result.fail(&"closed", "That shop isn't open to you.")
	return Result.success()


## {"shop", "line", "character", "qty"?: 1}: the character pays and (unless it's a service) gets the item.
static func _handle_buy(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var s := shop(state, String(cmd.payload.get("shop", "")))
	if s.is_empty():
		return Result.fail(&"not_found", "That shop doesn't exist any more.")
	var may := _may_trade(state, s, ctx)
	if not may.ok:
		return may
	var line := line_of(s, String(cmd.payload.get("line", "")))
	if line.is_empty():
		return Result.fail(&"not_found", "That isn't for sale here any more.")
	var q := StoryUtil.whole(cmd.payload.get("qty", 1), "quantity", 1, MAX_QTY)
	if not q.ok:
		return q
	var qty: int = q.value
	var have := int(line.get("qty", -1))
	if have >= 0 and have < qty:
		return Result.fail(&"sold_out", "%s: only %d left." % [line.get("name", "That"), have] if have > 0 else "%s is sold out." % line.get("name", "That"))
	var chr := String(cmd.payload.get("character", ""))
	var total := times(line.get("price", {}), qty)
	var tx := _Tx.new(w, state, cmd, ctx)
	var r: Result
	if bool(line.get("service", false)):
		if to_cp(total) <= 0:
			return Result.fail(&"free", "That's free: nothing to pay.")
		var neg := {}
		for k: Variant in total:
			neg[k] = -int(total[k])
		r = tx.sub(CharacterModule.COINS, {"id": chr, "delta": neg})
	else:
		var item := String(line.get("item", ""))
		var payload := {"id": chr, "item": item if not item.is_empty() else CUSTOM_ITEM, "qty": qty}
		if item.is_empty():
			payload["name"] = String(line.get("name", "Item"))
		if to_cp(total) > 0:
			payload["price"] = total
		r = tx.sub(CharacterModule.ITEM_ADD, payload)
	if not r.ok:
		return r
	if tx.asked_dm():
		return Result.fail(&"needs_approval", "At this table the DM approves inventory changes: ask the DM to sell it to you.")
	if have >= 0:
		var stock: Array = (s.get("stock", []) as Array).duplicate(true)
		for l: Variant in stock:
			if String((l as Dictionary).get("line", "")) == String(line["line"]):
				(l as Dictionary)["qty"] = have - qty
		var specs := StoryUtil.changed_specs(CHANGED, s["id"], s, {"stock": stock})
		if not specs.is_empty():
			(specs[0]["payload"] as Dictionary)["sale"] = {"line": line["line"], "name": line.get("name", ""), "qty": qty, "sold": true}
			tx.specs.append(specs[0])
	return Result.success(tx.specs)


## What `s` would pay for `qty` of the sheet's item `inst` ({} with a refusal when it doesn't buy it).
static func sell_quote(s: Dictionary, inst: Dictionary, qty: int) -> Result:
	var item := String(inst.get("item", ""))
	var buys: Array = s.get("buys", [])
	var kind := buy_kind(item) if not inst.has("name") or not RulesAdapter.entry("item", item).is_empty() else "trophy"
	if not buys.has(kind):
		return Result.fail(&"not_buying", "%s doesn't buy %s." % [s.get("name", "This shop"), {"weapon": "weapons", "armor": "armor", "gear": "gear", "trophy": "that"}.get(kind, "that")])
	var each := to_cp(list_price(item)) if kind != "trophy" else 0
	if each <= 0:
		return Result.fail(&"no_price", "%s has no list price: the DM names one (Shops panel, Buy from a player)." % CharacterOps.item_label(inst))
	var pay := int(floor(float(each * qty) * float(s.get("buy_rate", 0.5))))
	if pay <= 0:
		return Result.fail(&"worthless", "%s isn't worth anything to them." % CharacterOps.item_label(inst))
	return Result.success(from_cp(pay))


## {"shop", "character", "uid", "qty"?: 1, "price"?: (the DM names the price for the lot)}: the item leaves
## the sheet and the shop pays its buying rate of the list price (or the DM's price).
static func _handle_sell(state: Dictionary, cmd: Command, ctx: CommandContext, w: WeakRef) -> Result:
	var s := shop(state, String(cmd.payload.get("shop", "")))
	if s.is_empty():
		return Result.fail(&"not_found", "That shop doesn't exist any more.")
	var may := _may_trade(state, s, ctx)
	if not may.ok:
		return may
	var chr := String(cmd.payload.get("character", ""))
	var rec := CharacterModule.record(state, chr)
	if rec.is_empty():
		return Result.fail(&"no_character", "That character isn't at this table any more.")
	var uid := String(cmd.payload.get("uid", ""))
	var at := CharacterOps.find_item(rec, uid)
	if at < 0:
		return Result.fail(&"no_item", "That item isn't in the inventory any more.")
	var inst: Dictionary = ((rec.get("sheet", {}) as Dictionary).get("inventory", []) as Array)[at]
	var q := StoryUtil.whole(cmd.payload.get("qty", 1), "quantity", 1, 9999)
	if not q.ok:
		return q
	var qty := mini(int(q.value), int(inst.get("qty", 1)))
	var pay: Dictionary
	var named: Dictionary = {}
	if cmd.payload.has("price"):
		if not ctx.is_dm():
			return Result.fail(&"dm_only", "Only the DM names a price.")
		var p := parse_price(cmd.payload["price"])
		if not p.ok:
			return p
		named = p.value
	if not named.is_empty():
		pay = named
	else:
		var quote := sell_quote(s, inst, qty)
		if not quote.ok:
			return quote
		pay = quote.value
	var tx := _Tx.new(w, state, cmd, ctx)
	var removed := tx.sub(CharacterModule.ITEM_REMOVE, {"id": chr, "uid": uid, "qty": qty})
	if not removed.ok:
		return removed
	if to_cp(pay) > 0:
		var paid := tx.sub(CharacterModule.COINS, {"id": chr, "delta": pay})
		if not paid.ok:
			return paid
	if tx.asked_dm():
		return Result.fail(&"needs_approval", "At this table the DM approves inventory changes: ask the DM to buy it from you.")
	return Result.success(tx.specs)


# ------------------------------------------------------------------------------------------------ reading

static func _describe(e: GameEvent) -> String:
	var name := StoryUtil.name_in(e, "name")
	match e.type:
		CREATED:
			return "Opened the shop \"%s\" for business (DM only until shown)" % name
		DELETED:
			return "Deleted the shop \"%s\"" % name
	if e.payload.has("open"):
		return ("Opened \"%s\" to the players" if bool(e.payload["open"]) else "Closed \"%s\"") % name
	if e.payload.has("sale"):
		var sale: Dictionary = e.payload["sale"]
		return "%s sold %d × %s" % [name, int(sale.get("qty", 1)), sale.get("name", "")]
	return "Changed the shop \"%s\"" % name


## Shops as `viewer` may see them: only open ones, without the DM's notes.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var everything := all(state)
	if Vis.is_dm(viewer):
		return everything.duplicate(true)
	var out := {}
	for id: String in everything:
		var s: Dictionary = everything[id]
		if not Vis.can_see(s.get("vis"), viewer, state):
			continue
		var copy := s.duplicate(true)
		copy.erase("notes")
		copy.erase("vis")
		var keeper := NpcModule.project(state, viewer).get(String(s.get("keeper", "")), {}) as Dictionary
		copy["keeper"] = String(s.get("keeper", "")) if not keeper.is_empty() else ""
		copy["keeper_name"] = String(keeper.get("name", ""))
		out[id] = copy
	return out


## One command's sub-steps on the sheet (the sheet's own handlers), planned on a scratch copy of the heroes
## so the second step sees the first (sell: the item goes, then the coins come).
class _Tx:
	extends RefCounted
	var reg: ActionRegistry
	var cmd: Command
	var ctx: CommandContext
	var sim: Dictionary
	var specs: Array = []
	var _n := 0

	func _init(w: WeakRef, state: Dictionary, command: Command, context: CommandContext) -> void:
		var r: Variant = w.get_ref()
		reg = r as ActionRegistry
		cmd = command
		ctx = context
		sim = state.duplicate(false)
		if state.get("heroes") is Dictionary:
			sim["heroes"] = (state["heroes"] as Dictionary).duplicate(true)

	func sub(type: StringName, payload: Dictionary) -> Result:
		if reg == null or not reg.handler_for(type).is_valid():
			return Result.fail(&"not_available", "This table has no character sheets switched on.")
		_n += 1
		var c := Command.new()
		c.id = "%s_s%d" % [cmd.id, _n]
		c.type = type
		c.actor = ctx.actor
		c.at_ms = cmd.at_ms
		c.payload = payload
		var r: Variant = reg.handler_for(type).call(sim, c, ctx)
		if not (r is Result):
			return Result.fail(&"bad_handler", "Lantern got confused handling that.")
		var res: Result = r
		if res.ok and res.value is Array:
			for spec: Variant in res.value:
				if not (spec is Dictionary):
					continue
				specs.append(spec)
				var reducer := reg.reducer_for(StringName(String((spec as Dictionary).get("type", ""))))
				if reducer.is_valid():
					var e := GameEvent.new()
					e.type = StringName(String((spec as Dictionary)["type"]))
					e.actor = ctx.actor
					e.role = ctx.role
					e.at_ms = ctx.now_ms
					e.tx = cmd.id
					e.payload = JsonUtil.round_trip((spec as Dictionary).get("payload", {}))
					reducer.call(sim, e)
		return res

	## True when the sheet only asked the DM (the table approves inventory changes) instead of changing.
	func asked_dm() -> bool:
		for spec: Variant in specs:
			if String((spec as Dictionary).get("type", "")) == String(CharacterModule.CHANGED):
				if String(((spec as Dictionary).get("payload", {}) as Dictionary).get("what", "")).begins_with("Asked the DM"):
					return true
		return false
