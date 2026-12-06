class_name RollLogPanel
extends DmPanel
## The DM command center's roll log (D2-SYS-32, the reserved "roll_log" slot): every roll at the table, secret
## ones included, with breakdowns, a filter by player and each roll's fairness receipt. A DiceRollLogView fed
## by the live table (the Net autoload). Register once at start-up:
##   DmPanelRegistry.register(&"roll_log", "Roll log", func() -> DmPanel: return RollLogPanel.new())

var view: DiceRollLogView


func _init() -> void:
	super()
	title = "Roll log"


func build() -> void:
	if view != null:
		return
	view = DiceRollLogView.new()
	add_child(view)


func _ready() -> void:
	build()
	view.bind_net(get_node_or_null(^"/root/Net"))
