extends TestCase
## The players' screens (journal, handouts gallery) show only what the spoiler firewall lets through: no
## secret quest, no hidden section, no DM-only event, and a letter in a language the reader doesn't know
## arrives as glyphs.

var store: StateStore


func _player(id: String) -> StoryLink:
	return StoryLink.new(store, func(type: StringName, payload: Dictionary) -> Result:
		return StorySample.run(store, type, payload, 1_700_000_500_000, id, CommandContext.PLAYER), StoryModules.viewer_for(store.state, id))


## Every piece of text a screen shows.
static func _texts(root: Node) -> String:
	var out := PackedStringArray()
	for n: Node in root.find_children("*", "", true, false):
		if n is Label:
			out.append((n as Label).text)
		elif n is RichTextLabel:
			out.append((n as RichTextLabel).get_parsed_text())
		elif n is Button:
			out.append((n as Button).text)
		elif n is TabContainer:
			for i in range((n as TabContainer).get_tab_count()):
				out.append((n as TabContainer).get_tab_title(i))
	return "\n".join(out)


func test_journal_shows_only_what_the_player_knows() -> void:
	store = StorySample.store()
	StorySample.play_session(store)
	var j := PlayerJournalScreen.new()
	j.params = {"link": _player("ana")}
	tree.root.add_child(j)
	j.on_enter()
	await wait_frames(2)
	var all := ""
	for i in range(j.tabs.get_tab_count()):
		j.tabs.current_tab = i
		await wait_frames(1)
		all += _texts(j)
	assert_true(all.contains("Testville"), "known lore is listed")
	assert_true(all.contains("The Missing Ferryman"), "the shared quest is there")
	assert_false(all.contains("The Founder's Return"), "the secret quest isn't")
	assert_false(all.contains("An Old Debt"), "another player's personal quest isn't")
	assert_false(all.contains("smugglers' ledger"), "a hidden section isn't")
	assert_false(all.contains("smugglers' boat"), "a DM-only event isn't")
	assert_false(all.contains("Tonight's beats"), "DM notes aren't")
	j.queue_free()
	await wait_frames(2)


func test_journal_search_and_links() -> void:
	store = StorySample.store()
	StorySample.play_session(store)
	var j := PlayerJournalScreen.new()
	j.params = {"link": _player("ben")}
	tree.root.add_child(j)
	j.on_enter()
	await wait_frames(1)
	j._search.text = "testv"
	j._fill_list()
	assert_true(_texts(j._list).contains("Testville"))
	j._open_title("Testville")
	assert_eq(j._selected, "testville")
	j._open_title("A page nobody knows")
	assert_eq(j._selected, "testville", "an unknown title opens nothing")
	j.queue_free()
	await wait_frames(2)


func test_gallery_shows_glyphs_to_those_who_cannot_read() -> void:
	store = StorySample.store()
	StorySample.play_session(store)
	var readers := {}
	for pid: String in ["ana", "ben"]:
		var g := HandoutGalleryScreen.new()
		g.params = {"link": _player(pid)}
		tree.root.add_child(g)
		g.on_enter()
		g.gallery._selected = "ho_letter"
		g.gallery._show_selected()
		await wait_frames(1)
		readers[pid] = _texts(g.gallery._viewer)
		g.queue_free()
	await wait_frames(2)
	var letter := String(HandoutModule.all(store.state)["ho_letter"]["body"])
	var first_words := letter.substr(0, 24)
	assert_true(String(readers["ana"]).contains(first_words), "Ana reads Elvish")
	assert_false(String(readers["ben"]).contains(first_words), "Ben sees only glyphs")


func test_dm_screens_refuse_players() -> void:
	store = StorySample.store()
	var c := DmCommandCenter.new()
	c.params = {"link": _player("ana"), "persist": false}
	tree.root.add_child(c)
	c.on_enter()
	await wait_frames(1)
	assert_null(c.dock, "no dock for a player")
	assert_true(_texts(c).contains("The command center is the DM's"))
	c.queue_free()
	await wait_frames(2)
