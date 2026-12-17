@tool
@icon("res://addons/vu_scatter_2d/icons/scatter_layer_2d.svg")
class_name ScatterLayer2D
extends Node2D
## Container for painted props. Select it in the Scene dock to paint.
## Painted props are its direct children and are plain nodes, so nothing
## from this plugin runs while the game is playing.

## Meta key set on every prop the brush places. Erase only touches these.
const PAINTED_META := &"vu_scatter"

## Emitted when a different palette is assigned (the dock follows it).
signal palette_changed

## The props and settings this layer paints with. Edit them in the Vu Scatter panel.
@export var palette: ScatterPalette:
	set(v):
		if palette == v:
			return
		palette = v
		palette_changed.emit()


static func is_painted(node: Node) -> bool:
	return node is Node2D and node.has_meta(PAINTED_META)


func get_painted_props() -> Array[Node2D]:
	var out: Array[Node2D] = []
	for child in get_children():
		if is_painted(child):
			out.append(child)
	return out


# Removing a prop clears any descendant owner outside its subtree. Without
# these links, custom children are visible after Undo but omitted on save.
static func detached_owners(prop: Node) -> Dictionary:
	var owners := {}
	_collect_owners(prop, prop, owners)
	return owners


static func _collect_owners(prop: Node, parent: Node, owners: Dictionary) -> void:
	for child in parent.get_children():
		var current := child.owner
		if current != null and current != prop and not prop.is_ancestor_of(current):
			owners[child] = current
		_collect_owners(prop, child, owners)


static func record_owner_undo(manager: EditorUndoRedoManager, owners: Dictionary) -> void:
	for child in owners:
		manager.add_undo_method(child, &"set_owner", owners[child])
