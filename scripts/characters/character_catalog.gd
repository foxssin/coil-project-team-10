extends RefCounted

# Shared read-only list of playable characters for the selection menu and
# Player. This is a preloaded script resource, not a second persistent
# gameplay manager. Never modify a returned definition: ranks and cooldowns
# belong to Player, and every scene shares the same cached .tres instances.
#
# Array order defines stable gameplay IDs, including the integer stored in
# RunSession.selected_character (0 = Gunslinger). Display order is separate:
# get_menu_order() sorts the definitions by CharacterDefinition.menu_order.
# To add a character, create data/characters/<name>.tres (see
# CharacterDefinition) and append it here. Appending keeps existing indices
# stable; inserting in the middle would shift a remembered selection.
const DEFINITIONS := [
	preload("res://data/characters/gunslinger.tres"),
	preload("res://data/characters/desert_reaper.tres"),
	preload("res://data/characters/scattergunner.tres"),
]


static func count() -> int:
	return DEFINITIONS.size()


static func get_definition(index: int) -> CharacterDefinition:
	# Validate persisted IDs so a future renamed/removed selection cannot
	# index outside the array. All callers receive the same base definition.
	return DEFINITIONS[clampi(index, 0, DEFINITIONS.size() - 1)]


static func get_menu_order() -> Array[int]:
	# Gameplay IDs sorted by each definition's menu_order. With the shipped
	# data this is [0, 2, 1]: Gunslinger (Easy), Scattergunner (Medium),
	# Desert Reaper (Hard). A simple insertion sort keeps equal menu_order
	# values in catalog order, so the result is stable and predictable.
	var order: Array[int] = []
	for id in range(DEFINITIONS.size()):
		var position := order.size()
		while position > 0 and get_definition(order[position - 1]).menu_order > get_definition(id).menu_order:
			position -= 1
		order.insert(position, id)
	return order
