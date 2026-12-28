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


## A layer inside an editable instance has an intermediate scene owner.
## The outer scene saves the new nodes. Keep this independent of tab focus.
static func scene_root_for(node: Node) -> Node:
	var top := node
	while top.owner != null:
		top = top.owner
	return top


# A prop on an inherited scene's root also reports that root as its owner.
# Ask Godot for the live root's base once, including before the first save.
# Keep no snapshot of the user's scene or its props after this lookup.
var _origin_id := 0
var _origin_path := ""
var _origin_base: PackedScene


func _resolve_base(root: Node) -> bool:
	if root.get_instance_id() == _origin_id and root.scene_file_path == _origin_path:
		return true
	var scene := PackedScene.new()
	if scene.pack(root) != OK:
		return false
	var state := scene.get_state()
	if state.get_node_count() == 0:
		return false
	var base := state.get_node_instance(0)
	if base == null and state.get_node_type(0) == &"":
		return false
	_origin_id = root.get_instance_id()
	_origin_path = root.scene_file_path
	_origin_base = base
	return true


# Walk every base, including grandparents with no overrides in the parent.
# A base may be reloaded, so resolve its current paths before each gesture.
func _collect_inherited(root: Node, protected: Dictionary) -> bool:
	if not _resolve_base(root):
		return false
	var base := _origin_base
	var seen := {}
	while base != null:
		if seen.has(base):
			return false
		seen[base] = true
		var state := base.get_state()
		if state == null or state.get_node_count() == 0:
			return false
		for i in range(1, state.get_node_count()):
			var node := root.get_node_or_null(state.get_node_path(i))
			if node != null and node.get_parent() == self:
				protected[node] = true
		base = state.get_node_instance(0)
		if base == null and state.get_node_type(0) == &"":
			return false
	return true


## Keep source props in spacing calculations, outside local edits.
func get_local_painted_props() -> Array[Node2D]:
	var root := scene_root_for(self)
	var result: Array[Node2D] = []
	var protected := {}
	if not _collect_inherited(root, protected):
		return result
	for child in get_children():
		if child.owner == root and is_painted(child) and not protected.has(child):
			result.append(child)
	return result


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
