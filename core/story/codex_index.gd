class_name CodexIndex
extends RefCounted
## Instant codex search (Phase 9.3; the campaign needs 1,000+ entries to stay instant). An inverted index of
## word -> pages, with prefix matching ("gob" finds "goblin"), every query word required, and title matches
## ranked above aliases, tags, fields and body text. Build it from the pages the reader may see (the DM's
## whole codex, or a player's projection), then keep it current with update() and remove().

const W_TITLE := 10
const W_AKA := 8
const W_TAG := 6
const W_FIELD := 3
const W_BODY := 1
const EXACT_TITLE_BONUS := 50

var _docs: Dictionary = {}       # id -> {"title", "template", "words": PackedStringArray}
var _postings: Dictionary = {}   # word -> {id: weight}
var _sorted := PackedStringArray()
var _dirty := true
var _word_re := RegEx.create_from_string("[\\p{L}\\p{N}]+")


func build(pages: Dictionary) -> void:
	_docs.clear()
	_postings.clear()
	for id: Variant in pages:
		var p: Variant = pages[id]
		if p is Dictionary:
			_add(String(id), p)
	_dirty = true


func update(page: Dictionary) -> void:
	var id := String(page.get("id", ""))
	if id.is_empty():
		return
	remove(id)
	_add(id, page)
	_dirty = true


func remove(id: String) -> void:
	var doc: Dictionary = _docs.get(id, {})
	if doc.is_empty():
		return
	for w: String in doc["words"]:
		var post: Dictionary = _postings.get(w, {})
		post.erase(id)
		if post.is_empty():
			_postings.erase(w)
	_docs.erase(id)
	_dirty = true


func size() -> int:
	return _docs.size()


## Pages matching every word of `query`, best first: [{"id", "title", "template", "score"}]. An empty query
## lists everything by title. `template` limits it to one kind of page ("npc", "faction"...).
func search(query: String, limit: int = 50, template: String = "") -> Array[Dictionary]:
	var words := tokens(query)
	var scores := {}
	if words.is_empty():
		for id: String in _docs:
			scores[id] = 0
	else:
		if _dirty:
			_sorted = PackedStringArray(_postings.keys())
			_sorted.sort()
			_dirty = false
		var first := true
		for w in words:
			var hits := {}  # id -> best weight for this word
			var i := _sorted.bsearch(w, true)
			while i < _sorted.size() and _sorted[i].begins_with(w):
				var post: Dictionary = _postings[_sorted[i]]
				var exact := _sorted[i] == w
				for id: String in post:
					var weight: int = int(post[id]) * (2 if exact else 1)
					if weight > int(hits.get(id, 0)):
						hits[id] = weight
				i += 1
			if first:
				scores = hits
				first = false
			else:
				var kept := {}
				for id: String in scores:
					if hits.has(id):
						kept[id] = int(scores[id]) + int(hits[id])
				scores = kept
			if scores.is_empty():
				break
		var q := query.strip_edges().to_lower()
		for id: String in scores:
			if String(_docs[id]["title"]).to_lower() == q:
				scores[id] = int(scores[id]) + EXACT_TITLE_BONUS
	var out: Array[Dictionary] = []
	for id: String in scores:
		var doc: Dictionary = _docs[id]
		if not template.is_empty() and String(doc["template"]) != template:
			continue
		out.append({"id": id, "title": doc["title"], "template": doc["template"], "score": int(scores[id])})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["score"]) != int(b["score"]):
			return int(a["score"]) > int(b["score"])
		return String(a["title"]).naturalnocasecmp_to(String(b["title"])) < 0)
	return out.slice(0, limit)


## Lower-case words in `text` (letters and digits of any alphabet).
func tokens(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for m in _word_re.search_all(text.to_lower()):
		var w := m.get_string()
		if not out.has(w):
			out.append(w)
	return out


func _add(id: String, page: Dictionary) -> void:
	var weights := {}
	_weigh(weights, String(page.get("title", "")), W_TITLE)
	for a: Variant in page.get("aka", []):
		_weigh(weights, String(a), W_AKA)
	for t: Variant in page.get("tags", []):
		_weigh(weights, String(t), W_TAG)
	var sections: Variant = page.get("sections", {})
	if sections is Dictionary:
		for sid: Variant in sections:
			var s: Variant = (sections as Dictionary)[sid]
			if not (s is Dictionary):
				continue
			_weigh(weights, String((s as Dictionary).get("body", "")), W_BODY)
			var fields: Variant = (s as Dictionary).get("fields", {})
			if fields is Dictionary:
				for k: Variant in fields:
					var v: Variant = (fields as Dictionary)[k]
					if v is String:
						_weigh(weights, v, W_FIELD)
					elif v is Array:
						for item: Variant in v:
							_weigh(weights, str(item), W_FIELD)
	var words := PackedStringArray(weights.keys())
	_docs[id] = {"title": String(page.get("title", id)), "template": String(page.get("template", "page")), "words": words}
	for w in words:
		var post: Dictionary = _postings.get_or_add(w, {})
		post[id] = weights[w]


func _weigh(weights: Dictionary, text: String, weight: int) -> void:
	if text.is_empty():
		return
	for m in _word_re.search_all(text.to_lower()):
		var w := m.get_string()
		if weight > int(weights.get(w, 0)):
			weights[w] = weight
